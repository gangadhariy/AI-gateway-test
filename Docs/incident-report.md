# Incident Report – AI Gateway Upstream Failure Simulation

## 1. Incident Summary

| Field | Details |
|---|---|
| Incident ID | INC-001 |
| Service | AI Gateway |
| Environment | Kubernetes (kind) |
| Severity | SEV-2 (Demonstration Classification) |
| Faulty release under test | v1.1.0 |
| Rollback version | v1.0.0 |
| Follow-up release | v1.1.1 |
| Main symptom | Increased HTTP 502 responses |
| Status | Resolved in the simulation |

### Executive Summary

This incident was deliberately simulated to demonstrate an end-to-end SRE incident-management workflow.

After deploying AI Gateway v1.1.0, an upstream failure was injected into the Mock LLM Provider through its administrative API using Postman. The provider was configured to return HTTP 500 responses; the Gateway translated the exhausted upstream failures into HTTP 502 responses for clients.

Prometheus collected the Gateway metrics and the Grafana dashboard showed a sudden increase in HTTP 502 responses. The team then rolled back the Gateway release to the previously verified v1.0.0 version.

After triage and log investigation, the Mock LLM Provider was returned to its healthy scenario through Postman to simulate resolution of the upstream issue. A follow-up Gateway release, v1.1.1, was then deployed and verified. The Grafana dashboard showed the HTTP 502 rate decreasing to zero.

> **Simulation note:** The provider failure was intentionally injected. Returning the provider to its healthy scenario simulates upstream remediation; this exercise does not claim that a real provider code defect was fixed.

## 2. Incident Detection – Grafana Shows a 502 Increase

The incident was detected through the AI Gateway Grafana dashboard, which displays metrics collected by Prometheus.

After v1.1.0 was deployed and the provider failure was injected, the HTTP Status Codes panel showed a sudden increase in HTTP 502 responses. The dashboard also provided context through request rate and retry metrics.

**Evidence – HTTP 502 increase:**

![Grafana dashboard showing the increase in HTTP 502 responses](Images/01-grafana-502-error-spike.webp)

Indicators reviewed:
- HTTP requests by status code.
- Provider errors.
- Gateway retry attempts.
- Chat completion latency.
- Circuit breaker state.
- In-flight requests.

The increase in HTTP 502 responses indicated that chat completion requests were failing because of upstream provider errors.

## 3. Impact Assessment

The simulated incident affected the Gateway's primary chat completion API.

| Area | Impact |
|---|---|
| Chat completion API | Requests returned HTTP 502 while the upstream failure was active |
| Upstream provider | Deliberately configured to return server errors |
| Gateway availability | Chat completion functionality was degraded |
| Kubernetes Pods | Pods could remain `Running` even while application requests failed |
| Monitoring | Prometheus and Grafana remained available to show the failure |

Clients experienced failed chat completion requests while the upstream failure scenario was active.

## 4. Mitigation – Roll Back to v1.0.0

The first mitigation action was to return the Gateway deployment to the previously verified v1.0.0 release.

**Step 1: Check Helm release history**

```powershell
helm history ai-gateway -n ai-gateway
```

**Step 2: Identify the revision containing v1.0.0 and roll back**

```powershell
helm rollback ai-gateway <STABLE_REVISION> -n ai-gateway
```

**Step 3: Verify the rollout**

```powershell
kubectl rollout status deployment/ai-gateway -n ai-gateway
kubectl get pods -n ai-gateway
kubectl get deployment ai-gateway -n ai-gateway
```

**Evidence – Helm reports the v1.0.0 deployment upgrade completed:**

![Helm deployment output for Gateway v1.0.0](Images/02-helm-rollback-v1.0.0.webp)

The screenshot records the Helm deployment of image tag `v1.0.0` (revision 6). Confirm the actual rollback revision from `helm history` when reproducing the exercise.

**Mitigation note:** Rolling back changes the Gateway release; it does not, by itself, repair an upstream provider that is still returning errors. Full recovery is verified after the provider is restored to its healthy scenario in Section 6.

## 5. Root-Cause Analysis

After mitigation, the investigation focused on identifying why the Gateway was returning HTTP 502.

### Step 1: Investigate Gateway logs

```powershell
kubectl logs deployment/ai-gateway -n ai-gateway --all-pods=true --since=15m --prefix
```

Review the logs for:
- Upstream HTTP 500 responses.
- Provider request failures.
- Retry attempts.
- Exhausted retry operations.
- Upstream error messages.

### Step 2: Verify Gateway Pods

```powershell
kubectl get pods -n ai-gateway
```

### Step 3: Verify the Mock LLM Provider

```powershell
kubectl get pods -n llm-ns
kubectl get svc mock-llm -n llm-ns
kubectl get endpoints mock-llm -n llm-ns
```

### Identified cause

The failure was intentionally injected through the Mock LLM Provider's administrative API. The configured `failure_rate` caused the provider to return HTTP 500 server errors. The Gateway retried upstream requests according to its configured retry policy and returned HTTP 502 to clients after the retry attempts were exhausted.

This was a controlled upstream-failure simulation, not evidence of an incorrect Gateway provider URL or Kubernetes connectivity configuration.

