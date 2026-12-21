# AI Gateway environment cleanup for Windows PowerShell.
# Run this script from the cloned repository root:
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\Setup-Automation\cleanup.ps1

$ErrorActionPreference = "Stop"

$ScriptDir = $PSScriptRoot
$ClusterName = "ai-gateway-cluster"
$Context = "kind-$ClusterName"
$CredentialsFile = Join-Path $ScriptDir "grafana-credentials.txt"

function Step {
    param([string]$Message)
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}

function Stop-Cleanup {
    param([string]$Message)
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Test-Command {
    param([string]$Command)
    return [bool](Get-Command $Command -ErrorAction SilentlyContinue)
}

Step "Checking cleanup prerequisites"

if (-not (Test-Command "kind")) {
    Stop-Cleanup "kind is not installed or is not available in PATH."
}

if (-not (Test-Command "kubectl")) {
    Write-Host "kubectl is not installed. The kind cluster can still be deleted." -ForegroundColor Yellow
}

Step "Checking kind cluster"

$Clusters = kind get clusters
if ($LASTEXITCODE -ne 0) {
    Stop-Cleanup "Unable to retrieve kind clusters."
}

if ($Clusters -notcontains $ClusterName) {
    Write-Host "kind cluster '$ClusterName' does not exist." -ForegroundColor Yellow
}
else {
    Write-Host "The following environment will be deleted:" -ForegroundColor Yellow
    Write-Host "  Cluster:       $ClusterName"
    Write-Host "  Context:       $Context"
    Write-Host "  Namespaces and all resources inside the cluster"
    Write-Host "  Helm releases, deployments, services, secrets, and monitoring resources"
    Write-Host ""
    Write-Host "This operation cannot be undone." -ForegroundColor Red

    $Confirmation = Read-Host "Type '$ClusterName' to confirm complete cleanup"

    if ($Confirmation -cne $ClusterName) {
        Write-Host "Confirmation did not match. Cleanup cancelled." -ForegroundColor Yellow
        exit 0
    }

    Step "Deleting kind cluster"

    kind delete cluster --name $ClusterName

    if ($LASTEXITCODE -ne 0) {
        Stop-Cleanup "Failed to delete kind cluster '$ClusterName'."
    }

    Write-Host "kind cluster '$ClusterName' deleted successfully." -ForegroundColor Green
}

Step "Removing Grafana credentials file"

if (Test-Path $CredentialsFile) {
    Remove-Item -Path $CredentialsFile -Force
    Write-Host "Removed: $CredentialsFile" -ForegroundColor Green
}
else {
    Write-Host "Grafana credentials file does not exist. Nothing to remove."
}

Step "Cleanup complete"

Write-Host @"

================ CLEANUP SUMMARY ================

The AI Gateway Kubernetes environment has been removed.

Removed:
  - kind cluster: $ClusterName
  - AI Gateway and Mock LLM Kubernetes resources
  - Prometheus and Grafana Kubernetes resources
  - Kubernetes namespaces and Helm releases in this cluster
  - Grafana credentials file, if it existed

Not removed:
  - Docker Desktop
  - Docker images stored locally
  - kubectl, kind, and Helm executables
  - Project source files and documentation

Any port-forward sessions connected to the deleted cluster will stop working.

=================================================

"@ -ForegroundColor Cyan
