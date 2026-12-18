"""
AI Gateway for the AI Gateway SRE assignment.

Run:
    pip install -r requirements.txt
    python gateway.py

Required runtime packages:
    fastapi, uvicorn, httpx, prometheus-client, pydantic, psutil

Configuration is provided through environment variables so Kubernetes ConfigMaps
and Secrets can supply values without embedding credentials in this source file.
"""

import asyncio
import json
import logging
import os
import random
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Any

import httpx
import psutil
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel, ConfigDict, Field
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest


# ---------------------------------------------------------------------------
# Configuration helpers
# ---------------------------------------------------------------------------

def env_int(name: str, default: int, minimum: int = 0) -> int:
    value = int(os.getenv(name, str(default)))
    if value < minimum:
        raise ValueError(f"{name} must be >= {minimum}")
    return value


def env_float(name: str, default: float, minimum: float = 0.0) -> float:
    value = float(os.getenv(name, str(default)))
    if value < minimum:
        raise ValueError(f"{name} must be >= {minimum}")
    return value


# ---------------------------------------------------------------------------
# Gateway configuration
# All environment keys and their corresponding Python configuration variables
# use the AIGW prefix. Defaults are unchanged from the previous implementation.
# ---------------------------------------------------------------------------

AIGW_PORT = env_int("AIGW_PORT", 8000, 1)
AIGW_LLM_PROVIDER_URL = os.getenv(
    "AIGW_LLM_PROVIDER_URL", "http://mock-llm:9000"
).rstrip("/")
AIGW_LLM_PROVIDER_API_KEY = os.getenv("AIGW_LLM_PROVIDER_API_KEY", "")
AIGW_LLM_PROVIDER_TIMEOUT_SECONDS = env_float(
    "AIGW_LLM_PROVIDER_TIMEOUT_SECONDS", 8.0, 0.001
)
AIGW_REQUEST_TIMEOUT_SECONDS = env_float(
    "AIGW_REQUEST_TIMEOUT_SECONDS", 20.0, 0.001
)
AIGW_UPSTREAM_MAX_RETRIES = env_int("AIGW_UPSTREAM_MAX_RETRIES", 2)
AIGW_RETRY_INITIAL_BACKOFF_SECONDS = env_float(
    "AIGW_RETRY_INITIAL_BACKOFF_SECONDS", 0.2
)
AIGW_RETRY_MAX_BACKOFF_SECONDS = env_float(
    "AIGW_RETRY_MAX_BACKOFF_SECONDS", 2.0
)
AIGW_CIRCUIT_BREAKER_FAILURE_THRESHOLD = env_int(
    "AIGW_CIRCUIT_BREAKER_FAILURE_THRESHOLD", 5, 1
)
AIGW_CIRCUIT_BREAKER_RECOVERY_SECONDS = env_float(
    "AIGW_CIRCUIT_BREAKER_RECOVERY_SECONDS", 15.0, 0.001
)
AIGW_MAX_IN_FLIGHT_REQUESTS = env_int(
    "AIGW_MAX_IN_FLIGHT_REQUESTS", 100, 1
)
AIGW_CAPACITY_WAIT_TIMEOUT_SECONDS = env_float(
    "AIGW_CAPACITY_WAIT_TIMEOUT_SECONDS", 1.0
)
AIGW_LLM_PROVIDER_MAX_CONNECTIONS = env_int(
    "AIGW_LLM_PROVIDER_MAX_CONNECTIONS", AIGW_MAX_IN_FLIGHT_REQUESTS, 1
)
AIGW_LOG_LEVEL = os.getenv("AIGW_LOG_LEVEL", "INFO").upper()
AIGW_PROMETHEUS_METRICS_PATH = os.getenv(
    "AIGW_PROMETHEUS_METRICS_PATH", "/metrics"
)

if AIGW_RETRY_MAX_BACKOFF_SECONDS < AIGW_RETRY_INITIAL_BACKOFF_SECONDS:
    raise ValueError(
        "AIGW_RETRY_MAX_BACKOFF_SECONDS must be >= "
        "AIGW_RETRY_INITIAL_BACKOFF_SECONDS"
    )


# ---------------------------------------------------------------------------
# OpenAI-compatible request model
# --------------------------------------------------------------------------------------

class ChatMessage(BaseModel):
    model_config = ConfigDict(extra="allow")
    role: str = Field(min_length=1)
    content: Any


