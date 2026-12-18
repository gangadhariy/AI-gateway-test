
param(
    [ValidateSet(
        "all",
        "healthy",
        "rate-limit",
        "server-error",
        "slow",
        "timeout",
        "outage",
        "down",
        "mixed"
    )]
    [string]$Scenario = "healthy",

    [int]$Requests = 10,

    [int]$Concurrency = 2,

    [int]$PauseSeconds = 0,

    [string]$Gateway = "http://localhost:8000",

    [string]$ProviderAdmin = "http://localhost:9000/admin/scenario",

    [string]$ChatPath = "/v1/chat/completions",

    [string]$Model = "mock-model",

    [string]$ApiKey = "",

    [string]$ReportDir = "reports",

    [int]$BreakerCooldownSeconds = 16
)

$ErrorActionPreference = "Stop"

# ------------------------------------------------------------
# Paths and setup
# ------------------------------------------------------------

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent (Split-Path -Parent $scriptDir)

$controlScript = Join-Path $scriptDir "control-provider.ps1"

if (-not (Test-Path $controlScript)) {
    throw "Missing control-provider.ps1 at: $controlScript"
}

if ($Requests -lt 1) {
    throw "Requests must be at least 1."
}

if ($Concurrency -lt 1) {
    throw "Concurrency must be at least 1."
}

$reportPath = Join-Path $projectRoot $ReportDir

