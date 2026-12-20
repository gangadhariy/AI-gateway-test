# AI Gateway Load Testing and HPA Validation

## 1. Overview

This directory contains load-testing scripts used to evaluate the performance, stability, and scalability of the AI Gateway.

The project uses **Grafana k6** to generate HTTP traffic against the AI Gateway and Kubernetes Horizontal Pod Autoscaler (HPA) to automatically scale gateway replicas based on CPU utilization.

The load-testing exercise validates:

- Gateway performance under increasing traffic.
- Request throughput and response latency.
- HTTP request success and failure rates.
- Gateway resource consumption.
- Kubernetes HPA autoscaling behaviour.
- Scale-up and scale-down of gateway replicas.

## 2. Tools Used

| Tool | Purpose |
|---|---|
| Grafana k6 | Generates load using virtual users. |
| Metrics Server | Provides CPU and memory metrics to Kubernetes. |
| Kubernetes HPA | Automatically scales gateway replicas. |
| Prometheus | Collects gateway application metrics. |
| Grafana | Visualizes gateway performance and resource usage. |
| kind | Runs the local Kubernetes cluster. |

## 3. Prerequisites

Before running the load test, make sure:

- Docker Desktop is running.
- The kind Kubernetes cluster is available.
- AI Gateway is deployed and running.
- Mock LLM provider is deployed and accessible.
- Prometheus and Grafana are running.
- Gateway Service is available in the `ai-gateway` namespace.
- HPA is configured for the AI Gateway.

Check the cluster:

```powershell
kubectl get nodes
```

Check the gateway:

```powershell
kubectl get pods -n ai-gateway
```

Check the mock provider:

```powershell
kubectl get pods -n llm-ns
```

## 4. Install Kubernetes Metrics Server

### Why Metrics Server is required

Kubernetes HPA needs resource utilization metrics to decide when to scale workloads.

Metrics Server collects CPU and memory usage from Kubernetes nodes and exposes those metrics through the Kubernetes Metrics API.

Without Metrics Server, HPA may display:

```text
cpu: <unknown>/70%
```

This means HPA cannot obtain the required CPU utilization metrics.

### Install Metrics Server

Apply the official Metrics Server deployment manifest:

```powershell
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
```

Verify the deployment:

```powershell
kubectl get deployment metrics-server -n kube-system
```

### Configure Metrics Server for a local kind cluster

In a local kind cluster, kubelet certificates may not contain the IP SANs required for certificate validation.

This can cause Metrics Server to report errors similar to:

```text
tls: failed to verify certificate:
x509: cannot validate certificate for IP because it doesn't contain any IP SANs
```

For this local development environment, configure Metrics Server to skip kubelet certificate verification.

Edit the deployment:

```powershell
kubectl edit deployment metrics-server -n kube-system
```

Find the container's existing `args` section and add:

```yaml
- --kubelet-insecure-tls
```

Make sure the new argument has the same indentation as the other arguments.

The complete arguments should look similar to:

```yaml
args:
  - --cert-dir=/tmp
  - --secure-port=10250
  - --kubelet-preferred-address-types=InternalIP,ExternalIP,Hostname
  - --kubelet-use-node-status-port
  - --metric-resolution=15s
  - --kubelet-insecure-tls
```

Save the file and close the editor.

**Security note:** `--kubelet-insecure-tls` disables certificate verification when Metrics Server connects to kubelets. It is a workaround for this local development cluster and should not be used as a production security configuration.

### Verify Metrics Server

Check whether the deployment is ready:

```powershell
kubectl rollout status deployment/metrics-server -n kube-system
```

Check node resource metrics:

```powershell
kubectl top nodes
```

Check pod resource metrics:

```powershell
kubectl top pods -n ai-gateway
```

If these commands return CPU and memory values, Metrics Server is successfully providing resource metrics.

## 5. Configure and Verify HPA

The AI Gateway uses a Horizontal Pod Autoscaler to scale replicas according to CPU utilization.

