
# ============================================================
# AI Gateway SRE Assessment - Windows Setup Automation
#
# Automatically installs:
#   - Docker Desktop
#   - kubectl
#   - kind
#   - Helm
#
# Deploys:
#   - Mock LLM Provider
#   - AI Gateway
#   - Prometheus
#   - Grafana
#
# Run from repository root:
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\Setup-Automation\setup.ps1
# ============================================================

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

# ------------------------------------------------------------
# Helper functions
# ------------------------------------------------------------

function Step {
    param([string]$Message)
    Write-Host "`n==================================================" -ForegroundColor DarkCyan
    Write-Host " $Message" -ForegroundColor Cyan
    Write-Host "==================================================" -ForegroundColor DarkCyan
}

function Stop-Setup {
    param([string]$Message)

    Write-Host "`nERROR: $Message" -ForegroundColor Red
    exit 1
}

function Test-Command {
    param([string]$Command)

    return [bool](Get-Command $Command -ErrorAction SilentlyContinue)
}

function Refresh-Path {
    $MachinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")

    $env:Path = "$MachinePath;$UserPath"

    # Common Docker Desktop executable location
    $DockerBin = "C:\Program Files\Docker\Docker\resources\bin"

    if ((Test-Path $DockerBin) -and ($env:Path -notlike "*$DockerBin*")) {
        $env:Path += ";$DockerBin"
    }

    # Common WinGet links location
    $WinGetLinks = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links"

    if ((Test-Path $WinGetLinks) -and ($env:Path -notlike "*$WinGetLinks*")) {
        $env:Path += ";$WinGetLinks"
    }
}

function Install-WinGetPackage {
    param(
        [string]$Name,
        [string]$PackageId,
        [string]$Command
    )

    if (Test-Command $Command) {
        Write-Host "$Name is already installed." -ForegroundColor Green
        return
    }

    Write-Host "`nInstalling $Name..." -ForegroundColor Yellow

    winget install --id $PackageId -e `
        --accept-package-agreements `
        --accept-source-agreements `
        --silent

    $InstallExitCode = $LASTEXITCODE

    Refresh-Path

    if (-not (Test-Command $Command)) {
        Write-Host "$Name installation command returned: $InstallExitCode" -ForegroundColor Yellow
        Stop-Setup "$Name installation could not be verified. Check the WinGet installation output, then run setup again."
    }

    Write-Host "$Name installed successfully." -ForegroundColor Green
}


function Ensure-Namespace {
    param([string]$Namespace)

    Write-Host "`nChecking Kubernetes namespace: $Namespace"

    # --ignore-not-found prevents an expected NotFound response
    # from being treated as an error.
    $ExistingNamespace = kubectl --context $Context get namespace $Namespace `
        --ignore-not-found -o name 2>$null

    if ($LASTEXITCODE -ne 0) {
        Stop-Setup "Unable to check namespace '$Namespace'. Verify Kubernetes cluster connectivity."
    }

    if ($ExistingNamespace -eq "namespace/$Namespace") {
        Write-Host "Namespace '$Namespace' already exists. Reusing it." -ForegroundColor Yellow
    }
    else {
        Write-Host "Namespace '$Namespace' does not exist. Creating it..." -ForegroundColor Yellow

        kubectl --context $Context create namespace $Namespace

        if ($LASTEXITCODE -ne 0) {
            Stop-Setup "Failed to create namespace '$Namespace'."
        }

        Write-Host "Namespace '$Namespace' created successfully." -ForegroundColor Green
    }
}


# ------------------------------------------------------------
# 1. Validate project files
# ------------------------------------------------------------

Step "Validating project files"

if (-not (Test-Path "$ProjectRoot\helm\ai-gateway\Chart.yaml")) {
    Stop-Setup "Gateway Helm chart not found."
}

if (-not (Test-Path "$ProjectRoot\helm\mock-llm\Chart.yaml")) {
    Stop-Setup "Mock LLM Helm chart not found."
}

if (-not (Test-Path "$ProjectRoot\Monitoring\install-monitoring.ps1")) {
    Stop-Setup "Monitoring installer not found."
}

Write-Host "Project files verified." -ForegroundColor Green

# ------------------------------------------------------------
# 2. Check WinGet
# ------------------------------------------------------------

Step "Checking Windows Package Manager"

Refresh-Path

if (-not (Test-Command "winget")) {
    Stop-Setup "WinGet is not available. Install or update Microsoft App Installer from the Microsoft Store, then run this script again."
}

Write-Host "WinGet is available." -ForegroundColor Green

# ------------------------------------------------------------
# 3. Install prerequisites automatically
# ------------------------------------------------------------

Step "Installing required prerequisites"

# Docker Desktop
Install-WinGetPackage `
    -Name "Docker Desktop" `
    -PackageId "Docker.DockerDesktop" `
    -Command "docker"

# kubectl
Install-WinGetPackage `
    -Name "kubectl" `
    -PackageId "Kubernetes.kubectl" `
    -Command "kubectl"

# kind
Install-WinGetPackage `
    -Name "kind" `
    -PackageId "Kubernetes.kind" `
    -Command "kind"

# Helm
Install-WinGetPackage `
    -Name "Helm" `
    -PackageId "Helm.Helm" `
    -Command "helm"

Refresh-Path

# ------------------------------------------------------------
# 4. Verify installed tools
# ------------------------------------------------------------

Step "Verifying installed prerequisites"

$RequiredTools = @("docker", "kubectl", "kind", "helm")

foreach ($Tool in $RequiredTools) {
    if (-not (Test-Command $Tool)) {
        Stop-Setup "$Tool is still unavailable after installation."
    }

    Write-Host "$Tool is available." -ForegroundColor Green
}

# ------------------------------------------------------------
# 5. Start Docker Desktop
# ------------------------------------------------------------

Step "Starting Docker Desktop"

$DockerDesktopPaths = @(
    "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe",
    "$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe"
)

$DockerDesktopExe = $DockerDesktopPaths |
    Where-Object { Test-Path $_ } |
    Select-Object -First 1

if (-not $DockerDesktopExe) {
    Stop-Setup "Docker Desktop executable was not found. Check the Docker Desktop installation."
}

$DockerProcess = Get-Process -Name "Docker Desktop" -ErrorAction SilentlyContinue

if (-not $DockerProcess) {
    Write-Host "Launching Docker Desktop..."

    Start-Process -FilePath $DockerDesktopExe
}
else {
    Write-Host "Docker Desktop is already running." -ForegroundColor Green
}

Write-Host "Waiting for Docker Engine to become ready..."

$DockerReady = $false

for ($i = 1; $i -le 60; $i++) {
    docker info *> $null

    if ($LASTEXITCODE -eq 0) {
        $DockerReady = $true
        break
    }

    Write-Host "Docker Engine is starting... ($i/60)" -ForegroundColor Yellow
    Start-Sleep -Seconds 5
}

if (-not $DockerReady) {
    Stop-Setup "Docker Engine did not become ready within 5 minutes. Check Docker Desktop, WSL2 configuration, and restart requirements. Run setup again after fixing the issue."
}

Write-Host "Docker Engine is ready." -ForegroundColor Green

# ------------------------------------------------------------
# 6. Create or reuse kind cluster
# ------------------------------------------------------------

Step "Creating or reusing kind cluster"

$Clusters = @(kind get clusters)

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Unable to retrieve kind clusters."
}

if ($Clusters -contains $ClusterName) {
    Write-Host "kind cluster '$ClusterName' already exists. Reusing it." -ForegroundColor Yellow
}
else {
    Write-Host "Creating kind cluster '$ClusterName'..."

    kind create cluster --name $ClusterName --wait 180s

    if ($LASTEXITCODE -ne 0) {
        Stop-Setup "Failed to create kind cluster."
    }
}

kubectl --context $Context cluster-info

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Unable to connect to Kubernetes cluster."
}

# ------------------------------------------------------------
# 7. Deploy Mock LLM Provider
# ------------------------------------------------------------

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

# ------------------------------------------------------------
# 8. Deploy AI Gateway
# ------------------------------------------------------------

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

# ------------------------------------------------------------
# 9. Verify application deployments
# ------------------------------------------------------------

Step "Verifying application deployments"

kubectl --context $Context rollout status deployment/mock-llm `
    -n llm-ns --timeout=180s

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "Mock LLM deployment rollout failed."
}

