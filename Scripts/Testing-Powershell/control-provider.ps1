[CmdletBinding()]
param(
    [string]$Url = $(if ($env:MOCK_ADMIN_URL) { $env:MOCK_ADMIN_URL } else { "http://localhost:9000/admin/scenario" }),
    [ValidateSet("healthy","rate-limit","server-error","slow","timeout","outage","down","mixed","custom")]
    [string]$Scenario,
    [string]$Json,
    [switch]$Show
)

$ErrorActionPreference = "Stop"
$timeout = 8
if ($env:ADMIN_TIMEOUT_SECONDS) {
    $parsed = 0
    if ([int]::TryParse($env:ADMIN_TIMEOUT_SECONDS, [ref]$parsed) -and $parsed -gt 0) { $timeout = $parsed }
}

function Show-Usage {
@"
Usage:
  .\control-provider.ps1 [-Url URL] -Show
  .\control-provider.ps1 [-Url URL] -Scenario <name>
  .\control-provider.ps1 [-Url URL] -Scenario custom -Json '<json>'

Scenarios:
  healthy       Provider responds normally
  rate-limit    Provider returns HTTP 429 for every request
  server-error  Provider returns HTTP 500 for every request
  slow          Provider adds 2.5 seconds of latency
  timeout       Provider adds 15 seconds of latency
  outage        Provider temporarily returns unavailable responses (60 seconds)
  down          Provider stays unavailable until changed
  mixed         Combination of rate limits, server errors and latency

Environment:
  MOCK_ADMIN_URL, ADMIN_TIMEOUT_SECONDS
"@
}

function Invoke-AdminRequest {
    param([ValidateSet("GET","POST")][string]$Method, [string]$Body)
    try {
        $params = @{
            Uri = $Url
            Method = $Method
            TimeoutSec = $timeout
            UseBasicParsing = $true
        }
        if ($Method -eq "POST") {
            $params.ContentType = "application/json"
            $params.Body = $Body
        }
        $response = Invoke-WebRequest @params
        Write-Output $response.Content
        if ([int]$response.StatusCode -lt 200 -or [int]$response.StatusCode -ge 300) {
            throw "Provider admin API returned HTTP $($response.StatusCode)"
        }
    }
    catch {
        if ($_.Exception.Response) {
            $statusCode = [int]$_.Exception.Response.StatusCode
            $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
            $content = $reader.ReadToEnd()
            if ($content) { Write-Output $content }
            throw "Provider admin API returned HTTP $statusCode. $($_.Exception.Message)"
        }
        throw "Cannot reach mock-provider admin API at $Url. $($_.Exception.Message)"
    }
}

if ($Show -or (-not $Scenario)) {
    Write-Host "Current mock-provider configuration:"
    Invoke-AdminRequest -Method GET
    exit 0
}

switch ($Scenario) {
    "healthy"      { $payload = '{"preset":"healthy"}' }
    "rate-limit"   { $payload = '{"rate_limit_rate":1.0,"retry_after_seconds":1}' }
    "server-error" { $payload = '{"failure_rate":1.0}' }
    "slow"         { $payload = '{"base_latency_ms":2500,"extra_latency_ms":0,"latency_jitter_ms":500}' }
    "timeout"      { $payload = '{"base_latency_ms":15000,"extra_latency_ms":0,"latency_jitter_ms":0}' }
    "outage"       { $payload = '{"unavailable_seconds":60}' }
    "down"         { $payload = '{"preset":"down"}' }
    "mixed"        { $payload = '{"rate_limit_rate":0.25,"failure_rate":0.25,"base_latency_ms":1000,"extra_latency_ms":1500,"latency_jitter_ms":750,"retry_after_seconds":1}' }
    "custom" {
        if (-not $Json) { throw "For custom, provide -Json with a JSON object." }
        try { $null = $Json | ConvertFrom-Json } catch { throw "Invalid JSON supplied to -Json." }
        $payload = $Json
    }
}

Write-Host "Applying scenario '$Scenario' to $Url"
Invoke-AdminRequest -Method POST -Body $payload