class ChatCompletionRequest(BaseModel):
    model_config = ConfigDict(extra="allow")
    model: str = Field(min_length=1)
    messages: list[ChatMessage] = Field(min_length=1)
    stream: bool = False


# ---------------------------------------------------------------------------
# Structured logging
# ---------------------------------------------------------------------------

logging.basicConfig(level=AIGW_LOG_LEVEL, format="%(message)s")
logger = logging.getLogger("ai-gateway")


def log_event(level: int, event: str, **fields: Any) -> None:
    record = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "level": logging.getLevelName(level),
        "service": "ai-gateway",
        "event": event,
        **fields,
    }
    logger.log(level, json.dumps(record, default=str))


# ---------------------------------------------------------------------------
# Prometheus metrics
# Metric names are intentionally unchanged to preserve existing dashboards.
# ---------------------------------------------------------------------------

REQUESTS = Counter(
    "gateway_http_requests_total",
    "HTTP requests handled by the gateway",
    ["method", "path", "status"],
)
REQUEST_LATENCY = Histogram(
    "gateway_http_request_duration_seconds",
    "End-to-end HTTP request duration",
    ["method", "path"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 20, 30),
)
PROVIDER_REQUESTS = Counter(
    "gateway_provider_requests_total",
    "Attempts sent to the upstream provider",
    ["outcome"],
)
PROVIDER_ERRORS = Counter(
    "gateway_provider_errors_total",
    "Upstream provider failures",
    ["kind"],
)
RETRIES = Counter(
    "gateway_retry_attempts_total",
    "Number of retry attempts made against the provider",
)
IN_FLIGHT = Gauge(
    "gateway_in_flight_requests",
    "Requests currently being handled by the gateway",
)
ACTIVE_UPSTREAM = Gauge(
    "gateway_active_upstream_requests",
    "Requests currently waiting on the upstream provider",
)
QUEUE_WAITING = Gauge(
    "gateway_requests_waiting_for_capacity",
    "Requests waiting to acquire a concurrency slot",
)
CIRCUIT_STATE = Gauge(
    "gateway_circuit_breaker_state",
    "Circuit state: 0=closed, 1=open, 2=half-open",
)
PROCESS_CPU = Gauge(
    "gateway_process_cpu_percent",
    "Gateway process CPU utilization percentage",
)
PROCESS_MEMORY = Gauge(
    "gateway_process_memory_bytes",
    "Gateway process resident memory in bytes",
)
PROCESS_MEMORY_PERCENT = Gauge(
    "gateway_process_memory_percent",
    "Gateway process resident memory as a percentage of host memory",
)
PROCESS_THREADS = Gauge(
    "gateway_process_threads",
    "Number of operating-system threads used by the gateway process",
)


# ---------------------------------------------------------------------------
# Errors and circuit breaker
# ---------------------------------------------------------------------------

class CircuitOpenError(Exception):
    pass


class UpstreamTimeoutError(Exception):
    pass


class UpstreamUnavailableError(Exception):
    pass


class UpstreamRateLimitError(Exception):
    def __init__(self, retry_after: str = "1"):
        self.retry_after = retry_after
        super().__init__("provider rate limit exceeded")


class UpstreamRejectedError(Exception):
    def __init__(self, status_code: int, message: str):
        self.status_code = status_code
        super().__init__(message)


class CircuitBreaker:
    """Process-local breaker. Each Kubernetes replica has its own breaker."""

    def __init__(self) -> None:
        self.state = "closed"
        self.failures = 0
        self.opened_at = 0.0
        self.probe_in_progress = False
        self.lock = asyncio.Lock()
        CIRCUIT_STATE.set(0)

    async def before_call(self) -> None:
        async with self.lock:
            if self.state == "open":
                if time.monotonic() - self.opened_at < AIGW_CIRCUIT_BREAKER_RECOVERY_SECONDS:
                    raise CircuitOpenError("upstream circuit is open")
                self.state = "half_open"
                self.probe_in_progress = False
                CIRCUIT_STATE.set(2)

            if self.state == "half_open":
                if self.probe_in_progress:
                    raise CircuitOpenError("upstream recovery probe is already running")
                self.probe_in_progress = True

    async def success(self) -> None:
        async with self.lock:
            self.state = "closed"
            self.failures = 0
            self.probe_in_progress = False
            CIRCUIT_STATE.set(0)

    async def failure(self) -> None:
        async with self.lock:
            self.probe_in_progress = False
            self.failures += 1
            if (
                self.state == "half_open"
                or self.failures >= AIGW_CIRCUIT_BREAKER_FAILURE_THRESHOLD
            ):
                self.state = "open"
                self.opened_at = time.monotonic()
                CIRCUIT_STATE.set(1)

    async def abandon_probe(self) -> None:
        async with self.lock:
            if self.state == "half_open":
                self.probe_in_progress = False


