"""
Mock LLM provider for the AI Gateway SRE project.

This service simulates an upstream OpenAI-compatible chat-completions API.
It does not call a real LLM. It returns deterministic simulated responses and
can inject rate limits, server errors, latency, and temporary outages.

Run:
    python mock_provider.py

Default address:
    http://localhost:8000

Gateway configuration:
    PROVIDER_URL=http://mock-provider:8000

Runtime failure controls (keep this service internal to the local cluster):
    GET  /admin/scenario
    POST /admin/scenario
         {"preset": "healthy"}
         {"preset": "rate-limited"}
         {"preset": "errors"}
         {"preset": "slow"}
         {"preset": "outage"}
         {"rate_limit_rate": 0.25, "extra_latency_ms": 1500}
"""

import json
import os
import random
import signal
import threading
import time
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import urlparse


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

def read_float(name: str, default: float, minimum: float = 0.0) -> float:
    value = float(os.getenv(name, str(default)))
    if value < minimum:
        raise ValueError(f"{name} must be >= {minimum}")
    return value


def read_int(name: str, default: int, minimum: int = 0) -> int:
    value = int(os.getenv(name, str(default)))
    if value < minimum:
        raise ValueError(f"{name} must be >= {minimum}")
    return value


HOST = os.getenv("HOST", "0.0.0.0")
PORT = read_int("PORT", 8001, 1)
BASE_LATENCY_MS = read_int("BASE_LATENCY_MS", 150)
FAILURE_RATE = read_float("FAILURE_RATE", 0.0)
RATE_LIMIT_RATE = read_float("RATE_LIMIT_RATE", 0.0)
RETRY_AFTER_SECONDS = read_int("RETRY_AFTER_SECONDS", 1)
EXTRA_LATENCY_MS = read_int("EXTRA_LATENCY_MS", 0)
LATENCY_JITTER_MS = read_int("LATENCY_JITTER_MS", 0)
UNAVAILABLE_SECONDS = read_float("UNAVAILABLE_SECONDS", 0.0)

scenario = {
    "failure_rate": FAILURE_RATE,
    "rate_limit_rate": RATE_LIMIT_RATE,
    "retry_after_seconds": RETRY_AFTER_SECONDS,
    "base_latency_ms": BASE_LATENCY_MS,
    "extra_latency_ms": EXTRA_LATENCY_MS,
    "latency_jitter_ms": LATENCY_JITTER_MS,
    "unavailable_seconds": UNAVAILABLE_SECONDS,
}

PRESETS = {
    "healthy": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.0,
        "base_latency_ms": 100,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 0.0,
    },
    "default": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.0,
        "base_latency_ms": 150,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 0.0,
    },
    "rate-limited": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.5,
        "base_latency_ms": 100,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 0.0,
    },
    "errors": {
        "failure_rate": 0.5,
        "rate_limit_rate": 0.0,
        "base_latency_ms": 100,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 0.0,
    },
    "slow": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.1,
        "base_latency_ms": 100,
        "extra_latency_ms": 2500,
        "latency_jitter_ms": 1500,
        "unavailable_seconds": 0.0,
    },
    "outage": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.0,
        "base_latency_ms": 100,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 30.0,
    },
    "down": {
        "failure_rate": 0.0,
        "rate_limit_rate": 0.0,
        "base_latency_ms": 100,
        "extra_latency_ms": 0,
        "latency_jitter_ms": 0,
        "unavailable_seconds": 10**9,
    },
}

SETTING_TYPES = {
    "failure_rate": float,
    "rate_limit_rate": float,
    "retry_after_seconds": int,
    "base_latency_ms": int,
    "extra_latency_ms": int,
    "latency_jitter_ms": int,
    "unavailable_seconds": float,
}

scenario_lock = threading.Lock()
unavailable_until = (
    time.monotonic() + UNAVAILABLE_SECONDS if UNAVAILABLE_SECONDS > 0 else 0.0
)
shutdown_event = threading.Event()


# ---------------------------------------------------------------------------
# Logging and HTTP response helpers
# ---------------------------------------------------------------------------

def log_event(event: str, **fields: Any) -> None:
    record = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "service": "mock-llm-provider",
        "event": event,
        **fields,
    }
    print(json.dumps(record, default=str), flush=True)


def token_count(value: Any) -> int:
    """Simple word-based estimate; this is not a real model tokenizer."""
    return len(str(value).split())


