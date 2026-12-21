# Complete AI Gateway environment setup for Windows PowerShell.
# Run this script from the already-cloned repository root:
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\Setup-Automation\setup.ps1

$ErrorActionPreference = "Stop"
$ScriptDir = $PSScriptRoot
$ProjectRoot = (Resolve-Path (Join-Path $ScriptDir "..")).Path
$ClusterName = "ai-gateway-cluster"
$GatewayImage = "gangadhariy/ai-gateway"
$GatewayTag = "v1.1.1"
$MockImage = "gangadhariy/mock-llm"
$MockTag = "v1.1.0"
$Context = "kind-$ClusterName"

function Write-Step([string]$Message) {
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}
function Require-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "$Name is not available in PATH. Install it and rerun setup."
    }
}
function Invoke-Checked([string]$File, [string[]]$Arguments, [string]$FailureMessage) {
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) { throw $FailureMessage }
}
function Ensure-WingetPackage([string]$Id, [string]$CommandName) {
    if (Get-Command $CommandName -ErrorAction SilentlyContinue) { return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "$CommandName is missing and winget is unavailable. Install $CommandName, then rerun."
    }
    Write-Host "Installing $Id with winget..." -ForegroundColor Yellow
    winget install --id $Id --exact --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { throw "winget could not install $Id. Install it manually and rerun." }
}

$CredentialsFile = Join-Path $ScriptDir "grafana-credentials.txt"
$MockChart = Join-Path $ProjectRoot "helm\mock-llm"
$GatewayChart = Join-Path $ProjectRoot "helm\ai-gateway"
$MonitoringInstaller = Join-Path $ProjectRoot "Monitoring\install-monitoring.ps1"

if (-not (Test-Path (Join-Path $MockChart "Chart.yaml"))) { throw "Mock LLM Helm chart not found: $MockChart" }
if (-not (Test-Path (Join-Path $GatewayChart "Chart.yaml"))) { throw "Gateway Helm chart not found: $GatewayChart" }
if (-not (Test-Path $MonitoringInstaller)) { throw "Monitoring installer not found: $MonitoringInstaller" }

Write-Step "Checking and installing prerequisites"
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Ensure-WingetPackage "Docker.DockerDesktop" "docker" }
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { Ensure-WingetPackage "Kubernetes.kubectl" "kubectl" }
if (-not (Get-Command kind -ErrorAction SilentlyContinue)) { Ensure-WingetPackage "Kubernetes.kind" "kind" }
if (-not (Get-Command helm -ErrorAction SilentlyContinue)) { Ensure-WingetPackage "Helm.Helm" "helm" }

$env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" +
            [Environment]::GetEnvironmentVariable("Path", "User") + ";" + $env:Path
foreach ($tool in @("docker", "kubectl", "kind", "helm")) { Require-Command $tool }

try { docker info *> $null } catch {}
if ($LASTEXITCODE -ne 0) {
    $dockerDesktop = Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
    if (Test-Path $dockerDesktop) {
        Write-Host "Starting Docker Desktop..." -ForegroundColor Yellow
        Start-Process -FilePath $dockerDesktop
    }
    $dockerReady = $false
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 5
        docker info *> $null
        if ($LASTEXITCODE -eq 0) { $dockerReady = $true; break }
    }
    if (-not $dockerReady) {
        throw "Docker Engine is not ready. Start Docker Desktop, wait until it says Engine running, then rerun."
    }
}
Write-Host "Docker Engine is ready." -ForegroundColor Green

Write-Step "Creating or reusing kind cluster"
$clusterList = kind get clusters
if ($LASTEXITCODE -ne 0) { throw "Unable to query kind clusters." }
if ($clusterList -notcontains $ClusterName) {
    Invoke-Checked "kind" @("create", "cluster", "--name", $ClusterName, "--wait", "180s") "kind cluster creation failed."
} else {
    Write-Host "kind cluster '$ClusterName' already exists; reusing it." -ForegroundColor Yellow
}
Invoke-Checked "kubectl" @("--context", $Context, "cluster-info") "Cannot connect to the kind cluster."