# ---------------------------------------------------------------------------
# Provider client, retry policy, total deadline and upstream protection
# ---------------------------------------------------------------------------

class ProviderClient:
    def __init__(self) -> None:
        self.http = httpx.AsyncClient(
            timeout=httpx.Timeout(AIGW_LLM_PROVIDER_TIMEOUT_SECONDS),
            limits=httpx.Limits(
                max_connections=AIGW_LLM_PROVIDER_MAX_CONNECTIONS,
                max_keepalive_connections=min(AIGW_LLM_PROVIDER_MAX_CONNECTIONS, 20),
            ),
        )
        self.breaker = CircuitBreaker()

    async def close(self) -> None:
        await self.http.aclose()

    @staticmethod
    def backoff(attempt: int) -> float:
        # Full jitter avoids synchronized retry storms across gateway replicas.
        ceiling = min(
            AIGW_RETRY_MAX_BACKOFF_SECONDS,
            AIGW_RETRY_INITIAL_BACKOFF_SECONDS * (2 ** attempt),
        )
        return random.uniform(0.0, ceiling) if ceiling > 0 else 0.0

    async def complete(self, payload: dict[str, Any], deadline: float) -> dict[str, Any]:
        await self.breaker.before_call()
        headers = {"Content-Type": "application/json"}
        if AIGW_LLM_PROVIDER_API_KEY:
            headers["Authorization"] = f"Bearer {AIGW_LLM_PROVIDER_API_KEY}"

        try:
            for attempt in range(AIGW_UPSTREAM_MAX_RETRIES + 1):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise UpstreamTimeoutError("overall request deadline exceeded")

                timeout = min(AIGW_LLM_PROVIDER_TIMEOUT_SECONDS, remaining)
                try:
                    ACTIVE_UPSTREAM.inc()
                    response = await self.http.post(
                        f"{AIGW_LLM_PROVIDER_URL}/v1/chat/completions",
                        json=payload,
                        headers=headers,
                        timeout=httpx.Timeout(timeout),
                    )
                    PROVIDER_REQUESTS.labels(outcome=str(response.status_code)).inc()

                    if response.status_code == 429 or response.status_code >= 500:
                        status_code = response.status_code
                        retry_after = response.headers.get("Retry-After", "1")

                        kind = "rate_limited" if status_code == 429 else "server_error"
                        PROVIDER_ERRORS.labels(kind=kind).inc()

                        if attempt < AIGW_UPSTREAM_MAX_RETRIES:
                            RETRIES.inc()

                            try:
                                requested_delay = (
                                    float(retry_after)
                                    if status_code == 429
                                    else self.backoff(attempt)
                                )
                            except ValueError:
                                requested_delay = self.backoff(attempt)

                            delay = min(
                                max(0.0, requested_delay),
                                AIGW_RETRY_MAX_BACKOFF_SECONDS,
                            )

                            if time.monotonic() + delay >= deadline:
                                raise UpstreamTimeoutError(
                                    "request deadline reached during retry backoff"
                                )

                            await asyncio.sleep(delay)
                            continue

                        if status_code == 429:
                            raise UpstreamRateLimitError(retry_after)

                        raise UpstreamUnavailableError(
                            f"provider returned HTTP {status_code}"
                        )

                    if response.is_error:
                        PROVIDER_ERRORS.labels(kind="client_error").inc()
                        raise UpstreamRejectedError(
                            response.status_code,
                            f"provider rejected request with HTTP {response.status_code}",
                        )

                    try:
                        result = response.json()
                    except ValueError as exc:
                        PROVIDER_ERRORS.labels(kind="invalid_response").inc()
                        raise UpstreamUnavailableError("provider returned invalid JSON") from exc

                    if not isinstance(result, dict):
                        PROVIDER_ERRORS.labels(kind="invalid_response").inc()
                        raise UpstreamUnavailableError(
                            "provider response must be a JSON object"
                        )

                    await self.breaker.success()
                    return result

                except httpx.TimeoutException as exc:
                    PROVIDER_ERRORS.labels(kind="timeout").inc()
                    PROVIDER_REQUESTS.labels(outcome="timeout").inc()
                    if (
                        attempt < AIGW_UPSTREAM_MAX_RETRIES
                        and time.monotonic() < deadline
                    ):
                        RETRIES.inc()
                        delay = self.backoff(attempt)
                        if time.monotonic() + delay < deadline:
                            await asyncio.sleep(delay)
                            continue
                    raise UpstreamTimeoutError("provider request timed out") from exc

                except httpx.RequestError as exc:
                    PROVIDER_ERRORS.labels(kind="connection").inc()
                    PROVIDER_REQUESTS.labels(outcome="connection_error").inc()
                    if attempt < AIGW_UPSTREAM_MAX_RETRIES:
                        RETRIES.inc()
                        delay = self.backoff(attempt)
                        if time.monotonic() + delay < deadline:
                            await asyncio.sleep(delay)
                            continue
                    raise UpstreamUnavailableError("provider is unavailable") from exc

                finally:
                    ACTIVE_UPSTREAM.dec()

            raise UpstreamUnavailableError("provider request failed")
        except asyncio.CancelledError:
            await self.breaker.abandon_probe()
            raise
        except (
            UpstreamTimeoutError,
            UpstreamUnavailableError,
            UpstreamRateLimitError,
        ):
            await self.breaker.failure()
            raise
        except UpstreamRejectedError:
            # A provider 4xx other than 429 is a request rejection, not an outage.
            await self.breaker.abandon_probe()
            raise
        except Exception:
            await self.breaker.failure()
            raise


