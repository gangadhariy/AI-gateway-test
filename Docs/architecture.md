# AI Gateway – System Architecture

## 1. Overview

The project consists of two independent Python applications deployed in a local Kubernetes `kind` cluster:

1. **AI Gateway** – Receives client requests, forwards them to the upstream LLM provider, manages failures, and returns responses.
2. **Mock LLM Provider** – Simulates an external AI service and allows different provider failure conditions to be tested.

Both applications run in separate Kubernetes namespaces and communicate through Kubernetes Services.

The Gateway is the entry point for client applications. Clients do not communicate directly with the Mock LLM.

## 2. Architecture Diagram

```text
                      CLIENT
                   (Postman / App)
                         |
                         |
                 POST /v1/chat/completions
                         |
                         v
             +-------------------------+
             |       AI GATEWAY        |
             |                         |
             |  Request Management     |
             |  Provider Communication |
             |  Retry Handling         |
             |  Timeout Handling       |
             |  Circuit Breaker        |
             |  Concurrency Control    |
             |  Logging and Metrics    |
             +-------------------------+
                         |
                         |
                  HTTP Request
                         |
                         v
             +-------------------------+
             |      MOCK LLM           |
             |                         |
             |  Simulated AI Response  |
             |  Rate Limit Simulation  |
             |  Server Error Simulation|
             |  Latency Simulation     |
             |  Outage Simulation      |
             +-------------------------+
                         |
                         |
                 Provider Response
                         |
                         v
             +-------------------------+
             |       AI GATEWAY        |
             |                         |
             |  Evaluate Response      |
             |  Retry if Applicable    |
             |  Apply Failure Handling |
             |  Generate HTTP Response |
             +-------------------------+
                         |
                         v
                       CLIENT


             OBSERVABILITY COMPONENTS

             +-------------------------+
             |     AI GATEWAY          |
             |       /metrics          |
             +-------------------------+
                         |
                         v
             +-------------------------+
             |       PROMETHEUS        |
             |     Metrics Storage     |
             +-------------------------+
                         |
                         v
             +-------------------------+
             |        GRAFANA          |
             |       Dashboards        |
             +-------------------------+
```

## 3. Kubernetes Deployment Architecture

The applications run inside a local Kubernetes cluster created using kind.

### Application namespaces

| Application | Kubernetes Namespace | Service | Port |
|---|---|---|---|
| AI Gateway | `ai-gateway` | `ai-gateway` | 8000 |
| Mock LLM | `llm-ns` | `mock-llm` | 9000 |

The Gateway communicates with the Mock LLM using its Kubernetes Service DNS name.

```text
http://mock-llm.llm-ns.svc.cluster.local:9000
```

The Gateway is exposed locally using Kubernetes port forwarding:

```powershell
kubectl port-forward -n ai-gateway svc/ai-gateway 8000:8000
```

The Mock LLM can also be accessed locally for administration and testing:

```powershell
kubectl port-forward -n llm-ns svc/mock-llm 9000:9000
```

### Container images

Each application is packaged as an independent Docker image.

- Gateway image contains the Gateway application and its Python dependencies.
- Mock LLM image contains the provider simulation application and its Python dependencies.

The images are built separately and pushed to the configured container registry before deployment.

### Helm deployment

Helm charts are maintained under the `helm/` directory.

Helm manages the Kubernetes resources required by each application, including:

- Deployments
- Services
- Configurations
- Environment variables
- Replica settings
- Container image configuration
- Resource settings, where configured

The applications can be installed or upgraded independently.

Example:

```powershell
helm upgrade --install mock-llm ./helm/mock-llm -n llm-ns
helm upgrade --install ai-gateway ./helm/ai-gateway -n ai-gateway
```

## 4. Application Responsibilities

### 4.1 AI Gateway

The Gateway acts as the intermediary between client applications and the Mock LLM.

Its main responsibilities are:

**Request handling**

- Receives client requests through the `/v1/chat/completions` API.
- Validates incoming request data.
- Manages the request lifecycle.
- Forwards valid requests to the configured provider.

