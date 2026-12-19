
# cleanup-monitoring.ps1
# Removes Prometheus and Grafana installed through Helm.
# Does not remove the AI Gateway or mock LLM.

$ErrorActionPreference = "Stop"

Write-Host "`n=== Monitoring Cleanup ===" -ForegroundColor Cyan

if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
    throw "Helm is not installed or is not available in PATH."
}

if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
    throw "kubectl is not installed or is not available in PATH."
}

kubectl cluster-info
if ($LASTEXITCODE -ne 0) {
    throw "Cannot connect to Kubernetes cluster."
}

Write-Host "`nThe following Helm releases will be removed:" -ForegroundColor Yellow
helm list -n default

$confirmation = Read-Host "`nType YES to uninstall Prometheus and Grafana"

if ($confirmation -cne "YES") {
    Write-Host "Cleanup cancelled." -ForegroundColor Yellow
    exit 0
}

# Uninstall Prometheus
Write-Host "`nRemoving Prometheus..." -ForegroundColor Yellow

helm uninstall prometheus -n default --ignore-not-found
if ($LASTEXITCODE -ne 0) {
    throw "Failed to uninstall Prometheus."
}

# Uninstall Grafana
Write-Host "`nRemoving Grafana..." -ForegroundColor Yellow

helm uninstall grafana -n default --ignore-not-found
if ($LASTEXITCODE -ne 0) {
    throw "Failed to uninstall Grafana."
}

# Remove generated monitoring configuration
$configDir = Join-Path $PSScriptRoot "config"

if (Test-Path $configDir) {
    Remove-Item -Path $configDir -Recurse -Force
    Write-Host "Removed generated monitoring configuration."
}

# Verify cleanup
Write-Host "`n=== Remaining Helm Releases ===" -ForegroundColor Cyan
helm list -n default

Write-Host "`n=== Remaining Monitoring Pods ===" -ForegroundColor Cyan
kubectl get pods -n default

Write-Host "`nMonitoring cleanup completed!" -ForegroundColor Green
Write-Host "AI Gateway and mock LLM resources were not intentionally modified."
