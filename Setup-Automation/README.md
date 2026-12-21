

# Setup and Cleanup Automation

This folder contains scripts to deploy and completely clean up the AI Gateway SRE assessment environment on a local machine.

## Files

| File | Description |
|---|---|
| `setup.sh` | Installs prerequisites and deploys the environment on Ubuntu/Linux. |
| `setup.ps1` | Deploys the environment on Windows PowerShell. |
| `cleanup.sh` | Removes the Kubernetes environment on Ubuntu/Linux. |
| `cleanup.ps1` | Removes the Kubernetes environment on Windows PowerShell. |

## Prerequisites

- Docker / Docker Desktop
- Git
- Internet connectivity

The setup scripts check for and install the required Kubernetes tools where applicable.

## Running on Ubuntu/Linux

Clone the repository and navigate to its root directory.

**Setup:**

```bash
chmod +x Setup-Automation/setup.sh
./Setup-Automation/setup.sh
```

**Cleanup:**

```bash
chmod +x Setup-Automation/cleanup.sh
./Setup-Automation/cleanup.sh
```

## Running on Windows PowerShell

Clone the repository and navigate to its root directory.

**Setup:**

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Setup-Automation\setup.ps1
```

**Cleanup:**

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Setup-Automation\cleanup.ps1
```

## Accessing Services

After successful setup, open separate terminals and run the following port-forward commands.

**AI Gateway:**

```bash
kubectl --context kind-ai-gateway-cluster port-forward -n ai-gateway svc/ai-gateway 8000:8000
```

**Grafana:**

```bash
kubectl --context kind-ai-gateway-cluster port-forward -n default svc/grafana 3000:80
```

Access the services:

- AI Gateway health: http://localhost:8000/health/ready
- Grafana: http://localhost:3000

Grafana credentials are saved in `Setup-Automation/grafana-credentials.txt`.

## Cleanup Behaviour

The cleanup scripts:

- Delete the `ai-gateway-cluster` kind cluster.
- Remove the AI Gateway and Mock LLM deployments.
- Remove Prometheus and Grafana.
- Remove Kubernetes namespaces, Helm releases, and cluster resources.
- Delete the generated Grafana credentials file, if present.

**Note:** Cleanup does not uninstall Docker, kubectl, kind, or Helm, and does not delete locally stored Docker images or project files.

The cleanup script asks for confirmation before deleting the cluster.

