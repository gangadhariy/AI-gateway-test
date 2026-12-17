# AI Gateway Helm charts

This folder contains two independent Helm charts:

- `ai-gateway`: gateway Deployment, ClusterIP Service, HTTP health probes, resource requests/limits, security contexts, and optional CPU HPA.
- `mock-llm`: mock provider Deployment, ClusterIP Service, TCP probes, resource requests/limits, security contexts, and optional CPU HPA (disabled by default).

## Validate

```bash
helm lint ai-gateway
helm lint mock-llm
helm template ai-gateway ai-gateway
helm template mock-llm mock-llm
```

## Image requirements

The Kubernetes nodes must be able to pull `ai-gateway:v1` and `mock-llm:v1`.
For a local kind cluster, load the images into the cluster before installation.

## Install

Install the provider first:

```bash
helm upgrade --install mock-llm ./mock-llm
helm upgrade --install ai-gateway ./ai-gateway
```

The gateway uses `http://mock-llm:9000` to reach the provider through Kubernetes DNS.

## Important

- The gateway HPA is enabled by default and requires Metrics Server.
- The mock provider chart sets `runAsNonRoot: true`. Verify that the provider image actually runs as a non-root user before deploying; otherwise set an appropriate image user or adjust the pod security context.
- These charts do not create an Ingress, Prometheus, Grafana, Secrets, or RBAC resources.
- Graceful termination also depends on the applications handling SIGTERM correctly.