Current HPA configuration:

| Configuration | Value |
|---|---:|
| Minimum replicas | 2 |
| Maximum replicas | 5 |
| Target CPU utilization | 70% |

Check HPA:

```powershell
kubectl get hpa -n ai-gateway
```

Expected output should show CPU utilization instead of `<unknown>`.

Example:

```text
NAME         REFERENCE               TARGETS       MINPODS   MAXPODS   REPLICAS
ai-gateway   Deployment/ai-gateway   25%/70%       2         5         2
```

The actual CPU percentage will vary depending on current workload.

## 6. Install Grafana k6 on Windows

Grafana k6 is an open-source load-testing tool that generates traffic using virtual users (VUs).

It provides metrics such as:

- Total HTTP requests.
- Requests per second.
- Average response time.
- p90, p95 and p99 latency.
- HTTP request failure rate.
- Virtual user count.

### Install using Windows Package Manager

Open PowerShell and run:

```powershell
winget install --id Grafana.k6 --exact
```

Verify installation:

```powershell
k6 version
```

If PowerShell cannot find k6 immediately after installation, close and reopen the terminal so the updated PATH is loaded.

## 7. Load Testing Script

The load-testing script is located at:

```text
scripts/
└── Load-Testing/
    ├── README.md
    ├── loadtesting.js
    └── images/
        ├── grafana-overview.webp
        ├── grafana-latency-and-circuit-breaker.webp
        └── grafana-resource-usage.webp
```

The script sends POST requests to the AI Gateway chat completion endpoint.

### Test configuration

The current test uses a staged ramp-up pattern.

```javascript
export const options = {
    stages: [
        { duration: '30s', target: 10 },
        { duration: '30s', target: 25 },
        { duration: '30s', target: 50 },
        { duration: '30s', target: 75 },
        { duration: '30s', target: 100 },
        { duration: '30s', target: 120 },
        { duration: '30s', target: 0 },
    ],
};
```

The stages gradually increase virtual users and then reduce them to zero.

| Stage | Duration | Target VUs |
|---|---:|---:|
| 1 | 30 seconds | 10 |
| 2 | 30 seconds | 25 |
| 3 | 30 seconds | 50 |
| 4 | 30 seconds | 75 |
| 5 | 30 seconds | 100 |
| 6 | 30 seconds | 120 |
| 7 | 30 seconds | 0 |

Total planned test duration: **3 minutes 30 seconds**.

The number of virtual users does not directly represent requests per second. Each virtual user repeatedly executes the test iteration, and actual throughput depends on response time and the sleep interval.

## 8. Run the Load Test

### Step 1: Start port forwarding

The test script uses the local gateway endpoint:

```text
http://localhost:8000
```

Start port forwarding:

```powershell
kubectl port-forward svc/ai-gateway 8000:8000 -n ai-gateway
```

Keep this PowerShell terminal running.

### Step 2: Run k6

Open another PowerShell terminal.

Navigate to the project root:

```powershell
cd C:\Users\ganga\Downloads\gateway-folder
```

Execute:

```powershell
k6 run .\scripts\Load-Testing\loadtesting.js
```

k6 will gradually increase the number of virtual users according to the configured stages.

### Step 3: Observe the test results

After the test finishes, k6 prints a summary containing:

- Total requests.
- Requests per second.
- Average HTTP request duration.
- Median response time.
- p90 and p95 latency.
- HTTP request failure rate.
- Maximum virtual users.

## 9. Monitor HPA During Load Testing

While k6 is running, open another PowerShell terminal.

Watch HPA:

```powershell
kubectl get hpa -n ai-gateway -w
```

Watch gateway pods:

```powershell
kubectl get pods -n ai-gateway -w
```

Monitor resource usage:

```powershell
kubectl top pods -n ai-gateway
```

### Expected HPA behaviour

Initially, the gateway starts with two replicas.

