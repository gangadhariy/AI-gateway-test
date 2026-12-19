
# install-monitoring.ps1
# Installs Prometheus and Grafana using Helm.
# Configures Prometheus to scrape AI Gateway metrics.
# Configures Prometheus as Grafana's default data source.

$ErrorActionPreference = "Stop"

Write-Host "`n=== AI Gateway Monitoring Installation ===" -ForegroundColor Cyan

# Check required tools
foreach ($tool in @("helm", "kubectl")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not installed or is not available in PATH."
    }
}

# Verify Kubernetes connection
kubectl cluster-info
if ($LASTEXITCODE -ne 0) {
    throw "Cannot connect to Kubernetes cluster."
}

# Verify AI Gateway service
kubectl get service ai-gateway -n ai-gateway
if ($LASTEXITCODE -ne 0) {
    throw "AI Gateway service was not found in namespace ai-gateway."
}

# Create configuration directory
$configDir = Join-Path $PSScriptRoot "config"
New-Item -ItemType Directory -Force -Path $configDir | Out-Null

# Prometheus scrape configuration
$prometheusValues = @'
extraScrapeConfigs: |
  - job_name: "ai-gateway"
    scrape_interval: 15s
    metrics_path: /metrics
    static_configs:
      - targets:
          - "ai-gateway.ai-gateway.svc.cluster.local:8000"
'@

$prometheusFile = Join-Path $configDir "prometheus-scrape.yaml"
Set-Content -Path $prometheusFile -Value $prometheusValues -Encoding UTF8

# Grafana data source configuration
$grafanaValues = @'
datasources:
  datasources.yaml:
    apiVersion: 1
    datasources:
      - name: Prometheus
        type: prometheus
        access: proxy
        url: http://prometheus-server.default.svc.cluster.local
        isDefault: true
'@

$grafanaFile = Join-Path $configDir "grafana-datasource.yaml"
Set-Content -Path $grafanaFile -Value $grafanaValues -Encoding UTF8

# Add Helm repositories
Write-Host "`nAdding Helm repositories..." -ForegroundColor Yellow

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
if ($LASTEXITCODE -ne 0) { throw "Failed to add Prometheus repository." }

helm repo add grafana https://grafana.github.io/helm-charts --force-update
if ($LASTEXITCODE -ne 0) { throw "Failed to add Grafana repository." }

helm repo update
if ($LASTEXITCODE -ne 0) { throw "Helm repository update failed." }

# Install or upgrade Prometheus
Write-Host "`nInstalling Prometheus..." -ForegroundColor Yellow

helm upgrade --install prometheus prometheus-community/prometheus `
    --namespace default `
    --create-namespace `
    --values $prometheusFile `
    --wait `
    --timeout 5m

if ($LASTEXITCODE -ne 0) { throw "Prometheus installation failed." }

# Install or upgrade Grafana
Write-Host "`nInstalling Grafana..." -ForegroundColor Yellow

helm upgrade --install grafana grafana/grafana `
    --namespace default `
    --values $grafanaFile `
    --wait `
    --timeout 5m

if ($LASTEXITCODE -ne 0) { throw "Grafana installation failed." }

# Display installation status
Write-Host "`n=== Monitoring Pods ===" -ForegroundColor Cyan
kubectl get pods -n default

Write-Host "`n=== Monitoring Services ===" -ForegroundColor Cyan
kubectl get services -n default

Write-Host "`n=== Helm Releases ===" -ForegroundColor Cyan
helm list -n default

# Retrieve Grafana admin password
Write-Host "`n=== Grafana Credentials ===" -ForegroundColor Cyan

$secret = kubectl get secret grafana -n default -o jsonpath='{.data.admin-password}'
if ($LASTEXITCODE -ne 0 -or -not $secret) {
    throw "Could not retrieve Grafana admin password."
}

$password = [System.Text.Encoding]::UTF8.GetString(
    [Convert]::FromBase64String($secret)
)

Write-Host "Username: admin"
Write-Host "Password: $password" -ForegroundColor Green

Write-Host "`n=== Access Instructions ===" -ForegroundColor Cyan

Write-Host "Prometheus: http://localhost:9090"
Write-Host "Grafana:    http://localhost:3000"

Write-Host "`nRun these commands in separate terminals:" -ForegroundColor Yellow
Write-Host "kubectl port-forward -n default service/prometheus-server 9090:80"
Write-Host "kubectl port-forward -n default service/grafana 3000:80"

Write-Host "`nInstallation and configuration completed!" -ForegroundColor Green