def current_scenario() -> dict[str, Any]:
    with scenario_lock:
        result = dict(scenario)
        result["closed_for_seconds"] = round(
            max(0.0, unavailable_until - time.monotonic()), 1
        )
    result["presets"] = list(PRESETS)
    return result


class ProviderServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class ProviderHandler(BaseHTTPRequestHandler):
    server_version = "MockLLMProvider/1.0"

    def log_message(self, format_string: str, *args: Any) -> None:
        return

    def send_json(
        self,
        status: int,
        payload: dict[str, Any],
        headers: dict[str, str] | None = None,
    ) -> None:
        encoded = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("Cache-Control", "no-store")
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        try:
            self.wfile.write(encoded)
        except (BrokenPipeError, ConnectionResetError):
            log_event("client_disconnected_before_response")

    def send_error_json(
        self,
        status: int,
        message: str,
        error_type: str,
        headers: dict[str, str] | None = None,
    ) -> None:
        self.send_json(
            status,
            {"error": {"message": message, "type": error_type}},
            headers,
        )

    def read_json_body(self) -> dict[str, Any]:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError as exc:
            raise ValueError("invalid Content-Length") from exc

        if length <= 0:
            raise ValueError("request body is required")
        if length > 1_048_576:
            raise OverflowError("request body exceeds 1 MiB")

        try:
            value = json.loads(self.rfile.read(length))
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            raise ValueError("request body must contain valid JSON") from exc

        if not isinstance(value, dict):
            raise ValueError("request body must be a JSON object")
        return value

    def do_GET(self) -> None:
        path = urlparse(self.path).path

        if path in ("/health/live", "/healthz"):
            self.send_json(200, {"status": "alive"})
        elif path in ("/health/ready", "/ready"):
            if shutdown_event.is_set():
                self.send_error_json(503, "provider is shutting down", "service_unavailable")
            else:
                self.send_json(200, {"status": "ready"})
        elif path == "/admin/scenario":
            self.send_json(200, current_scenario())
        else:
            self.send_error_json(404, "endpoint not found", "not_found")

    def do_POST(self) -> None:
        path = urlparse(self.path).path

        if path == "/admin/scenario":
            self.change_scenario()
            return

        if path != "/v1/chat/completions":
            self.send_error_json(404, "endpoint not found", "not_found")
            return

        self.handle_completion()

    def change_scenario(self) -> None:
        global unavailable_until

        try:
            changes = self.read_json_body()
        except OverflowError as exc:
            self.send_error_json(413, str(exc), "invalid_request_error")
            return
        except ValueError as exc:
            self.send_error_json(400, str(exc), "invalid_request_error")
            return

        preset = changes.pop("preset", None)
        if preset is not None and preset not in PRESETS:
            self.send_error_json(
                400,
                f"unknown preset; choose one of {list(PRESETS)}",
                "invalid_request_error",
            )
            return

        unknown = set(changes) - set(SETTING_TYPES)
        if unknown:
            self.send_error_json(
                400,
                f"unknown setting(s): {sorted(unknown)}",
                "invalid_request_error",
            )
            return

        try:
            updated: dict[str, Any] = {}
            if preset is not None:
                updated.update(PRESETS[preset])
                updated["retry_after_seconds"] = RETRY_AFTER_SECONDS
            updated.update(
                {key: SETTING_TYPES[key](value) for key, value in changes.items()}
            )
        except (TypeError, ValueError):
            self.send_error_json(400, "scenario settings must be numeric", "invalid_request_error")
            return

        with scenario_lock:
            candidate = {**scenario, **updated}
            for rate_name in ("failure_rate", "rate_limit_rate"):
                if not 0.0 <= candidate[rate_name] <= 1.0:
                    self.send_error_json(
                        400, f"{rate_name} must be between 0 and 1", "invalid_request_error"
                    )
                    return
            if candidate["retry_after_seconds"] < 0:
                self.send_error_json(400, "retry_after_seconds must be >= 0", "invalid_request_error")
                return
            for latency_name in ("base_latency_ms", "extra_latency_ms", "latency_jitter_ms"):
                if candidate[latency_name] < 0:
                    self.send_error_json(400, f"{latency_name} must be >= 0", "invalid_request_error")
                    return
            if candidate["unavailable_seconds"] < 0:
                self.send_error_json(400, "unavailable_seconds must be >= 0", "invalid_request_error")
                return

            scenario.update(updated)
            if "unavailable_seconds" in updated:
                seconds = scenario["unavailable_seconds"]
                unavailable_until = time.monotonic() + seconds if seconds else 0.0

        log_event("scenario_changed", preset=preset, scenario=current_scenario())
        self.send_json(200, current_scenario())

    def handle_completion(self) -> None:
        request_id = self.headers.get("X-Request-Id", str(uuid.uuid4()))

        try:
            payload = self.read_json_body()
        except OverflowError as exc:
            self.send_error_json(413, str(exc), "invalid_request_error")
            return
        except ValueError as exc:
            self.send_error_json(400, str(exc), "invalid_request_error")
            return

        model = payload.get("model")
        messages = payload.get("messages")
        if not isinstance(model, str) or not model.strip():
            self.send_error_json(400, "model must be a non-empty string", "invalid_request_error")
            return
        if not isinstance(messages, list) or not messages:
            self.send_error_json(400, "messages must be a non-empty array", "invalid_request_error")
            return
        if not all(
            isinstance(message, dict)
            and isinstance(message.get("role"), str)
            and "content" in message
            for message in messages
        ):
            self.send_error_json(400, "each message needs role and content", "invalid_request_error")
            return

        with scenario_lock:
            active = dict(scenario)
            remaining_outage = unavailable_until - time.monotonic()

        if remaining_outage > 0:
            log_event(
                "provider_unavailable",
                request_id=request_id,
                unavailable_for_seconds=round(remaining_outage, 2),
            )
            self.send_error_json(
                503,
                "mock LLM provider is temporarily unavailable",
                "service_unavailable",
                {"Retry-After": str(max(1, min(60, int(remaining_outage))))},
            )
            return

        if random.random() < active["rate_limit_rate"]:
            log_event("provider_rate_limited", request_id=request_id, model=model)
            self.send_error_json(
                429,
                "rate limit exceeded",
                "rate_limit_exceeded",
                {"Retry-After": str(active["retry_after_seconds"])},
            )
            return

        delay_ms = (
            active["base_latency_ms"]
            + active["extra_latency_ms"]
            + random.randint(0, active["latency_jitter_ms"])
        )
        log_event(
            "request_received",
            request_id=request_id,
            model=model,
            simulated_latency_ms=delay_ms,
        )
        time.sleep(delay_ms / 1000)

        if random.random() < active["failure_rate"]:
            log_event("provider_internal_error", request_id=request_id, model=model)
            self.send_error_json(500, "simulated provider failure", "server_error")
            return

        last_content = messages[-1].get("content", "")
        if isinstance(last_content, list):
            user_prompt = " ".join(
                str(item.get("text", "")) if isinstance(item, dict) else str(item)
                for item in last_content
            )
        else:
            user_prompt = str(last_content)

        answer = (
            f"[Simulated {model} response] I received your message: "
            f"{user_prompt[:1000]}. This response was generated by the mock "
            "provider for the AI Gateway SRE assignment; no external LLM was called."
        )

        prompt_tokens = sum(token_count(message.get("content", "")) for message in messages)
        completion_tokens = token_count(answer)
        response = {
            "id": f"chatcmpl-{uuid.uuid4().hex[:16]}",
            "object": "chat.completion",
            "created": int(time.time()),
            "model": model,
            "choices": [
                {
                    "index": 0,
                    "message": {"role": "assistant", "content": answer},
                    "finish_reason": "stop",
                }
            ],
            "usage": {
                "prompt_tokens": prompt_tokens,
                "completion_tokens": completion_tokens,
                "total_tokens": prompt_tokens + completion_tokens,
            },
        }

        log_event(
            "completion_returned",
            request_id=request_id,
            model=model,
            latency_ms=delay_ms,
            prompt_tokens=prompt_tokens,
            completion_tokens=completion_tokens,
        )
        self.send_json(200, response)


# ---------------------------------------------------------------------------
# Server startup and graceful shutdown
# ---------------------------------------------------------------------------

def main() -> None:
    server = ProviderServer((HOST, PORT), ProviderHandler)

    def request_shutdown(signum: int, frame: Any) -> None:
        if not shutdown_event.is_set():
            shutdown_event.set()
            log_event("shutdown_signal_received", signal=signum)
            threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, request_shutdown)
    signal.signal(signal.SIGINT, request_shutdown)

    log_event(
        "provider_started",
        host=HOST,
        port=PORT,
        scenario=current_scenario(),
    )

    try:
        server.serve_forever(poll_interval=0.5)
    finally:
        server.server_close()
        log_event("provider_stopped")


if __name__ == "__main__":
    main()
