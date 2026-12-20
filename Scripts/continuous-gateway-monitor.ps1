param(
    [string]$GatewayUrl = "http://localhost:8000",
    [int]$IntervalSeconds = 1
)

$Url = "$($GatewayUrl.TrimEnd('/'))/v1/chat/completions"

$Payload = @{
    model = "mock-model"
    messages = @(
        @{
            role = "user"
            content = "Continuous gateway incident monitoring request"
        }
    )
} | ConvertTo-Json -Depth 5

$RequestNumber = 0

Write-Host "Monitoring AI Gateway: $Url" -ForegroundColor Cyan
Write-Host "Press Ctrl+C to stop.`n" -ForegroundColor Yellow

while ($true) {
    $RequestNumber++
    $StartTime = Get-Date

    try {
        $Response = Invoke-WebRequest `
            -Uri $Url `
            -Method POST `
            -ContentType "application/json" `
            -Body $Payload `
            -TimeoutSec 25 `
            -UseBasicParsing `
            -ErrorAction Stop

        $Elapsed = [math]::Round(((Get-Date) - $StartTime).TotalMilliseconds, 2)
        $StatusCode = [int]$Response.StatusCode

        if ($StatusCode -eq 200) {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Request #$RequestNumber | HTTP 200 | HEALTHY | $Elapsed ms" -ForegroundColor Green
        }
        else {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Request #$RequestNumber | HTTP $StatusCode | UNAVAILABLE | $Elapsed ms" -ForegroundColor Red
        }
    }
    catch {
        $Elapsed = [math]::Round(((Get-Date) - $StartTime).TotalMilliseconds, 2)
        $StatusCode = $null

        if ($_.Exception.Response) {
            try {
                $StatusCode = [int]$_.Exception.Response.StatusCode
            }
            catch {}
        }

        if ($StatusCode) {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Request #$RequestNumber | HTTP $StatusCode | UNAVAILABLE | $Elapsed ms" -ForegroundColor Red
        }
        else {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Request #$RequestNumber | CONNECTION ERROR | UNAVAILABLE | $Elapsed ms" -ForegroundColor Red
        }
    }

    Start-Sleep -Seconds $IntervalSeconds
}