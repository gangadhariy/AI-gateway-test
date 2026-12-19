# AI Gateway – SRE Assessment Project

## 1. Project Overview

This project implements a self-hosted AI Gateway and a Mock LLM Provider deployed locally on a Kubernetes `kind` cluster.

The AI Gateway acts as an intermediary between client applications and an upstream LLM provider. It receives client requests, manages communication with the provider, handles failures, and returns appropriate HTTP responses.

The Mock LLM Provider simulates an external AI service. It can return successful responses and simulate different failure conditions such as rate limits, server errors, high latency, timeouts, and temporary unavailability.

The project demonstrates reliability, observability, containerization, Kubernetes deployment, Helm-based configuration, and automated failure testing.

## 2. Project Objectives

- Build an AI Gateway that manages requests to an upstream LLM provider.
- Simulate provider failures using a Mock LLM application.
- Implement retry handling, timeout protection, and circuit-breaker functionality.
- Return appropriate HTTP status codes when upstream requests fail.
- Expose application metrics through the `/metrics` endpoint.
- Monitor gateway performance using Prometheus and Grafana.
- Deploy and manage applications using Kubernetes and Helm.
- Automate traffic generation and failure-scenario testing.

## 3. High-Level Architecture

```text
                 Client / Postman
                        |
                        | POST /v1/chat/completions
                        v
              +---------------------+
              |     AI Gateway      |
              |   Kubernetes        |
              |   Namespace:        |
              |    ai-gateway       |
              +---------------------+
                        |
                        | Forward request
                        v
              +---------------------+
              |    Mock LLM         |
              |   Kubernetes        |
              |   Namespace:        |
              |      llm-ns         |
              +---------------------+
                        |
                        | Response / Error
                        v
              +---------------------+
              |     AI Gateway      |
              | Retry / Timeout /   |
              | Circuit Breaker     |
              +---------------------+
                        |
                        v
                  Client Response

              Monitoring:
              AI Gateway /metrics
                        |
                        v
                   Prometheus
                        |
                        v
                    Grafana
```

For the detailed architecture and request lifecycle, see [Architecture Documentation](docs/architecture.md).

## 4. Main Components

| Component | Responsibility |
|---|---|
| AI Gateway | Receives and manages client requests |
| Mock LLM Provider | Simulates an upstream AI service |
| Kubernetes kind | Runs the applications locally |
| Docker | Builds container images |
| Helm | Deploys and manages Kubernetes applications |
| Prometheus | Collects gateway metrics |
| Grafana | Visualizes application and reliability metrics |
| PowerShell scripts | Automate provider scenarios and gateway traffic |
| Bash scripts | Provide Linux-based testing automation |

## 5. Technology Stack

- Python
- FastAPI
- HTTPX
- Docker
- Kubernetes
- kind
- Helm
- Prometheus
- Grafana
- PowerShell
- Bash
- Postman

## 6. Project Folder Structure

```text
gateway-folder/
│
├── gateway/
│   ├── app/
│   │   └── gateway_aigw.py
│   ├── Dockerfile
│   └── requirements.txt
│
├── mock-provider/
│   ├── app/
│   │   └── mock_provider.py
│   ├── Dockerfile
│   └── requirements.txt
│
├── helm/
│   ├── ai-gateway/
│   │   ├── Chart.yaml
│   │   ├── values.yaml
│   │   └── templates/
│   └── mock-llm/
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
│
├── scripts/
│   ├── Testing-Bash/
│   │   ├── control-provider.sh
│   │   └── exercise-gateway.sh
│   │
│   ├── Testing-Powershell/
│   │   ├── control-provider.ps1
│   │   └── exercise-gateway.ps1
│   │
│   └── Monitoring/
│       ├── install-monitoring.ps1
│       ├── install-monitoring.sh
│       ├── cleanup-monitoring.ps1
│       ├── cleanup-monitoring.sh
│       └── config/
│
├── reports/
│
├── docs/
│   ├── architecture.md
│   ├── incident-report.md
│   └── ai-usage.md
│
└── README.md
```

### Folder Responsibilities

