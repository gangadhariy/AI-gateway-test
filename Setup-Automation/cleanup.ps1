# FULL AI Gateway environment and tooling cleanup for Windows PowerShell.
# Run from the cloned repository root:
#   Set-ExecutionPolicy -Scope Process Bypass
#   .\Setup-Automation\cleanup.ps1
#
# WARNING: This removes Docker Desktop and ALL local Docker data.

$ErrorActionPreference = "Continue"

$ScriptDir = $PSScriptRoot
$ClusterName = "ai-gateway-cluster"
$CredentialsFile = Join-Path $ScriptDir "grafana-credentials.txt"

function Step {
    param([string]$Message)
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}

Step "Warning: full Docker and Kubernetes tooling removal"

Write-Host @"
This script will remove, where installed:
  - kind cluster: $ClusterName, if it exists
  - Docker Desktop and its local data
  - ALL local Docker containers, images, volumes, and networks
  - kind, kubectl, and Helm
  - Current user's Docker, Kubernetes, and Helm configuration/cache
  - Generated Grafana credentials file

This affects every Docker/Kubernetes project on this machine.
Project source files and documentation will NOT be deleted.
"@ -ForegroundColor Yellow

$Confirmation = Read-Host "Type 'REMOVE-ALL-DOCKER-KUBERNETES-TOOLS' to continue"

if ($Confirmation -cne "REMOVE-ALL-DOCKER-KUBERNETES-TOOLS") {
    Write-Host "Confirmation did not match. Cleanup cancelled." -ForegroundColor Yellow
    exit 0
}

Step "Deleting the AI Gateway kind cluster"

$KindCommand = Get-Command kind -ErrorAction SilentlyContinue
if ($KindCommand) {
    $Clusters = & kind get clusters 2>$null
    if ($LASTEXITCODE -eq 0 -and $Clusters -contains $ClusterName) {
        & kind delete cluster --name $ClusterName
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Could not delete the kind cluster. Continuing with tool removal." -ForegroundColor Yellow
        }
        else {
            Write-Host "Deleted kind cluster '$ClusterName'." -ForegroundColor Green
        }
    }
    else {
        Write-Host "kind cluster '$ClusterName' does not exist."
    }
}
else {
    Write-Host "kind is not installed; skipping cluster deletion."
}

Step "Stopping Docker Desktop"

Get-Process "Docker Desktop", "com.docker.backend", "com.docker.build" -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue

Get-Service -Name "com.docker.service" -ErrorAction SilentlyContinue |
    Stop-Service -Force -ErrorAction SilentlyContinue

Step "Uninstalling tools using available package managers"

# Winget package IDs. Missing packages are skipped.
$WingetPackages = @(
    "Docker.DockerDesktop",
    "Kubernetes.kind",
    "Kubernetes.kubectl",
    "Helm.Helm"
)

$Winget = Get-Command winget -ErrorAction SilentlyContinue
if ($Winget) {
    foreach ($PackageId in $WingetPackages) {
        Write-Host "Attempting winget uninstall: $PackageId"
        & winget uninstall --id $PackageId --exact --silent `
            --accept-source-agreements --disable-interactivity 2>$null
    }
}
else {
    Write-Host "winget not found; skipping winget uninstall."
}

# Also remove common Chocolatey installations, if Chocolatey is available.
$Choco = Get-Command choco -ErrorAction SilentlyContinue
if ($Choco) {
    foreach ($PackageName in @("docker-desktop", "kind", "kubernetes-cli", "kubernetes-helm")) {
        Write-Host "Attempting Chocolatey uninstall: $PackageName"
        & choco uninstall $PackageName -y --no-progress
    }
}

# Also remove common Scoop installations, if Scoop is available.
$Scoop = Get-Command scoop -ErrorAction SilentlyContinue
if ($Scoop) {
    foreach ($PackageName in @("docker", "kind", "kubectl", "helm")) {
        Write-Host "Attempting Scoop uninstall: $PackageName"
        & scoop uninstall $PackageName
    }
}

Step "Removing remaining Docker Desktop WSL distributions"

$Wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
if ($Wsl) {
    $WslList = & wsl.exe --list --quiet 2>$null
    foreach ($Distro in @("docker-desktop", "docker-desktop-data")) {
        $Found = $false
        foreach ($Entry in $WslList) {
            $CleanEntry = ($Entry -replace "`0", "").Trim()
            if ($CleanEntry -eq $Distro) {
                $Found = $true
            }
        }

        if ($Found) {
            Write-Host "Unregistering WSL distribution '$Distro'..."
            & wsl.exe --unregister $Distro
        }
    }
}

Step "Removing remaining tool executables"

# Remove standalone executables left behind by manual installations.
# Package-manager uninstalls above are attempted first.
foreach ($Tool in @("docker", "kind", "kubectl", "helm")) {
    $RemainingCommand = Get-Command $Tool -ErrorAction SilentlyContinue
    if ($RemainingCommand -and $RemainingCommand.Source -and
        (Test-Path -LiteralPath $RemainingCommand.Source -PathType Leaf)) {
        $ExecutablePath = $RemainingCommand.Source
        if ([System.IO.Path]::GetExtension($ExecutablePath) -in @(".exe", ".cmd", ".bat")) {
            Remove-Item -LiteralPath $ExecutablePath -Force -ErrorAction SilentlyContinue
            Write-Host "Removed remaining executable: $ExecutablePath"
        }
    }
}

Step "Removing remaining user configuration and cache"

$PathsToRemove = @(
    (Join-Path $env:USERPROFILE ".docker"),
    (Join-Path $env:USERPROFILE ".kube"),
    (Join-Path $env:APPDATA "Docker"),
    (Join-Path $env:LOCALAPPDATA "Docker"),
    (Join-Path $env:LOCALAPPDATA "DockerDesktop"),
    (Join-Path $env:ProgramData "Docker"),
    (Join-Path $env:ProgramData "DockerDesktop"),
    (Join-Path $env:APPDATA "helm"),
    (Join-Path $env:LOCALAPPDATA "helm")
)

foreach ($Path in $PathsToRemove) {
    if (Test-Path $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Removed: $Path"
    }
}

Step "Removing Grafana credentials"

if (Test-Path $CredentialsFile) {
    Remove-Item -LiteralPath $CredentialsFile -Force
    Write-Host "Removed: $CredentialsFile" -ForegroundColor Green
}
else {
    Write-Host "Grafana credentials file does not exist."
}

Step "Checking remaining commands"

foreach ($Tool in @("docker", "kind", "kubectl", "helm")) {
    $Remaining = Get-Command $Tool -ErrorAction SilentlyContinue
    if ($Remaining) {
        Write-Host "$Tool is still available at $($Remaining.Source). It may have been installed manually or through another package manager." -ForegroundColor Yellow
    }
    else {
        Write-Host "$Tool is no longer available in PATH." -ForegroundColor Green
    }
}

Step "Full cleanup complete"

Write-Host @"

================ CLEANUP SUMMARY ================

Removal was attempted for:
  - AI Gateway kind cluster
  - Docker Desktop and local Docker data
  - kind, kubectl, and Helm
  - Docker/Kubernetes/Helm user configuration and caches
  - Generated Grafana credentials file

Not removed:
  - Project source code and documentation
  - Unrelated applications and system packages

If Docker Desktop or a tool was installed manually or by a
different package manager, uninstall it using that installer.
A Windows restart may be required to finish removing Docker components.

=================================================

"@ -ForegroundColor Cyan