if (-not (Test-Path $reportPath)) {
    New-Item -ItemType Directory -Path $reportPath -Force | Out-Null
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"

$csvFile = Join-Path $reportPath "gateway-traffic-$timestamp.csv"
$txtFile = Join-Path $reportPath "gateway-traffic-$timestamp.txt"

$chatUrl = $Gateway.TrimEnd("/") + $ChatPath

$results = @()
$currentScenario = $null

# ------------------------------------------------------------
# Helper: configure provider scenario
# ------------------------------------------------------------

function Set-ProviderScenario {
    param(
        [string]$Name
    )

    Write-Host ""
    Write-Host "Applying provider scenario: $Name" -ForegroundColor Cyan

    & $controlScript -Url $ProviderAdmin -Scenario $Name

    if ($LASTEXITCODE -ne 0) {
        Write-Warning "control-provider.ps1 returned exit code $LASTEXITCODE."
    }
}

# ------------------------------------------------------------
# Helper: send one gateway request
# Uses Invoke-WebRequest, not HttpClient
# ------------------------------------------------------------

$worker = {
    param(
        [int]$RequestNumber,
        [string]$ScenarioName,
        [string]$RequestUrl,
        [string]$RequestModel,
        [string]$Key
    )

    $timer = [System.Diagnostics.Stopwatch]::StartNew()

    $status = 0
    $responseBody = ""
    $errorMessage = ""
    $result = "FAIL"

    try {
        $headers = @{
            "Content-Type" = "application/json"
        }

        if (-not [string]::IsNullOrWhiteSpace($Key)) {
            $headers["Authorization"] = "Bearer $Key"
        }

        $bodyObject = @{
            model = $RequestModel
            messages = @(
                @{
                    role = "user"
                    content = "Automated gateway reliability test. Scenario: $ScenarioName. Request: $RequestNumber"
                }
            )
        }

        $body = $bodyObject | ConvertTo-Json -Depth 10 -Compress

        $response = Invoke-WebRequest `
            -Uri $RequestUrl `
            -Method POST `
            -Headers $headers `
            -Body $body `
            -ContentType "application/json" `
            -UseBasicParsing `
            -TimeoutSec 60 `
            -ErrorAction Stop

        $status = [int]$response.StatusCode
        $responseBody = [string]$response.Content

        if ($status -ge 200 -and $status -lt 300) {
            $result = "SUCCESS"
        }
        else {
            $result = "FAIL"
        }
    }
    catch {
        $errorMessage = $_.Exception.Message

        # Windows PowerShell 5.1 exposes non-2xx HTTP responses
        # through WebException.Response.
        $webResponse = $_.Exception.Response

        if ($null -ne $webResponse) {
            try {
                $status = [int]$webResponse.StatusCode

                $stream = $webResponse.GetResponseStream()

                if ($null -ne $stream) {
                    $reader = New-Object System.IO.StreamReader($stream)
                    $responseBody = $reader.ReadToEnd()
                    $reader.Dispose()
                }
            }
            catch {
                # Preserve the original request error.
            }
        }

        $result = "FAIL"
    }
    finally {
        $timer.Stop()
    }

    [PSCustomObject]@{
        Scenario     = $ScenarioName
        Request      = $RequestNumber
        Status       = $status
        Seconds      = [math]::Round($timer.Elapsed.TotalSeconds, 3)
        Result       = $result
        Error        = $errorMessage
        ResponseBody = $responseBody
    }
}

# ------------------------------------------------------------
# Helper: execute traffic concurrently
# ------------------------------------------------------------

function Invoke-GatewayTraffic {
    param(
        [string]$ScenarioName,
        [int]$TotalRequests,
        [int]$ParallelRequests
    )

    Write-Host ""
    Write-Host "Sending $TotalRequests requests..." -ForegroundColor Yellow
    Write-Host "Concurrency: $ParallelRequests"
    Write-Host "Gateway: $chatUrl"
    Write-Host ""

    $allResults = @()

    $requestNumber = 1

    while ($requestNumber -le $TotalRequests) {

        $batchSize = [math]::Min(
            $ParallelRequests,
            $TotalRequests - $requestNumber + 1
        )

        $jobs = @()

        for ($i = 0; $i -lt $batchSize; $i++) {

            $number = $requestNumber + $i

            $jobs += Start-Job `
                -ScriptBlock $worker `
                -ArgumentList @(
                    $number,
                    $ScenarioName,
                    $chatUrl,
                    $Model,
                    $ApiKey
                )
        }

        foreach ($job in $jobs) {

            $jobResults = Receive-Job -Job $job -Wait

            if ($null -ne $jobResults) {
                $allResults += $jobResults
            }

            Remove-Job -Job $job -Force
        }

        $requestNumber += $batchSize

        if ($PauseSeconds -gt 0 -and $requestNumber -le $TotalRequests) {
            Start-Sleep -Seconds $PauseSeconds
        }
    }

    foreach ($item in $allResults) {

        $statusText = if ($item.Status -eq 0) {
            "HTTP 000"
        }
        else {
            "HTTP $($item.Status)"
        }

        $color = if ($item.Result -eq "SUCCESS") {
            "Green"
        }
        else {
            "Red"
        }

        Write-Host (
            "Request {0}: {1} | {2}s | {3}" -f
            $item.Request,
            $statusText,
            $item.Seconds,
            $item.Result
        ) -ForegroundColor $color

        if (-not [string]::IsNullOrWhiteSpace($item.Error)) {
            Write-Host "  Error: $($item.Error)" -ForegroundColor DarkRed
        }

        if ($item.Status -ge 400 -and -not [string]::IsNullOrWhiteSpace($item.ResponseBody)) {
            Write-Host "  Response: $($item.ResponseBody)" -ForegroundColor DarkYellow
        }
    }

    return $allResults
}

# ------------------------------------------------------------
# Helper: display and save summary
# ------------------------------------------------------------

function Save-ScenarioReport {
    param(
        [array]$Data,
        [string]$ScenarioName
    )

    if ($Data.Count -eq 0) {
        Write-Warning "No results were collected for $ScenarioName."
        return
    }

    $successCount = @($Data | Where-Object {
        $_.Result -eq "SUCCESS"
    }).Count

    $failureCount = @($Data | Where-Object {
        $_.Result -ne "SUCCESS"
    }).Count

    $avgLatency = ($Data |
        Measure-Object -Property Seconds -Average).Average

    $avgLatency = [math]::Round($avgLatency, 3)

    Write-Host ""
    Write-Host "========== $ScenarioName SUMMARY ==========" -ForegroundColor Cyan

    Write-Host "Total requests : $($Data.Count)"
    Write-Host "Successful     : $successCount" -ForegroundColor Green
    Write-Host "Failed         : $failureCount" -ForegroundColor Red
    Write-Host "Average latency: $avgLatency seconds"

    Write-Host "HTTP status breakdown:"

    $Data |
        Group-Object Status |
        Sort-Object Name |
        ForEach-Object {
            Write-Host "  HTTP $($_.Name): $($_.Count)"
        }

    Write-Host "==========================================="

    $Data | Export-Csv -Path $csvFile -NoTypeInformation -Append

    $summary = @"
Scenario: $ScenarioName
Date: $(Get-Date)

Total requests: $($Data.Count)
Successful: $successCount
Failed: $failureCount
Average latency: $avgLatency seconds

HTTP status breakdown:
$(
    ($Data | Group-Object Status | Sort-Object Name | ForEach-Object {
        "HTTP $($_.Name): $($_.Count)"
    }) -join "`r`n"
)

"@

    Add-Content -Path $txtFile -Value $summary
}

# ------------------------------------------------------------
# Scenario mapping
# ------------------------------------------------------------

$scenariosToRun = switch ($Scenario) {

    "all" {
        @(
            "healthy",
            "rate-limit",
            "server-error",
            "slow",
            "timeout",
            "outage",
            "down",
            "mixed"
        )
    }

    default {
        @($Scenario)
    }
}

# ------------------------------------------------------------
# Main execution
# ------------------------------------------------------------

try {

    foreach ($scenarioName in $scenariosToRun) {

        $currentScenario = $scenarioName

        # Configure provider
        Set-ProviderScenario -Name $scenarioName

        # Allow configuration to take effect
        Start-Sleep -Seconds 2

        # Send gateway requests
        $scenarioResults = Invoke-GatewayTraffic `
            -ScenarioName $scenarioName `
            -TotalRequests $Requests `
            -ParallelRequests $Concurrency

        # Save results
        Save-ScenarioReport `
            -Data $scenarioResults `
            -ScenarioName $scenarioName

        $results += $scenarioResults

        # Restore healthy provider after every scenario
        Write-Host ""
        Write-Host "Restoring provider to healthy..." -ForegroundColor Cyan

        Set-ProviderScenario -Name "healthy"

        # Give circuit breaker time to recover before next scenario
        if ($scenarioName -ne $scenariosToRun[-1]) {

            Write-Host "Waiting $BreakerCooldownSeconds seconds before next scenario..."

            Start-Sleep -Seconds $BreakerCooldownSeconds
        }

        $currentScenario = $null
    }
}
finally {

    # Always try to restore healthy provider
    if ($null -ne $currentScenario) {

        Write-Host ""
        Write-Host "Final cleanup: restoring provider to healthy..." -ForegroundColor Yellow

        try {
            Set-ProviderScenario -Name "healthy"
        }
        catch {
            Write-Warning "Could not restore provider automatically: $($_.Exception.Message)"
        }
    }
}

# ------------------------------------------------------------
# Final output
# ------------------------------------------------------------

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "TESTING COMPLETED" -ForegroundColor Green
Write-Host "========================================"

Write-Host "CSV report: $csvFile"
Write-Host "TXT report: $txtFile"

Write-Host ""
Write-Host "Total requests tested: $($results.Count)"

Write-Host ""