When CPU utilization increases above the configured target of 70%, HPA calculates the desired replica count and scales the deployment.

Example progression:

```text
2 replicas
    |
    | CPU utilization increases
    v
3 replicas
    |
    | CPU utilization remains high
    v
4 replicas
    |
    v
5 replicas
```

The actual scaling sequence depends on CPU utilization, HPA calculation, and Kubernetes scaling behaviour. It may not increase one replica at a time.

The deployment cannot exceed the configured maximum of five replicas.

## 10. Monitor Performance in Grafana

Open Grafana and navigate to the AI Gateway dashboard.

Observe the following panels during the test.

| Dashboard Panel | What it measures |
|---|---|
| Total Chat Completion Requests | Total number of chat completion requests. |
| HTTP Status Codes | Distribution of HTTP response status codes. |
| Request Rate (RPS) | Number of requests processed per second. |
| Gateway Retries per Minute | Number of retry attempts. |
| Chat Completion Latency Percentiles | p50, p95 and p99 request latency. |
| Provider Errors by Type | Errors returned by the upstream provider. |
| Circuit Breaker State | Current circuit breaker state. |
| In-flight Requests | Requests currently being processed. |
| Active Upstream Requests | Active requests to the LLM provider. |
| Requests Waiting for Capacity | Requests waiting for gateway capacity. |
| Gateway CPU Usage | Gateway CPU consumption. |
| Gateway Memory Usage | Gateway memory consumption. |
| Gateway Process Threads | Number of gateway process threads. |

These panels help identify performance bottlenecks, resource pressure, and gateway behaviour under increasing traffic.

### 10.1 Grafana Dashboard: Request Traffic and HTTP Status Codes

![Grafana overview - request traffic and HTTP status codes](images/grafana-overview.webp)

This dashboard displays:

- Total chat completion requests.
- HTTP response status codes.
- Request rate in requests per second.
- Gateway retry activity.

### 10.2 Grafana Dashboard: Latency and Gateway Behaviour

![Grafana latency percentiles and gateway behaviour](images/grafana-latency-and-circuit-breaker.webp)

This dashboard displays:

- p50, p95 and p99 latency.
- Retry attempts per second.
- Circuit breaker state.
- In-flight requests.

### 10.3 Grafana Dashboard: Gateway Resource Utilization

![Grafana gateway resource utilization](images/grafana-resource-usage.webp)

This dashboard displays:

- Active upstream requests.
- Requests waiting for capacity.
- Gateway CPU usage.
- Gateway memory usage.
- Gateway process threads.

These screenshots provide visual evidence of the gateway's behaviour during the load-testing exercise.

## 11. Understanding k6 Performance Metrics

### Requests per second (RPS)

RPS represents the number of HTTP requests processed per second.

Higher RPS indicates greater request throughput, but it should be evaluated alongside latency and error rates.

### Average latency

Average latency represents the mean time taken to complete HTTP requests.

### Percentile latency

Percentiles help understand how response times are distributed.

| Percentile | Meaning |
|---|---|
| p50 | 50% of requests completed within this duration. |
| p90 | 90% of requests completed within this duration. |
| p95 | 95% of requests completed within this duration. |
| p99 | 99% of requests completed within this duration. |

For example, if p95 latency is 1.53 seconds, 95% of requests completed within 1.53 seconds, while the remaining 5% took longer.

### HTTP request failure rate

This represents the percentage of HTTP requests that k6 considers failed.

A low failure rate indicates better request reliability, but a successful HTTP status check alone does not establish that every application-level behaviour is correct.

## 12. Actual Load Testing Results

The following results were recorded during the HPA validation exercise.

### k6 results

| Metric | Observed Result |
|---|---:|
| Total HTTP requests | 15,098 |
| Average throughput | 71.79 requests/sec |
| Average latency | 553.24 ms |
| Median latency | 428.56 ms |
| p90 latency | 1.00 sec |
| p95 latency | 1.53 sec |
| Maximum latency | 5.92 sec |
| Failed HTTP requests | 0 |
| Successful HTTP checks | 100% |
| Maximum virtual users | 119 |
| Test duration | 3 minutes 30 seconds |