Write-Step "Deploying Mock LLM Provider"
Invoke-Checked "helm" @("upgrade", "--install", "mock-llm", $MockChart, "--kube-context", $Context, "--namespace", "llm-ns", "--create-namespace", "--set", "image.repository=$MockImage", "--set", "image.tag=$MockTag", "--wait", "--timeout", "5m") "Mock LLM deployment failed."

Write-Step "Deploying AI Gateway"
$ProviderUrl = "http://mock-llm.llm-ns.svc.cluster.local:9000"
Invoke-Checked "helm" @("upgrade", "--install", "ai-gateway", $GatewayChart, "--kube-context", $Context, "--namespace", "ai-gateway", "--create-namespace", "--set", "image.repository=$GatewayImage", "--set", "image.tag=$GatewayTag", "--set", "provider.url=$ProviderUrl", "--set-string", "config.AIGW_LLM_PROVIDER_URL=$ProviderUrl", "--wait", "--timeout", "5m") "AI Gateway deployment failed."

Write-Step "Verifying application deployments"
Invoke-Checked "kubectl" @("--context", $Context, "rollout", "status", "deployment/mock-llm", "-n", "llm-ns", "--timeout=180s") "Mock LLM rollout did not complete."
Invoke-Checked "kubectl" @("--context", $Context, "rollout", "status", "deployment/ai-gateway", "-n", "ai-gateway", "--timeout=180s") "AI Gateway rollout did not complete."
kubectl --context $Context get pods -n llm-ns
kubectl --context $Context get pods -n ai-gateway

Write-Step "Installing Prometheus and Grafana"
& $MonitoringInstaller -KubeContext $Context
if ($LASTEXITCODE -ne 0) { throw "Monitoring installation failed." }

Write-Step "Saving Grafana credentials to a separate text file"
$secret = kubectl --context $Context get secret grafana -n default -o jsonpath='{.data.admin-password}'
if ($LASTEXITCODE -ne 0 -or -not $secret) { throw "Could not retrieve Grafana admin password from Kubernetes Secret." }
$password = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($secret -join "")))
if ([string]::IsNullOrWhiteSpace($password)) { throw "Grafana password is empty." }
New-Item -ItemType Directory -Force -Path $ScriptDir | Out-Null
@(
    "Grafana username: admin"
    "Grafana password: $password"
) | Set-Content -Path $CredentialsFile -Encoding UTF8
Write-Host "Grafana credentials saved to: $CredentialsFile" -ForegroundColor Green

Write-Step "Setup complete"
Write-Host @"

================ ACCESS INSTRUCTIONS ================

No port-forwarding process has been started or left running by this script.

1. Grafana credentials:
   Get-Content "$CredentialsFile"

2. Start port-forwarding manually in separate PowerShell terminals.
   Keep each terminal open.

   AI Gateway:
   kubectl --context $Context port-forward --address 0.0.0.0 -n ai-gateway svc/ai-gateway 8000:8000

   Grafana:
   kubectl --context $Context port-forward --address 0.0.0.0 -n default svc/grafana 3000:80

3. For an AWS EC2 VM, open:
   AI Gateway health: http://EC2_PUBLIC_IP:8000/health/ready
   Grafana:           http://EC2_PUBLIC_IP:3000

4. AWS Security Group inbound rules:
   TCP 22   - your public IP/32
   TCP 8000 - your public IP/32
   TCP 3000 - your public IP/32
   Do not expose Prometheus port 9090 publicly.

5. Port-forwarding runs in the foreground, not the background.
   Keep the terminal open. Press Ctrl+C to stop it.
   Closing the terminal/SSH session also stops the port-forward.

For a local Windows machine, use the same commands without --address 0.0.0.0
and browse to http://localhost:8000 and http://localhost:3000.
=====================================================

"@ -ForegroundColor Yellow