# ---------------------------------------------------------------------------
# Application lifecycle and resource metrics
# ---------------------------------------------------------------------------

provider: ProviderClient | None = None
capacity: asyncio.Semaphore | None = None
resource_metrics_task: asyncio.Task | None = None
shutting_down = False


async def collect_process_metrics() -> None:
    process = psutil.Process()
    process.cpu_percent(interval=None)  # Prime the non-blocking CPU sampler.
    while True:
        try:
            PROCESS_CPU.set(process.cpu_percent(interval=None))
            memory = process.memory_info().rss
            PROCESS_MEMORY.set(memory)
            PROCESS_MEMORY_PERCENT.set(process.memory_percent())
            PROCESS_THREADS.set(process.num_threads())
        except (psutil.Error, OSError) as exc:
            log_event(
                logging.WARNING,
                "process_metrics_collection_failed",
                error=str(exc),
            )
        await asyncio.sleep(5)


@asynccontextmanager
async def lifespan(app: FastAPI):
    global provider, capacity, resource_metrics_task, shutting_down
    shutting_down = False
    provider = ProviderClient()
    capacity = asyncio.Semaphore(AIGW_MAX_IN_FLIGHT_REQUESTS)
    resource_metrics_task = asyncio.create_task(collect_process_metrics())
    log_event(
        logging.INFO,
        "gateway_started",
        provider_url=AIGW_LLM_PROVIDER_URL,
        max_concurrent_requests=AIGW_MAX_IN_FLIGHT_REQUESTS,
        request_deadline_seconds=AIGW_REQUEST_TIMEOUT_SECONDS,
    )
    try:
        yield
    finally:
        shutting_down = True
        if resource_metrics_task:
            resource_metrics_task.cancel()
            try:
                await resource_metrics_task
            except asyncio.CancelledError:
                pass
        if provider:
            await provider.close()
        provider = None
        capacity = None
        log_event(logging.INFO, "gateway_stopped")


app = FastAPI(
    title="AI Gateway",
    version="2.0.0",
    description="OpenAI-compatible gateway for a simulated LLM provider",
    lifespan=lifespan,
)


# ---------------------------------------------------------------------------
# HTTP middleware and endpoints
# ---------------------------------------------------------------------------

@app.middleware("http")
async def request_observability(request: Request, call_next):
    request_id = request.headers.get("x-request-id") or str(uuid.uuid4())
    request.state.request_id = request_id
    started = time.perf_counter()
    status_code = 500
    try:
        response = await call_next(request)
        status_code = response.status_code
        response.headers["x-request-id"] = request_id
        return response
    except Exception as exc:
        log_event(
            logging.ERROR,
            "unhandled_http_exception",
            request_id=request_id,
            path=request.url.path,
            error=str(exc),
        )
        raise
    finally:
        elapsed = time.perf_counter() - started
        path = request.url.path
        if path != AIGW_PROMETHEUS_METRICS_PATH:
            REQUESTS.labels(request.method, path, str(status_code)).inc()
            REQUEST_LATENCY.labels(request.method, path).observe(elapsed)
        log_event(
            logging.INFO,
            "http_request",
            request_id=request_id,
            method=request.method,
            path=path,
            status_code=status_code,
            duration_ms=round(elapsed * 1000, 2),
        )