**gateway/**

Contains the AI Gateway application, its Dockerfile, and Python dependencies. The gateway manages incoming requests, communicates with the provider, handles retries and failures, and exposes metrics.

**mock-provider/**

Contains the Mock LLM application. It simulates an upstream AI provider and supports configurable failure scenarios.

**helm/**

Contains Helm charts used to deploy and configure the Gateway and Mock LLM applications in Kubernetes.

**scripts/**

Contains automation scripts for changing provider behavior, generating traffic, testing failure scenarios, and installing or removing monitoring components.

**reports/**

Stores generated test reports containing request results and traffic information.

**docs/**

Contains detailed architecture, incident analysis, and AI usage documentation.

## 7. Prerequisites

Install the following tools before deployment:

- Docker Desktop
- kubectl
- kind
- Helm
- Git
- Python (for local development or script-related tasks)
- Postman (for API testing)

Verify installations:

```powershell
docker --version
kubectl version --client
kind version
helm version
git --version
python --version
```

## 8. Build and Push Docker Images

The Gateway and Mock LLM are built as separate Docker images.

Replace the registry and image tag values below with the registry and repository used for your assessment.

### Step 1: Set image variables

```powershell
$REGISTRY = "YOUR_REGISTRY"
$TAG = "latest"
```

### Step 2: Log in to the container registry

```powershell
docker login
```

### Step 3: Build the Gateway image

```powershell
docker build -t "$REGISTRY/ai-gateway:$TAG" ./gateway
```

### Step 4: Build the Mock LLM image

```powershell
docker build -t "$REGISTRY/mock-llm:$TAG" ./mock-provider
```

### Step 5: Push both images

```powershell
docker push "$REGISTRY/ai-gateway:$TAG"
docker push "$REGISTRY/mock-llm:$TAG"
```

Make sure the image repository and tag configured in the Helm values files match the images pushed to the registry.

## 9. Create the Local kind Cluster

Create the local Kubernetes cluster:

```powershell
kind create cluster --name ai-gateway-cluster
```

Verify the cluster:

```powershell
kubectl cluster-info --context kind-ai-gateway-cluster
kubectl get nodes
```

Create the application namespaces:

```powershell
kubectl create namespace ai-gateway
kubectl create namespace llm-ns
```

If the namespaces already exist, do not create them again.

## 10. Deploy Applications Using Helm

Both applications are managed through Helm charts.

### Step 1: Deploy the Mock LLM

```powershell
helm upgrade --install mock-llm ./helm/mock-llm -n llm-ns
```

### Step 2: Deploy the AI Gateway

```powershell
helm upgrade --install ai-gateway ./helm/ai-gateway -n ai-gateway
```

The image repository and tag in each chart's `values.yaml` must point to the images you built and pushed.

### Step 3: Verify deployments

```powershell
kubectl get deployments -n ai-gateway
kubectl get pods -n ai-gateway
kubectl get services -n ai-gateway

kubectl get deployments -n llm-ns
kubectl get pods -n llm-ns
kubectl get services -n llm-ns
```

Check pod logs when troubleshooting:

```powershell
kubectl logs -n ai-gateway deployment/ai-gateway
kubectl logs -n llm-ns deployment/mock-llm
```

## 11. Access the Applications Locally

Use Kubernetes port forwarding to access the services from your computer.

Open separate PowerShell terminals.

### Gateway

```powershell
kubectl port-forward -n ai-gateway svc/ai-gateway 8000:8000
```

Gateway endpoints:

| Endpoint | Purpose |
|---|---|
| `GET http://localhost:8000/health/live` | Liveness check |
| `GET http://localhost:8000/health/ready` | Readiness check |
| `POST http://localhost:8000/v1/chat/completions` | Chat completion API |
| `GET http://localhost:8000/metrics` | Prometheus metrics |

### Mock LLM Provider

```powershell
kubectl port-forward -n llm-ns svc/mock-llm 9000:9000
```

Provider administration endpoint:

```text
http://localhost:9000/admin/scenario
```

This endpoint is used by the testing scripts to configure provider behavior.

## 12. Test the Gateway Using Postman

Send a POST request to:

```text
http://localhost:8000/v1/chat/completions
```

Example request:

```json
{
  "model": "mock-model",
  "messages": [
    {
      "role": "user",
      "content": "Hello, how are you?"
    }
  ]
}
```

Set the request header:

```text
Content-Type: application/json
```

A successful request should return an HTTP 200 response.

The gateway forwards the request to the Mock LLM and returns the response to the client.

## 13. Automated Failure Testing

The project includes scripts to simulate provider failures and generate traffic against the Gateway.

The PowerShell scripts are located in:

```text
scripts/Testing-Powershell/
```

The Bash scripts are located in:

```text
scripts/Testing-Bash/
```

### How the testing automation works

The traffic runner automatically calls the provider controller script.

The controller configures the Mock LLM with the selected failure scenario through its administration endpoint.

The traffic runner then sends the configured number of requests to the Gateway and records the HTTP responses and latency.

Generated reports are saved in the `reports/` directory.

You do not need to run the provider controller manually before using the traffic runner.

### PowerShell testing commands

Run the following commands from the project root.

**Healthy scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario healthy -Requests 10 -Concurrency 2
```

- `-Scenario healthy`: Configures the provider to return successful responses.
- `-Requests 10`: Sends 10 requests.
- `-Concurrency 2`: Sends up to 2 requests concurrently.

**Slow provider scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario slow -Requests 5 -Concurrency 1
```

- `-Scenario slow`: Configures higher provider response latency.
- `-Requests 5`: Sends 5 requests.
- `-Concurrency 1`: Sends requests sequentially.

**Timeout scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario timeout -Requests 5 -Concurrency 1
```

- `-Scenario timeout`: Configures provider latency high enough to trigger gateway timeouts.
- `-Requests 5`: Sends 5 requests.
- `-Concurrency 1`: Sends requests sequentially.

**Provider outage scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario outage -Requests 5 -Concurrency 1
```

- `-Scenario outage`: Simulates temporary provider unavailability.
- `-Requests 5`: Sends 5 requests.
- `-Concurrency 1`: Sends requests sequentially.

**Circuit-breaker scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario down -Requests 7 -Concurrency 1
```

- `-Scenario down`: Simulates a provider that cannot be reached.
- `-Requests 7`: Sends 7 requests to exercise the failure threshold.
- `-Concurrency 1`: Sends requests sequentially so the breaker behavior can be observed.

**Server-error scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario server-error -Requests 5 -Concurrency 1
```

- `-Scenario server-error`: Configures the provider to return HTTP 500 errors.
- `-Requests 5`: Sends 5 requests.
- `-Concurrency 1`: Sends requests sequentially.

**Rate-limit scenario**

```powershell
.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario rate-limit -Requests 5 -Concurrency 1
```

- `-Scenario rate-limit`: Configures the provider to return HTTP 429 responses.
- `-Requests 5`: Sends 5 requests.
- `-Concurrency 1`: Sends requests sequentially.

### Monitoring after each test

After every testing scenario, check the Grafana dashboard to observe:

- Total gateway requests
- Successful and failed requests
- HTTP response status codes
- Provider request failures
- Retry attempts
- Request latency
- In-flight requests
- Circuit-breaker state
- Gateway resource usage

Compare the generated traffic report with the metrics displayed in Grafana.

## 14. Monitoring with Prometheus and Grafana

The Gateway exposes metrics through:

```text
http://localhost:8000/metrics
```

Prometheus scrapes the Gateway metrics endpoint and stores the collected time-series data.

Grafana uses Prometheus as its data source to display dashboards.

### Access Prometheus

```powershell
kubectl port-forward -n default service/prometheus-server 9090:80
```

Open:

```text
http://localhost:9090
```

### Access Grafana

```powershell
kubectl port-forward -n default service/grafana 3000:80
```

Open:

```text
http://localhost:3000
```

The configured Prometheus data source is:

```text
http://prometheus-server.default.svc.cluster.local
```

Verify that Prometheus is scraping the Gateway:

```promql
up{job="ai-gateway"}
```

An output value of `1` indicates that Prometheus can scrape the Gateway successfully.

## 15. Kubernetes Operations

Useful commands for checking the application:

```powershell
kubectl get nodes
kubectl get pods -A
kubectl get deployments -n ai-gateway
kubectl get services -n ai-gateway
kubectl get pods -n llm-ns
kubectl get services -n llm-ns
kubectl describe pod -n ai-gateway <pod-name>
kubectl logs -n ai-gateway deployment/ai-gateway
kubectl logs -n llm-ns deployment/mock-llm
```

Restart a deployment:

```powershell
kubectl rollout restart deployment/ai-gateway -n ai-gateway
```

Check rollout status:

```powershell
kubectl rollout status deployment/ai-gateway -n ai-gateway
```

Scale the Gateway:

```powershell
kubectl scale deployment ai-gateway -n ai-gateway --replicas=2
```

## 16. Documentation

Additional project documentation is available in the `docs/` directory.

| Document | Description |
|---|---|
| [Architecture](docs/architecture.md) | Detailed application architecture, request flow, reliability and monitoring |
| [Incident Report](docs/incident-report.md) | Incident simulation, investigation, root cause and resolution |
| [AI Usage](docs/ai-usage.md) | Disclosure of AI assistance during project development |

## 17. Project Outcome

This project demonstrates how an intermediary AI Gateway can improve the reliability and observability of applications that depend on an upstream LLM provider.

It brings together application development, failure simulation, automated testing, Kubernetes deployment, Helm management, and Prometheus/Grafana monitoring in a locally running environment.