**Provider communication**

- Sends requests to the Mock LLM.
- Receives provider responses.
- Handles upstream HTTP errors and connection failures.

**Reliability**

- Retries supported transient failures.
- Applies retry backoff and jitter.
- Enforces provider and overall request timeouts.
- Uses a circuit breaker to protect against repeated upstream failures.
- Controls the number of concurrent requests.

**Response handling**

- Returns successful provider responses to the client.
- Maps upstream failures to appropriate Gateway HTTP responses.
- Records request and provider metrics.

### 4.2 Mock LLM Provider

The Mock LLM is a simulated upstream AI service.

It does not call a real LLM. Instead, it returns deterministic simulated responses and supports configurable failure behavior.

Its responsibilities include:

- Accepting requests from the Gateway.
- Returning successful simulated responses.
- Generating rate-limit responses.
- Generating server errors.
- Simulating slow responses and timeouts.
- Simulating temporary unavailability.
- Allowing its behavior to be changed through an administration endpoint.

Provider behavior is controlled through:

```text
http://localhost:9000/admin/scenario
```

The testing scripts use this endpoint to change provider behavior before generating traffic.

## 5. Request Lifecycle

The normal request flow is:

1. The client sends a request to the Gateway.
2. The Gateway receives and validates the request.
3. The Gateway checks its request-handling and concurrency controls.
4. The Gateway forwards the request to the Mock LLM.
5. The Mock LLM processes the request and returns a response.
6. The Gateway evaluates the provider response.
7. If successful, the Gateway returns the response to the client.
8. The Gateway records request, latency, and provider metrics.

The client communicates only with the Gateway. The Gateway manages all communication with the upstream provider.

## 6. Failure Handling and HTTP Responses

The Mock LLM can simulate different upstream failure conditions. The Gateway handles these conditions and generates an appropriate response for the client.

| Failure scenario | Provider behavior | Gateway behavior | Client response |
|---|---|---|---|
| Rate limit | HTTP 429 | Retries according to configured retry policy | HTTP 429 if retries are exhausted |
| Server error | HTTP 500 or another 5xx | Retries supported server errors | HTTP 502 if retries are exhausted |
| Timeout | Provider takes too long | Applies timeout and retry limits | HTTP 504 when the request times out |
| Provider outage | Provider is temporarily unavailable | Handles connection or upstream failures | HTTP 502 when upstream failure is exhausted |
| Circuit open | Breaker is already open | Skips the affected provider/model call | HTTP 503 when no usable provider path is available |
| Gateway overloaded | Concurrency capacity is exhausted | Rejects the request rather than allowing unlimited work | HTTP 503 |

The exact result depends on the failure condition, retry policy, request deadline, and circuit-breaker state.

### 6.1 Rate limiting – HTTP 429

The provider returns HTTP 429 when it is receiving more requests than it can currently handle.

The Gateway:

1. Receives the provider's 429 response.
2. Checks the retry policy and any `Retry-After` information.
3. Retries the request when permitted.
4. Returns HTTP 429 to the client if the retries are exhausted.

A new client request is a separate request and may be attempted independently.

### 6.2 Server errors – HTTP 500

The provider returns HTTP 500 when it encounters an internal server error.

The Gateway:

1. Receives the upstream server error.
2. Applies its retry policy.
3. Retries the provider request within the configured limits.
4. Returns HTTP 502 if the upstream server error continues after retries.

### 6.3 Timeout – HTTP 504

A timeout occurs when the provider does not respond within the configured time limit.

The Gateway applies provider-level and overall request deadlines. If the request cannot complete within the allowed time, it stops waiting and returns HTTP 504.

### 6.4 Provider unavailable – HTTP 502

The provider may become temporarily unavailable or fail to accept connections.

The Gateway handles supported connection and upstream failures through its retry mechanism. If it cannot obtain a successful response, it returns HTTP 502.

### 6.5 Circuit breaker – HTTP 503

The circuit breaker protects the Gateway from continuously calling an unhealthy provider.

It has three states:

| State | Description |
|---|---|
| Closed | Requests are allowed normally. Failures are counted. |
| Open | Calls to the affected provider/model are skipped temporarily. |
| Half-open | A test request is allowed to check whether the provider has recovered. |

When the configured failure threshold is reached, the breaker opens. After the recovery interval, it moves to half-open.

- If the test request succeeds, the breaker closes.
- If the test request fails, the breaker opens again.

The circuit-breaker behavior is configured through Gateway settings.

## 7. Retry Mechanism

The Gateway retries supported transient upstream failures.

The retry mechanism includes:

- Configurable maximum retry attempts.
- Exponential backoff.
- Jitter to reduce synchronized retry traffic.
- `Retry-After` handling for rate-limit responses.
- Provider timeout and total request deadline protection.

For example, with a maximum of two retries:

```text
Attempt 1  → Provider failure
Attempt 2  → Provider failure
Attempt 3  → Provider failure

Gateway stops retrying and returns the appropriate HTTP error.
```

The initial request plus two retries results in a maximum of three attempts for that request, subject to the overall request deadline.

## 8. Observability Architecture

The Gateway exposes application metrics through:

```text
GET /metrics
```

Prometheus scrapes this endpoint and collects the metrics at regular intervals.

Grafana uses Prometheus as its data source to display the Gateway's operational behavior.

### Monitoring flow

```text
AI Gateway
    |
    | /metrics
    v
Prometheus
    |
    | Query metrics
    v
Grafana Dashboard
```

### Metrics categories

The Gateway exposes metrics covering:

| Metric category | What it helps observe |
|---|---|
| HTTP requests | Total requests and response status codes |
| Request latency | Time taken to process client requests |
| Provider requests | Number and outcome of upstream attempts |
| Provider errors | Upstream failure types |
| Retry attempts | Number of retries performed |
| Circuit breaker | Current state and breaker transitions |
| In-flight requests | Requests currently being processed |
| Resource usage | Gateway CPU and memory information |

These metrics help identify provider failures, increased latency, retry activity, and circuit-breaker behavior.

## 9. Automated Failure Testing Architecture

The project includes scripts to configure provider behavior and generate traffic.

The scripts are organized by operating system:

```text
scripts/
│
├── Testing-Powershell/
│   ├── control-provider.ps1
│   └── exercise-gateway.ps1
│
└── Testing-Bash/
    ├── control-provider.sh
    └── exercise-gateway.sh
```

### Testing workflow

```text
          Testing Script
                |
                v
       Provider Controller
                |
                v
       Mock LLM Admin API
                |
                v
       Configure Failure Scenario
                |
                v
        Traffic Generator
                |
                v
            AI Gateway
                |
                v
          Mock LLM Provider
                |
                v
        Gateway HTTP Responses
                |
                v
        Test Results / Reports
                |
                v
        Prometheus and Grafana
```

The traffic runner automatically invokes the provider controller. The controller configures the selected provider scenario, and the traffic runner sends requests to the Gateway.

The scripts record request results and latency in generated reports under the `reports/` directory.

### Supported scenarios

| Scenario | Purpose |
|---|---|
| `healthy` | Verify normal successful requests |
| `rate-limit` | Test HTTP 429 handling and retries |
| `server-error` | Test upstream HTTP 500 handling |
| `slow` | Observe increased provider latency |
| `timeout` | Test timeout handling |
| `outage` | Test temporary provider unavailability |
| `down` | Test repeated failures and circuit-breaker behavior |

After each scenario, Grafana can be used to inspect the corresponding metrics and compare the observed behavior with the generated test report.

## 10. Architecture Summary

The project separates client-facing request management from upstream AI provider behavior.

The AI Gateway provides a controlled entry point for client applications and handles provider communication, retries, timeouts, concurrency, and failure responses.

The Mock LLM provides a controllable environment for testing normal and failure conditions without depending on a real external AI service.

Kubernetes and Helm manage application deployment, while Prometheus and Grafana provide observability. Automated testing scripts make it possible to reproduce failure scenarios and evaluate Gateway behavior.