kubectl --context $Context rollout status deployment/ai-gateway `
    -n ai-gateway --timeout=180s

if ($LASTEXITCODE -ne 0) {
    Stop-Setup "AI Gateway deployment rollout failed."
}

Write-Host "`nMock LLM pods:" -ForegroundColor Cyan
kubectl --context $Context get pods -n llm-ns

Write-Host "`nAI Gateway pods:" -ForegroundColor Cyan
kubectl --context $Context get pods -n ai-gateway

# ------------------------------------------------------------
# 10. Install Prometheus and Grafana
# ------------------------------------------------------------

Step "Installing Prometheus and Grafana"

& "$ProjectRoot\Monitoring\install-monitoring.ps1" -Context $Context

if (-not $?) {
    Stop-Setup "Monitoring installation failed."
}

# ------------------------------------------------------------
# 11. Save Grafana credentials
# ------------------------------------------------------------

Step "Saving Grafana credentials"

$PasswordBase64 = kubectl --context $Context get secret grafana `
    -n default -o "jsonpath={.data.admin-password}"

if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($PasswordBase64)) {
    Stop-Setup "Could not retrieve the Grafana admin password."
}

try {
    $GrafanaPassword = [System.Text.Encoding]::UTF8.GetString(
        [System.Convert]::FromBase64String($PasswordBase64)
    )
}
catch {
    Stop-Setup "Failed to decode the Grafana admin password."
}

if ([string]::IsNullOrWhiteSpace($GrafanaPassword)) {
    Stop-Setup "Grafana password is empty."
}

$CredentialContent = @"
Grafana username: admin
Grafana password: $GrafanaPassword
"@

Set-Content -Path $CredentialsFile -Value $CredentialContent -Encoding UTF8

Write-Host "Grafana credentials saved to: $CredentialsFile" -ForegroundColor Green
Write-Host "Keep this file private." -ForegroundColor Yellow

# ------------------------------------------------------------
# 12. Setup complete
# ------------------------------------------------------------

Step "Setup complete"

Write-Host @"

================ ACCESS INSTRUCTIONS ================

1. Grafana credentials:

   Get-Content "$CredentialsFile"

2. Open two separate PowerShell terminals.

   AI Gateway:
   kubectl --context $Context port-forward -n ai-gateway svc/ai-gateway 8000:8000

   Grafana:
   kubectl --context $Context port-forward -n default svc/grafana 3000:80

3. Open these URLs:

   AI Gateway health: http://localhost:8000/health/ready
   Grafana:           http://localhost:3000

4. Keep both PowerShell terminals open while accessing
   the services. Press Ctrl+C to stop port-forwarding.

=====================================================

"@ -ForegroundColor Cyan
