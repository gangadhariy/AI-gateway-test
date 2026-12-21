AI Gateway – SRE Assessment Project

1. Project Overview

This project implements a self-hosted AI Gateway and Mock LLM Provider deployed on a local Kubernetes "kind" cluster.

The AI Gateway acts as an intermediary between client applications and an upstream LLM provider. It manages request forwarding, retries, timeouts, circuit breaking, concurrency limits, and application metrics.

The Mock LLM Provider simulates an external AI service and supports configurable scenarios such as rate limiting, server errors, high latency, timeouts, and provider unavailability.

The project demonstrates reliability engineering, containerization, Kubernetes orchestration, Helm deployments, automated testing, and observability.

2. Architecture

                   Client / Postman
                         |
                         v
                  +--------------+
                  |  AI Gateway  |
                  |  Kubernetes  |
                  |  ai-gateway  |
                  +--------------+
                         |
              Retry / Timeout /
              Circuit Breaker /
              Concurrency Control
                         |
                         v
                  +--------------+
                  |  Mock LLM    |
                  |  Provider    |
                  |  llm-ns      |
                  +--------------+

       Monitoring                  Autoscaling
           |                            |
           v                            v
      Prometheus                    Metrics Server
           |                            |
           v                            v
        Grafana                       HPA

The environment runs locally using Docker Desktop and kind. Prometheus and Grafana provide application monitoring, while Kubernetes HPA manages Gateway replica scaling based on CPU utilization.

For detailed architecture, request flow, design decisions, and trade-offs, see "Architecture Documentation" (docs/architecture.md).

3. Technology Stack

Category| Technologies
Application| Python, FastAPI, HTTPX
Containerization| Docker
Orchestration| Kubernetes, kind
Deployment| Helm
Monitoring| Prometheus, Grafana
Autoscaling| Kubernetes HPA, Metrics Server
Automation| PowerShell, Bash
API Testing| Postman
Load Testing| k6

4. Project Structure

gateway-folder/
│
├── gateway/
│   ├── app/
│   ├── Dockerfile
│   └── requirements.txt
│
├── mock-provider/
│   ├── app/
│   ├── Dockerfile
│   └── requirements.txt
│
├── helm/
│   ├── ai-gateway/
│   └── mock-llm/
│
├── scripts/
│   ├── Testing-Bash/
│   ├── Testing-Powershell/
│   ├── Load-Testing/
│   └── Monitoring/
│
├── reports/
├── images/
│
├── docs/
│   ├── architecture.md
│   ├── incident-report.md
│   └── ai-usage.md
│
└── README.md

5. Prerequisites

Install the following tools:

- Docker Desktop
- kubectl
- kind
- Helm
- Git
- Python
- Postman

For load testing, install k6 separately.

Verify the installations:

docker --version
kubectl version --client
kind version
helm version
git --version
python --version
k6 version

Ensure Docker Desktop is running before creating the Kubernetes cluster.

6. Build and Prepare Docker Images

Build the Gateway and Mock LLM images from their respective directories.

docker build -t gangadhariy/ai-gateway:v1.1.1 .\gateway

docker build -t gangadhariy/mock-llm:v1.1.0 .\mock-provider

Push the images to your container registry:

docker login

docker push gangadhariy/ai-gateway:v1.1.1
docker push gangadhariy/mock-llm:v1.1.0

Ensure the image repositories and tags in the Helm "values.yaml" files match the images being deployed.

For local kind deployments, images can alternatively be loaded directly into the cluster:

kind load docker-image gangadhariy/ai-gateway:v1.1.1 --name ai-gateway-cluster

kind load docker-image gangadhariy/mock-llm:v1.1.0 --name ai-gateway-cluster

Use the image pull policy and image tags configured in your Helm charts.

7. Deploy the Environment

Step 1: Create the kind cluster

kind create cluster --name ai-gateway-cluster

Verify:

kubectl get nodes

Step 2: Deploy Mock LLM Provider

helm upgrade --install mock-llm .\helm\mock-llm -n llm-ns --create-namespace

Step 3: Deploy AI Gateway

helm upgrade --install ai-gateway .\helm\ai-gateway -n ai-gateway --create-namespace

Step 4: Verify deployments

kubectl get pods -n ai-gateway
kubectl get services -n ai-gateway

kubectl get pods -n llm-ns
kubectl get services -n llm-ns

Wait until the application Pods are ready before proceeding.

8. Access the AI Gateway

Use port forwarding to access the Kubernetes services locally.

Open separate PowerShell terminals.

AI Gateway:

kubectl port-forward svc/ai-gateway 8000:8000 -n ai-gateway

Mock LLM Provider:

kubectl port-forward svc/mock-llm 9000:9000 -n llm-ns

Gateway endpoints

Endpoint| Purpose
"GET /health/live"| Liveness check
"GET /health/ready"| Readiness check
"POST /v1/chat/completions"| Chat completion API
"GET /metrics"| Prometheus metrics

Base URL:

http://localhost:8000

