# AI Gateway – Testing Scripts

## 1. Overview

The testing scripts help verify how the AI Gateway behaves under different upstream provider conditions.

The project includes two types of scripts:

- **Provider controller:** Changes the mock LLM provider's behavior, such as introducing latency or simulating an outage.
- **Gateway traffic runner:** Sends requests to the AI Gateway and records the responses and latency.

The traffic runner automatically configures the provider scenario before sending requests. Therefore, you do not need to run the provider controller manually before each test.

## 2. Script locations

```text
gateway-folder/
└── scripts/
    ├── Testing-Powershell/
    │   ├── control-provider.ps1
    │   └── exercise-gateway.ps1
    │
    └── Testing-Bash/
        ├── control-provider.sh
        └── exercise-gateway.sh
```

## 3. Before testing

Open two PowerShell terminals and start the port-forwarding commands.

**Terminal 1 – AI Gateway**

```powershell
kubectl port-forward -n ai-gateway svc/ai-gateway 8000:8000
```

**Terminal 2 – Mock LLM Provider**

```powershell
kubectl port-forward -n llm-ns svc/mock-llm 9000:9000
```

Keep both terminals running while testing.

Check gateway health:

```powershell
Invoke-WebRequest http://localhost:8000/health/live
```

Check provider configuration:

```powershell
Invoke-RestMethod http://localhost:9000/admin/scenario
```

## 4. Windows PowerShell testing

Navigate to the project directory:

```powershell
cd gateway-folder
```

All the following tests use `exercise-gateway.ps1`. It automatically configures the mock provider and sends requests through the gateway.



### Test 1 – Healthy scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario healthy -Requests 10 -Concurrency 2
```

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario healthy` | Configures the mock provider to behave normally without injecting failures. |
| `-Requests 10` | Sends 10 requests through the gateway. |
| `-Concurrency 2` | Runs up to 2 requests simultaneously. |

**Expected result:** All requests should succeed with HTTP 200.

**After the test:** Open the Grafana dashboard and monitor request count, success rate, latency, and gateway metrics.

### Test 2 – Slow provider scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario slow -Requests 5 -Concurrency 1
```

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario slow` | Configures the mock provider to introduce additional response latency. |
| `-Requests 5` | Sends 5 requests through the gateway. |
| `-Concurrency 1` | Sends one request at a time. |

**Expected result:** Requests should succeed with HTTP 200, but response latency should be higher than in the healthy scenario.

**After the test:** Open Grafana and monitor request latency and request duration.

### Test 3 – Server-error scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario server-error -Requests 5 -Concurrency 1
```

**Purpose:**
- Configures the provider to return HTTP 500 errors.
- Tests gateway handling of upstream server failures.
- Verifies retry behavior.

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario server-error` | Activates upstream server-error simulation. |
| `-Requests 5` | Sends 5 requests through the gateway. |
| `-Concurrency 1` | Sends requests sequentially, one at a time. |

**Expected result:** HTTP 502 after retries are exhausted.

**After the test:** Open Grafana and monitor request failures, upstream errors, retry metrics, and response status codes.

### Test 4 – Rate-limit scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario rate-limit -Requests 5 -Concurrency 1
```

**Purpose:**
- Configures the provider to return HTTP 429 rate-limit responses.
- Tests gateway retry behavior.
- Checks how the gateway handles exhausted retries.

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario rate-limit` | Activates rate-limit simulation. |
| `-Requests 5` | Sends 5 requests through the gateway. |
| `-Concurrency 1` | Sends requests sequentially, one at a time. |

**Expected result:** HTTP 429 after retries are exhausted.

**After the test:** Open Grafana and monitor request failures, HTTP 429 responses, retry metrics, and request duration.

### Test 5 – Timeout scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario timeout -Requests 5 -Concurrency 1
```

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario timeout` | Configures the mock provider with a response delay that exceeds the gateway's upstream timeout. |
| `-Requests 5` | Sends 5 requests through the gateway. |
| `-Concurrency 1` | Sends one request at a time. |

**Expected result:** Requests should fail with HTTP 504 after the gateway's timeout and retry handling.

**After the test:** Open Grafana and monitor request failures, latency, timeout-related metrics, and retry metrics if configured.

### Test 6 – Upstream outage scenario

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario outage -Requests 5 -Concurrency 1
```

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario outage` | Configures the mock provider to become temporarily unavailable. |
| `-Requests 5` | Sends 5 requests through the gateway. |
| `-Concurrency 1` | Sends one request at a time. |

**Expected result:** Requests should fail after the gateway's retry handling. In our test, the gateway returned HTTP 502.

**After the test:** Open Grafana and monitor request failures, upstream errors, retries, and gateway response status codes.

### Test 7 – Circuit breaker scenario

For this test, run the gateway with one replica so that requests reach the same gateway process and its circuit-breaker state.

```powershell
kubectl scale deployment ai-gateway -n ai-gateway --replicas=1
```

Run the test:

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario down -Requests 7 -Concurrency 1
```

**Argument explanation:**

| Argument | Purpose |
|---|---|
| `-Scenario down` | Configures the mock provider to become unavailable. |
| `-Requests 7` | Sends 7 requests through the gateway to exercise the circuit breaker. |
| `-Concurrency 1` | Sends one request at a time so the failures occur sequentially. |

**Expected result:** In our test, the first five requests returned HTTP 502. The next two returned HTTP 503 because the circuit breaker opened and prevented further calls to the unavailable provider.

**After the test:** Open Grafana and monitor request failures, gateway response codes, and circuit-breaker metrics if configured.

Restore the gateway to two replicas after testing:

```powershell
kubectl scale deployment ai-gateway -n ai-gateway --replicas=2
```

## 5. Grafana monitoring

After **every testing scenario**, open Grafana and inspect the AI Gateway dashboard.

Monitor these metrics where available:

- Total requests received by the gateway.
- Successful and failed requests.
- HTTP response status codes.
- Request latency and duration.
- Upstream provider errors.
- Gateway retry count.
- Circuit-breaker state and activity.

Compare the dashboard before and after each scenario to understand how the gateway responds to different provider conditions.

## 6. Test reports

The traffic runner generates test reports in the `reports/` directory.

Example:

```text
reports/
├── gateway-traffic-<timestamp>.csv
└── gateway-traffic-<timestamp>.txt
```

The reports help review individual request results, HTTP status codes, and response latency.

## 7. Linux Bash testing

The Bash scripts are available separately under:

```text
scripts/Testing-Bash/
```

The Bash traffic runner also handles provider scenario configuration before sending gateway requests.

Use the Bash script's actual supported command-line syntax when running it. The PowerShell commands and arguments documented above should not be assumed to work unchanged in Bash.