## 6. Remediation – Restore the Mock LLM Provider

After identifying the simulated upstream failure, the Mock LLM Provider was returned to its healthy scenario through Postman. This represents recovery of the upstream dependency.

First, ensure the provider's Postman port-forward is active:

```powershell
kubectl port-forward svc/mock-llm 9000:9000 -n llm-ns
```

In Postman, create the following request:

| Setting | Value |
|---|---|
| Method | `POST` |
| URL | `http://localhost:9000/admin/scenario` |
| Body | `raw` → `JSON` |
| Header | `Content-Type: application/json` |

Request body:

```json
{
  "preset": "healthy"
}
```

Click **Send** and confirm that the admin API accepts the configuration.

## 7. Deploy the Follow-up Gateway Release – v1.1.1

After restoring the upstream provider, the follow-up Gateway image v1.1.1 was deployed. In this simulation, v1.1.1 represents the next release following investigation and remediation.

**Build the image:**

```powershell
docker build -t gangadhariy/ai-gateway:v1.1.1 .\gateway
```

**Push the image:**

```powershell
docker push gangadhariy/ai-gateway:v1.1.1
```

**Deploy v1.1.1 using Helm:**

```powershell
helm upgrade --install ai-gateway .\helm\ai-gateway -n ai-gateway --set image.tag=v1.1.1
```

**Evidence – Helm deployment of v1.1.1:**

![Helm deployment output for Gateway v1.1.1](Images/03-helm-deploy-v1.1.1.webp)

**Verify the deployment:**

```powershell
kubectl rollout status deployment/ai-gateway -n ai-gateway
kubectl get pods -n ai-gateway
kubectl get deployment ai-gateway -n ai-gateway
```

## 8. Recovery and Verification – HTTP 502 Rate Decreases

After the provider was restored and v1.1.1 was deployed, the Gateway was checked to ensure that the application and its upstream dependency were operating normally.

**Application health checks:**

```powershell
Invoke-RestMethod http://localhost:8000/health/live
Invoke-RestMethod http://localhost:8000/health/ready
```

**Kubernetes status:**

```powershell
kubectl get pods -n ai-gateway
kubectl get deployment ai-gateway -n ai-gateway
```

**Prometheus target verification:**

```promql
up{job="ai-gateway"}
```

Expected value: `1` for a healthy scrape target.

**Grafana verification:**

The dashboard was reviewed to confirm:
- HTTP 502 response rate decreased to zero.
- Successful HTTP 200 responses resumed.
- Provider errors returned to normal.
- Retry activity returned to normal.
- Chat completion latency recovered.

**Evidence – Grafana shows the HTTP 502 rate decreasing to zero:**

![Grafana dashboard showing HTTP 502 responses decreasing to zero](Images/04-grafana-502-errors-recovered.webp)

The screenshot shows the HTTP 502 rate falling to zero in the displayed time window. This, together with successful health checks and normal chat completion responses, was used to verify recovery.

## 9. Preventive Actions

| Area | Preventive action |
|---|---|
| Deployment | Validate new versions before deployment |
| Testing | Perform chat completion smoke tests after deployment |
| Monitoring | Monitor HTTP 5xx rates and provider failures |
| Alerting | Configure alerts for sustained HTTP error increases |
| Rollback | Maintain a previously verified stable image and Helm revision |
| Observability | Monitor latency, retries, provider errors, and circuit breaker state |
| Dependency management | Monitor upstream provider availability and response status |

## 10. Lessons Learned

1. Kubernetes Pod health does not guarantee application-level functionality.
2. Application-level metrics are essential for identifying upstream failures.
3. Grafana and Prometheus help detect abnormal HTTP error rates.
4. Helm rollback provides a practical way to revert a Gateway release.
5. Logs help identify failures originating from upstream dependencies.
6. Versioned container images simplify deployment and recovery.
7. An upstream dependency must also be healthy before end-to-end service recovery can be confirmed.
8. Post-deployment health checks and dashboard verification are essential.

## 11. Final Incident Status

| Activity | Status |
|---|---|
| Upstream failure injected through Postman | Completed |
| Increase in HTTP 502 responses observed in Grafana | Completed |
| Incident triage performed | Completed |
| Gateway rolled back to v1.0.0 | Completed |
| Gateway logs investigated | Completed |
| Mock LLM Provider restored to healthy scenario | Completed |
| Gateway v1.1.1 deployed | Completed |
| HTTP 502 rate observed decreasing to zero | Completed |
| Final health and monitoring verification | Completed |

### Conclusion

This incident simulation demonstrates an end-to-end SRE incident-management workflow.

An upstream server-error scenario was deliberately activated through the Mock LLM Provider's administrative API. The Gateway returned HTTP 502 responses after its upstream retry policy was exhausted, and the increase was visible in Grafana.

The Gateway was rolled back to the previously verified v1.0.0 release. Logs were investigated to identify the upstream failure, the Mock LLM Provider was returned to its healthy scenario through Postman, and the follow-up Gateway release v1.1.1 was deployed.

The final Grafana screenshot shows the HTTP 502 rate decreasing to zero. Together with application health checks and successful chat completion requests, this completed the simulated recovery workflow.