### HPA results

Observed HPA output:

```text
NAME         REFERENCE               TARGETS         MINPODS   MAXPODS   REPLICAS
ai-gateway   Deployment/ai-gateway   cpu: 102%/70%   2         5         5
```

This confirms that CPU utilization exceeded the configured 70% target and HPA scaled the deployment to five replicas.

Three additional gateway pods were created, bringing the replica count from two to five.

### Grafana observations

During the test, the dashboard showed:

- Successful HTTP 200 responses.
- No gateway retry activity.
- Circuit breaker remained closed.
- No sustained requests waiting for capacity.
- CPU utilization increased during the load.
- Gateway memory usage remained around 58–65 MiB in the displayed period.

The displayed Grafana values are dashboard observations and may differ from the k6 summary because the metrics use different collection and aggregation methods.

## 13. Verify Scale-Down After Testing

Once the k6 test finishes, traffic decreases and CPU utilization should return towards normal levels.

Watch the HPA:

```powershell
kubectl get hpa -n ai-gateway -w
```

Watch the pods:

```powershell
kubectl get pods -n ai-gateway -w
```

HPA may take some time to scale down because Kubernetes uses a scale-down stabilization window and scaling policies.

Once CPU utilization remains low, the replica count should eventually decrease towards the configured minimum of two.

## 14. Troubleshooting

### Problem 1: HPA shows CPU as unknown

Example:

```text
cpu: <unknown>/70%
```

Check Metrics Server:

```powershell
kubectl get pods -n kube-system
```

Check its logs:

```powershell
kubectl logs deployment/metrics-server -n kube-system
```

Verify metrics:

```powershell
kubectl top nodes
kubectl top pods -n ai-gateway
```

If kubelet certificate validation fails in the local kind cluster, check the `--kubelet-insecure-tls` configuration.

### Problem 2: k6 command is not recognized

Check whether k6 is installed:

```powershell
k6 version
```

If it is not recognized, reopen PowerShell to refresh PATH after installation.

### Problem 3: Connection refused on localhost:8000

Verify that port forwarding is running:

```powershell
kubectl port-forward svc/ai-gateway 8000:8000 -n ai-gateway
```

Check the gateway Service:

```powershell
kubectl get svc -n ai-gateway
```

Check gateway pods:

```powershell
kubectl get pods -n ai-gateway
```

### Problem 4: HPA does not scale

Check HPA details:

```powershell
kubectl describe hpa ai-gateway -n ai-gateway
```

Check current CPU utilization:

```powershell
kubectl top pods -n ai-gateway
```

Check that the Deployment has CPU resource requests configured. HPA's CPU utilization target is calculated relative to CPU requests.

### Problem 5: New pods remain Pending

Check pod events:

```powershell
kubectl describe pods -n ai-gateway
```

Check node resources:

```powershell
kubectl describe nodes
```

Insufficient node resources can prevent additional replicas from being scheduled.

## 15. Conclusion

This load-testing exercise validates the AI Gateway's ability to handle increasing traffic and demonstrates Kubernetes-based horizontal autoscaling.

Grafana k6 generates controlled traffic using virtual users, while Metrics Server provides CPU and memory utilization metrics to Kubernetes.

HPA uses these metrics to automatically adjust the number of gateway replicas according to the configured CPU target.

The exercise demonstrates:

1. Load generation using Grafana k6.
2. Performance measurement through throughput and latency percentiles.
3. Resource monitoring using Prometheus and Grafana.
4. Kubernetes CPU-based horizontal autoscaling.
5. Scale-up and scale-down behaviour of the gateway deployment.

The combination of load testing, monitoring, and autoscaling provides a practical way to evaluate the gateway's reliability and scalability under workload pressure.