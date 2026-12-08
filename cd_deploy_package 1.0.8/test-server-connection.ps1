<#
.SYNOPSIS
    SOLVIS - Test Connection to Server (192.165.1.180) [PowerShell 7 Optimized]
.DESCRIPTION
    Quick diagnostic script to verify reachability of 192.165.1.180 from the offline Windows PC.
#>

param(
    [string]$ServerIp = "192.165.1.180"
)

try {
    Write-Host "======================================================================" -ForegroundColor Cyan
    Write-Host "   SOLVIS - Offline Network Diagnostic Tool" -ForegroundColor Cyan
    Write-Host "   PowerShell Edition: $($PSVersionTable.PSEdition) $($PSVersionTable.PSVersion)" -ForegroundColor DarkCyan
    Write-Host "   Testing Target Server: $ServerIp" -ForegroundColor Cyan
    Write-Host "======================================================================" -ForegroundColor Cyan

    $promptIp = Read-Host "`nPress ENTER to test [$ServerIp] or enter new IP"
    if (-not [string]::IsNullOrWhiteSpace($promptIp)) {
        $ServerIp = $promptIp.Trim()
    }
    Write-Host "--> Testing Server IP: $ServerIp`n" -ForegroundColor Green

    # 1. ICMP Ping Test
    Write-Host "[1/3] Testing Ping (ICMP)..." -ForegroundColor Yellow
    $ping = Test-Connection -ComputerName $ServerIp -Count 2 -Quiet -ErrorAction SilentlyContinue
    if ($ping) {
        Write-Host "      [PASS] Server responded to Ping." -ForegroundColor Green
    } else {
        Write-Host "      [WARN] Ping failed or filtered by firewall. Checking ports directly..." -ForegroundColor Yellow
    }

    # 2. SSH Port 22 Test
    Write-Host "`n[2/3] Testing SSH Port 22..." -ForegroundColor Yellow
    $sshOpen = $false
    try {
        $client = [System.Net.Sockets.TcpClient]::new()
        $iar = $client.BeginConnect($ServerIp, 22, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(3000, $false)
        if ($ok -and $client.Connected) {
            $sshOpen = $true
            $client.EndConnect($iar)
        }
        $client.Close()
    } catch {}

    if ($sshOpen) {
        Write-Host "      [PASS] SSH Port 22 is OPEN and ready for deployment." -ForegroundColor Green
    } else {
        Write-Host "      [FAIL] Port 22 is NOT reachable. Ensure server is turned on and connected." -ForegroundColor Red
    }

    # 3. HTTP / HTTPS Ports 80 & 443 Test
    Write-Host "`n[3/3] Testing Web Ports (80 & 443)..." -ForegroundColor Yellow
    foreach ($port in @(80, 443)) {
        $webOpen = $false
        try {
            $c = [System.Net.Sockets.TcpClient]::new()
            $iar = $c.BeginConnect($ServerIp, $port, $null, $null)
            $ok = $iar.AsyncWaitHandle.WaitOne(2000, $false)
            if ($ok -and $c.Connected) {
                $webOpen = $true
                $c.EndConnect($iar)
            }
            $c.Close()
        } catch {}

        if ($webOpen) {
            Write-Host "      [PASS] Port $port is OPEN (Web Server is active)." -ForegroundColor Green
        } else {
            Write-Host "      [INFO] Port $port is not responding (Service might be stopped/starting)." -ForegroundColor Gray
        }
    }

    Write-Host "`n======================================================================" -ForegroundColor Cyan
    if ($sshOpen) {
        Write-Host "   RESULT: Server is READY for deployment via 'deploy-to-server.bat'!" -ForegroundColor Green
    } else {
        Write-Host "   RESULT: Connection issue detected. Please check network cable / IP settings." -ForegroundColor Red
    }
    Write-Host "======================================================================" -ForegroundColor Cyan
}
catch {
    Write-Host "`n[ERROR] Diagnostic error: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Write-Host "`n"
    Write-Host "Diagnostic finished. Press ENTER to close this window..." -ForegroundColor Cyan
    Read-Host
}