@app.get("/")
async def root():
    return {
        "service": "ai-gateway",
        "status": "running",
        "docs": "/docs",
        "health": "/health/ready",
        "metrics": AIGW_PROMETHEUS_METRICS_PATH,
    }


@app.get("/health/live")
@app.get("/healthz")
async def liveness():
    # Liveness deliberately does not depend on provider availability.
    return {"status": "alive"}


@app.get("/health/ready")
@app.get("/ready")
async def readiness():
    if shutting_down or provider is None or capacity is None:
        raise HTTPException(status_code=503, detail="gateway is not ready")
    return {"status": "ready"}


@app.get(AIGW_PROMETHEUS_METRICS_PATH)
async def prometheus_metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.post("/v1/chat/completions")
async def chat_completions(body: ChatCompletionRequest, request: Request):
    if shutting_down or provider is None or capacity is None:
        raise HTTPException(status_code=503, detail="gateway is not ready")

    if body.stream:
        raise HTTPException(
            status_code=400,
            detail="stream=true is not supported by this gateway",
        )

    request_id = request.state.request_id
    IN_FLIGHT.inc()
    acquired = False
    waiting = True
    deadline = time.monotonic() + AIGW_REQUEST_TIMEOUT_SECONDS

    try:
        QUEUE_WAITING.inc()
        try:
            wait_remaining = min(
                AIGW_CAPACITY_WAIT_TIMEOUT_SECONDS,
                max(0.0, deadline - time.monotonic()),
            )
            await asyncio.wait_for(capacity.acquire(), timeout=wait_remaining)
            acquired = True
        except asyncio.TimeoutError:
            raise HTTPException(
                status_code=503,
                detail="gateway is at capacity; retry later",
                headers={"Retry-After": "1"},
            )
        finally:
            if waiting:
                QUEUE_WAITING.dec()
                waiting = False

        payload = body.model_dump(exclude_none=True)
        try:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise UpstreamTimeoutError("overall request deadline exceeded")

            result = await asyncio.wait_for(
                provider.complete(payload, deadline),
                timeout=remaining,
            )
            log_event(
                logging.INFO,
                "provider_request_succeeded",
                request_id=request_id,
            )
            return JSONResponse(content=result)

        except asyncio.TimeoutError:
            PROVIDER_ERRORS.labels(kind="request_deadline").inc()
            raise HTTPException(
                status_code=504,
                detail="overall request deadline exceeded",
            )

        except CircuitOpenError:
            raise HTTPException(
                status_code=503,
                detail="upstream circuit is open; retry later",
                headers={
                    "Retry-After": str(
                        max(1, int(AIGW_CIRCUIT_BREAKER_RECOVERY_SECONDS))
                    )
                },
            )

        except UpstreamTimeoutError:
            raise HTTPException(
                status_code=504,
                detail="upstream provider timed out",
            )

        except UpstreamRateLimitError as exc:
            log_event(
                logging.WARNING,
                "provider_rate_limit_exhausted",
                request_id=request_id,
            )
            raise HTTPException(
                status_code=429,
                detail="upstream provider rate limit exceeded",
                headers={"Retry-After": exc.retry_after},
            )

        except UpstreamUnavailableError as exc:
            log_event(
                logging.WARNING,
                "provider_unavailable",
                request_id=request_id,
                error=str(exc),
            )
            raise HTTPException(
                status_code=502,
                detail="upstream provider unavailable",
            )

        except UpstreamRejectedError as exc:
            raise HTTPException(
                status_code=exc.status_code,
                detail=str(exc),
            )

    finally:
        IN_FLIGHT.dec()
        if acquired:
            capacity.release()


# ---------------------------------------------------------------------------
# Local process entry point
# ---------------------------------------------------------------------------

if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        app,
        host="0.0.0.0",
        port=AIGW_PORT,
        timeout_graceful_shutdown=20,
        access_log=False,
    )