Test a chat completion

Postman request:

Method: POST

http://localhost:8000/v1/chat/completions

Header:

Content-Type: application/json

Body:

{
  "model": "mock-model",
  "messages": [
    {
      "role": "user",
      "content": "Explain Kubernetes"
    }
  ]
}

A healthy request should return HTTP 200.

9. Generate Traffic and Simulate Provider Failures

The project includes PowerShell and Bash scripts for automated testing.

PowerShell testing

Run commands from the project root.

Healthy requests:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario healthy -Requests 10 -Concurrency 2

Rate limiting:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario rate-limit -Requests 5 -Concurrency 1

Server errors:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario server-error -Requests 5 -Concurrency 1

Slow provider:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario slow -Requests 5 -Concurrency 1

Timeout:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario timeout -Requests 5 -Concurrency 1

Provider outage:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario outage -Requests 5 -Concurrency 1

Circuit breaker:

.\scripts\Testing-Powershell\exercise-gateway.ps1 -Scenario down -Requests 7 -Concurrency 1

The testing script configures the Mock LLM scenario, sends requests through the Gateway, and records HTTP responses and request latency.

Generated reports are stored in the "reports/" directory.

For continuous request monitoring during deployment incidents, use:

.\Scripts\continuous-gateway-monitor.ps1

Load testing with k6

The project also includes a k6 script for generating sustained traffic and observing Gateway performance and Kubernetes autoscaling.

Run:

k6 run .\scripts\Load-Testing\loadtesting.js

The load test helps evaluate:

- Request throughput
- Response latency
- HTTP failures
- Gateway performance under increasing traffic
- HPA scaling behaviour

10. Monitoring with Prometheus and Grafana

The Gateway exposes application metrics at:

http://localhost:8000/metrics

Prometheus collects these metrics, and Grafana visualizes them.

Access Prometheus

kubectl port-forward svc/prometheus-server 9090:80 -n default

Open:

http://localhost:9090

Access Grafana

kubectl port-forward svc/grafana 3000:80 -n default

Open:

http://localhost:3000

The Grafana dashboard provides visibility into:

- Request rate and HTTP response codes
- Chat completion latency
- Provider failures and retries
- Circuit breaker state
- In-flight requests
- Gateway CPU and memory utilization

Verify Prometheus scraping:

up{job="ai-gateway"}

A value of "1" indicates a successful scrape.

11. Validate Kubernetes Autoscaling

The Gateway uses Kubernetes Horizontal Pod Autoscaler (HPA) to scale replicas based on CPU utilization.

The configured policy uses:

- Minimum replicas: 2
- Maximum replicas: 5
- CPU utilization target: 70%

Install Metrics Server

If Metrics Server is not already installed:

kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

For the local kind environment, additional kubelet TLS configuration may be required.

Verify resource metrics

kubectl top nodes
kubectl top pods -n ai-gateway

Check HPA

kubectl get hpa -n ai-gateway

Generate load

k6 run .\scripts\Load-Testing\loadtesting.js

Observe Gateway replica changes:

kubectl get hpa -n ai-gateway -w

In another terminal:

kubectl get pods -n ai-gateway -w

Under sufficient CPU load, HPA should increase the Gateway replica count, up to the configured maximum.

After traffic decreases, HPA can scale the deployment back down according to its stabilization and scaling policies.

12. Cleanup

Remove monitoring components

Use the monitoring cleanup script:

.\scripts\Monitoring\cleanup-monitoring.ps1

Use the Bash equivalent on Linux:

./scripts/Monitoring/cleanup-monitoring.sh

Uninstall application Helm releases

helm uninstall ai-gateway -n ai-gateway
helm uninstall mock-llm -n llm-ns

Delete application namespaces

kubectl delete namespace ai-gateway
kubectl delete namespace llm-ns

Delete the kind cluster

kind delete cluster --name ai-gateway-cluster

This removes the local Kubernetes cluster and its workloads.

13. Documentation

Additional documentation:

Document| Description
"Architecture" (docs/architecture.md)| Architecture, request lifecycle, design decisions and trade-offs
"Incident Report" (docs/incident-report.md)| Failure investigation, rollback, remediation and recovery
"AI Usage" (docs/ai-usage.md)| AI assistance used during development and validation

14. Project Outcomes

This project demonstrates an end-to-end SRE workflow for an AI Gateway, including:

- Building and containerizing an AI Gateway and Mock LLM Provider.
- Implementing retries, timeouts, circuit breaking and concurrency control.
- Deploying applications using Kubernetes and Helm.
- Simulating upstream failures and testing application resilience.
- Collecting and visualizing application metrics.
- Generating traffic and validating Kubernetes autoscaling.
- Investigating deployment incidents and performing rollback and recovery.

The environment provides a practical foundation for understanding how reliability, observability, failure handling, and automation can be applied to AI-backed services.It brings together application development, failure simulation, automated testing, Kubernetes deployment, Helm management, and Prometheus/Grafana monitoring in a locally running environment.
