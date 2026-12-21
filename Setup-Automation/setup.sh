

```powershell
# AI Gateway setup for Windows PowerShell.
# Run this script from the cloned repository root:
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\Setup-Automation\setup.ps1

$ErrorActionPreference = "Stop"

$ScriptDir = $PSScriptRoot
$ProjectRoot = Split-Path -Parent $ScriptDir

$ClusterName = "ai-gateway-cluster"
$Context = "kind-$ClusterName"

$GatewayImage = "gangadhariy/ai-gateway"
$GatewayTag = "v1.1.1"

$MockImage = "gangadhariy/mock-llm"
$MockTag = "v3"

$CredentialsFile = Join-Path $ScriptDir "grafana-credentials.txt"

function Step {
    param([string]$Message)
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}

function Stop-Setup {
    param([string]$Message)
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Ensure-Namespace {
    param([string]$Namespace)

    Write-Host "Checking Kubernetes namespace: $Namespace"

    kubectl --context $Context get namespace $Namespace *> $null

    if ($LASTEXITCODE -eq 0) {
        Write-Host "Namespace '$Namespace' already exists. Reusing it." -ForegroundColor Yellow
    }
    else {
        Write-Host "Namespace '$Namespace' does not exist. Creating it..."

        kubectl --context $Context create namespace $Namespace

        if ($LASTEXITCODE -ne 0) {
            Stop-Setup "Failed to create namespace '$Namespace'."
        }

        Write-Host "Namespace '$Namespace' created successfully." -ForegroundColor Green
    }
}

function Test-Command {
    param([string]$Command)

    if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) {
        return $false
    }

    return $true
}

# Validate project files
if (-not (Test-Path "$ProjectRoot\helm\ai-gateway\Chart.yaml")) {
    Stop-Setup "Gateway Helm chart not found."
}

if (-not (Test-Path "$ProjectRoot\helm\mock-llm\Chart.yaml")) {
    Stop-Setup "Mock LLM Helm chart not found."
}

if (-not (Test-Path "$ProjectRoot\Monitoring\install-monitoring.ps1")) {
    Stop-Setup "Monitoring installer not found."
}

Step "Checking prerequisites"

$RequiredTools = @("docker", "kubectl", "kind", "helm")

foreach ($Tool in $RequiredTools) {
    if (-not (Test-Command $Tool)) {
        Stop-Setup "$Tool is not installed or not available in PATH."
    }

    Write-Host "$Tool is available." -ForegroundColor Green
}

# Verify Docker access
docker info *> $null

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Docker is not accessible. Start Docker Desktop and try again."
}

Write-Host "Docker access successfully verified." -ForegroundColor Green

# Verify curl
if (-not (Test-Command "curl.exe")) {
    Stop-Setup "curl.exe is not available."
}

Step "Creating or reusing kind cluster"

$Clusters = kind get clusters

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Unable to retrieve kind clusters."
}

if ($Clusters -contains $ClusterName) {
    Write-Host "kind cluster '$ClusterName' already exists. Reusing it." -ForegroundColor Yellow
}
else {
    kind create cluster --name $ClusterName --wait 180s

    if ($LASTEXITCODE -ne 0) {
        Stop-Setup "Failed to create kind cluster."
    }
}

kubectl --context $Context cluster-info

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Unable to connect to Kubernetes cluster."
}

Step "Deploying Mock LLM Provider"

Ensure-Namespace "llm-ns"

helm upgrade --install mock-llm "$ProjectRoot\helm\mock-llm" `
    --kube-context $Context `
    --namespace llm-ns `
    --set "image.repository=$MockImage" `
    --set "image.tag=$MockTag" `
    --wait `
    --timeout 5m

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Mock LLM Helm deployment failed."
}

Step "Deploying AI Gateway"

Ensure-Namespace "ai-gateway"

$ProviderUrl = "http://mock-llm.llm-ns.svc.cluster.local:9000"

helm upgrade --install ai-gateway "$ProjectRoot\helm\ai-gateway" `
    --kube-context $Context `
    --namespace ai-gateway `
    --set "image.repository=$GatewayImage" `
    --set "image.tag=$GatewayTag" `
    --set "provider.url=$ProviderUrl" `
    --set-string "config.AIGW_LLM_PROVIDER_URL=$ProviderUrl" `
    --wait `
    --timeout 5m

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "AI Gateway Helm deployment failed."
}

Step "Verifying application deployments"

kubectl --context $Context rollout status deployment/mock-llm -n llm-ns --timeout=180s

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Mock LLM deployment rollout failed."
}

kubectl --context $Context rollout status deployment/ai-gateway -n ai-gateway --timeout=180s

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "AI Gateway deployment rollout failed."
}

kubectl --context $Context get pods -n llm-ns
kubectl --context $Context get pods -n ai-gateway

Step "Installing Prometheus and Grafana"

& "$ProjectRoot\Monitoring\install-monitoring.ps1" -Context $Context

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Monitoring installation failed."
}

Step "Saving Grafana credentials to a separate text file"

$PasswordBase64 = kubectl --context $Context get secret grafana -n default `
    -o "jsonpath={.data.admin-password}"

if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($PasswordBase64)) {
    Stop-Setup "Could not retrieve the Grafana admin password."
}

$GrafanaPassword = [System.Text.Encoding]::UTF8.GetString(
    [System.Convert]::FromBase64String($PasswordBase64)
)

if ([string]::IsNullOrWhiteSpace($GrafanaPassword)) {
    Stop-Setup "Grafana password is empty."
}

$CredentialContent = @"
Grafana username: admin
Grafana password: $GrafanaPassword
"@

Set-Content -Path $CredentialsFile -Value $CredentialContent -Encoding UTF8

Write-Host "Grafana credentials saved to: $CredentialsFile" -ForegroundColor Green
Write-Host "Keep this file private. It contains the Grafana admin password." -ForegroundColor Yellow

Step "Setup complete"

Write-Host @"

================ ACCESS INSTRUCTIONS ================

No port-forwarding process has been started or left running by this script.
The setup script does not create background port-forward processes.

1. Grafana credentials:
   Get-Content "$CredentialsFile"

2. On an AWS EC2 VM, open a NEW SSH terminal and run these commands
   in the foreground (keep each terminal open):

   AI Gateway:
   kubectl --context $Context port-forward -n ai-gateway svc/ai-gateway 8000:8000

   Grafana:
   kubectl --context $Context port-forward -n default svc/grafana 3000:80

3. Open these URLs from your computer:

   AI Gateway health: http://localhost:8000/health/ready
   Grafana:           http://localhost:3000

5. Port-forwarding is foreground, not background:

   Keep the SSH terminals open.
   Press Ctrl+C to stop each port-forward.
   Closing the SSH session also stops the port-forward.

For a local Windows machine, use the same commands without --address 0.0.0.0
and browse to:

   http://localhost:8000
   http://localhost:3000

=====================================================

"@ -ForegroundColor Cyan
```

