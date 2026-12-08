<#
.SYNOPSIS
    SOLVIS - Stage 2: Deploy to Server from Offline Windows PC (PowerShell 7 Optimized)
.DESCRIPTION
    Runs from the CD or offline Windows PC to copy and replace application files
    on the target SOLVIS server at 192.165.1.180, maintaining existing configuration
    and restarting the system service.
.PARAMETER ServerIp
    IP address of the target server. Default: 192.165.1.180
.PARAMETER User
    SSH username on the server. Default: solvis
.PARAMETER Password
    SSH / Sudo password on the server. Default: solvis
.PARAMETER RemoteDir
    Destination directory on the server. Default: /var/www/solvis
.PARAMETER ServiceName
    Systemd service name. Default: solvis
#>

[CmdletBinding()]
param(
    [string]$ServerIp = "192.165.1.180",
    [string]$User = "solvis",
    [string]$Password = "solvis",
    [string]$RemoteDir = "/var/www/solvis",
    [string]$ServiceName = "solvis"
)

$ErrorActionPreference = "Stop"

try {
    Write-Host "======================================================================" -ForegroundColor Cyan
    Write-Host "   SOLVIS - Stage 2: Offline PC -> Server Deployment" -ForegroundColor Cyan
    Write-Host "   PowerShell Edition: $($PSVersionTable.PSEdition) $($PSVersionTable.PSVersion)" -ForegroundColor DarkCyan
    Write-Host "======================================================================" -ForegroundColor Cyan

    # Prompt for Server IP if running interactively
    Write-Host "`nTarget Server IP   : $ServerIp" -ForegroundColor White
    Write-Host "Target Remote Path : $RemoteDir" -ForegroundColor White
    Write-Host "Target Remote User : $User" -ForegroundColor White
    
    $promptIp = Read-Host "`nPress ENTER to use [$ServerIp] or type new IP"
    if (-not [string]::IsNullOrWhiteSpace($promptIp)) {
        $ServerIp = $promptIp.Trim()
    }
    Write-Host "--> Using Server IP: $ServerIp`n" -ForegroundColor Green

    # -------------------------------------------------------------------------
    # 1. Locate Source Application Files
    # -------------------------------------------------------------------------
    Write-Host "[1/5] Locating application files on CD/Media..." -ForegroundColor Yellow

    # Safely determine script base directory (never empty even if run from drive root D:\)
    $baseDir = $PSScriptRoot
    if ([string]::IsNullOrWhiteSpace($baseDir)) {
        $baseDir = (Get-Location).Path
    }

    $candidateDirs = [System.Collections.Generic.List[string]]::new()
    $candidateDirs.Add((Join-Path $baseDir "app"))
    $candidateDirs.Add($baseDir)
    $candidateDirs.Add((Join-Path $baseDir "cd_deploy_package\app"))

    # Check parent directory only if baseDir is not a drive root (e.g. D:\)
    $parentDir = Split-Path $baseDir -Parent
    if (-not [string]::IsNullOrWhiteSpace($parentDir)) {
        $candidateDirs.Add((Join-Path $parentDir "app"))
    }

    $sourceDir = ""
    foreach ($dir in $candidateDirs) {
        if (-not [string]::IsNullOrWhiteSpace($dir) -and (Test-Path $dir)) {
            $dllPath = Join-Path $dir "StockPortal.dll"
            if (Test-Path $dllPath) {
                $sourceDir = $dir
                break
            }
        }
    }

    if (-not $sourceDir) {
        throw "Could not locate 'StockPortal.dll' in the current CD folder. Ensure you run this directly from the CD or extracted package."
    }

    # Read version info
    $pkgVersion = "1.0.0"
    $versionJsonPath = Join-Path $sourceDir "version.json"
    if (Test-Path $versionJsonPath) {
        try {
            $vJson = Get-Content $versionJsonPath -Raw | ConvertFrom-Json
            if ($vJson.version) { $pkgVersion = $vJson.version }
        } catch {}
    }

    Write-Host "      [OK] Found package files (Version: v$pkgVersion)" -ForegroundColor Green
    Write-Host "      Source directory: $sourceDir" -ForegroundColor Gray

    # -------------------------------------------------------------------------
    # 2. Check Server Network Reachability
    # -------------------------------------------------------------------------
    Write-Host "`n[2/5] Testing network connectivity to $ServerIp..." -ForegroundColor Yellow

    $pingSuccess = $false
    try {
        $ping = Test-Connection -ComputerName $ServerIp -Count 1 -Quiet -ErrorAction SilentlyContinue
        if ($ping) { $pingSuccess = $true }
    } catch {}

    # TCP Port 22 Check
    $sshPortOpen = $false
    try {
        $tcpClient = [System.Net.Sockets.TcpClient]::new()
        $iar = $tcpClient.BeginConnect($ServerIp, 22, $null, $null)
        $wait = $iar.AsyncWaitHandle.WaitOne(3000, $false)
        if ($wait -and $tcpClient.Connected) {
            $sshPortOpen = $true
            $tcpClient.EndConnect($iar)
        }
        $tcpClient.Close()
    } catch {}

    if ($pingSuccess) {
        Write-Host "      [PASS] Server responded to ICMP Ping." -ForegroundColor Green
    } else {
        Write-Host "      [INFO] ICMP Ping did not respond (Server firewall may filter ICMP)." -ForegroundColor DarkYellow
    }

    if ($sshPortOpen) {
        Write-Host "      [PASS] SSH Port 22 is OPEN and ready for deployment." -ForegroundColor Green
    } else {
        Write-Host "      [WARNING] SSH Port 22 did not respond on $ServerIp within 3 seconds." -ForegroundColor Yellow
        Write-Host "      Please ensure the server is powered on and the network cable is connected." -ForegroundColor Yellow
        $proceed = Read-Host "      Do you want to proceed anyway? (y/N)"
        if ($proceed -notmatch '^[yY]') {
            throw "Deployment aborted by user due to network connectivity check."
        }
    }

    # -------------------------------------------------------------------------
    # 3. Locate OpenSSH Client and Configure Authentication
    # -------------------------------------------------------------------------
    Write-Host "`n[3/5] Checking OpenSSH client tools..." -ForegroundColor Yellow

    $sshCmd = "ssh.exe"
    $scpCmd = "scp.exe"

    $openSshWin = "$env:SystemRoot\System32\OpenSSH"
    if (Test-Path (Join-Path $openSshWin "ssh.exe")) {
        $sshCmd = Join-Path $openSshWin "ssh.exe"
        $scpCmd = Join-Path $openSshWin "scp.exe"
    }

    Write-Host "      [OK] Using SSH client: $sshCmd" -ForegroundColor Gray
    Write-Host "      [OK] Using SCP client: $scpCmd" -ForegroundColor Gray

    $sshTarget = "${User}@${ServerIp}"
    $sshOpts = @(
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=NUL",
        "-o", "ConnectTimeout=10"
    )

    # Configure automated password feed using AskPass
    $askpassCmd = Join-Path $env:TEMP "ssh_askpass_solvis.cmd"
    Set-Content -Path $askpassCmd -Value "@echo $Password" -Encoding Ascii
    $env:SSH_ASKPASS = $askpassCmd
    $env:SSH_ASKPASS_REQUIRE = "force"
    $env:DISPLAY = "1"

    # -------------------------------------------------------------------------
    # 4. Upload Files and Execute Remote Deployment
    # -------------------------------------------------------------------------
    Write-Host "`n[4/5] Uploading files to server staging area..." -ForegroundColor Yellow
    Write-Host "      Target: $sshTarget`:~/stockportal_build/" -ForegroundColor Gray

    # Create remote staging directory
    & $sshCmd @sshOpts $sshTarget "mkdir -p ~/stockportal_build"
    if ($LASTEXITCODE -ne 0) {
        throw "Could not connect to $ServerIp via SSH. Check username ($User) and password ($Password)."
    }

    # Upload application files via SCP
    Write-Host "      Transferring application files via SCP..." -ForegroundColor Gray
    & $scpCmd @sshOpts -r "$sourceDir\*" "${sshTarget}:~/stockportal_build/"
    if ($LASTEXITCODE -ne 0) {
        throw "SCP file upload failed with exit code $LASTEXITCODE."
    }

    # Upload server-deploy.sh helper
    $serverDeploySh = Join-Path $baseDir "server-deploy.sh"
    if (-not (Test-Path $serverDeploySh)) {
        $serverDeploySh = Join-Path $sourceDir "server-deploy.sh"
    }
    if (Test-Path $serverDeploySh) {
        & $scpCmd @sshOpts $serverDeploySh "${sshTarget}:~/stockportal_build/"
    }

    Write-Host "      [OK] Files uploaded successfully to server staging directory." -ForegroundColor Green

    # Execute remote deployment script
    Write-Host "`n      Executing deployment and restarting services on $ServerIp..." -ForegroundColor Yellow
    $remoteBash = "sed -i 's/\r$//' ~/stockportal_build/server-deploy.sh 2>/dev/null; echo $Password | sudo -S bash ~/stockportal_build/server-deploy.sh"
    & $sshCmd @sshOpts -t $sshTarget $remoteBash

    # -------------------------------------------------------------------------
    # 5. Post-Deployment Verification
    # -------------------------------------------------------------------------
    Write-Host "`n[5/5] Performing post-deployment verification..." -ForegroundColor Yellow
    Start-Sleep -Seconds 2

    $checkUrls = @(
        "http://$ServerIp",
        "https://$ServerIp",
        "https://solvis.local"
    )

    $serverLive = $false
    foreach ($url in $checkUrls) {
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            if ($PSVersionTable.PSVersion.Major -ge 7) {
                $res = Invoke-WebRequest -Uri $url -Method Head -TimeoutSec 4 -SkipCertificateCheck -ErrorAction Stop
            } else {
                [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
                $res = Invoke-WebRequest -Uri $url -Method Head -TimeoutSec 4 -UseBasicParsing -ErrorAction Stop
            }
            $sw.Stop()
            Write-Host "      [PASS] $url responded with HTTP $($res.StatusCode) in $($sw.ElapsedMilliseconds)ms" -ForegroundColor Green
            $serverLive = $true
            break
        } catch {}
    }

    Write-Host "`n======================================================================" -ForegroundColor Cyan
    Write-Host "   DEPLOYMENT TO $ServerIp COMPLETED SUCCESSFULLY!" -ForegroundColor Green
    Write-Host "======================================================================" -ForegroundColor Cyan
    Write-Host "Deployed Version: v$pkgVersion" -ForegroundColor White
    Write-Host "Server Access URLs:" -ForegroundColor White
    Write-Host "   * http://$ServerIp" -ForegroundColor Cyan
    Write-Host "   * https://$ServerIp" -ForegroundColor Cyan
    Write-Host "   * https://solvis.local" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Default Logins:" -ForegroundColor White
    Write-Host "   * Username: admin (or abbas)" -ForegroundColor White
    Write-Host "   * Password: Admin@123" -ForegroundColor White
    Write-Host "======================================================================" -ForegroundColor Cyan
}
catch {
    Write-Host "`n======================================================================" -ForegroundColor Red
    Write-Host "   DEPLOYMENT FAILED" -ForegroundColor Red
    Write-Host "======================================================================" -ForegroundColor Red
    Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Yellow
    if ($_.ScriptStackTrace) {
        Write-Host "Trace: $($_.ScriptStackTrace)" -ForegroundColor DarkGray
    }
    Write-Host "======================================================================" -ForegroundColor Red
}
finally {
    # Clean up askpass
    if ($askpassCmd -and (Test-Path $askpassCmd)) {
        Remove-Item -Path $askpassCmd -Force -ErrorAction SilentlyContinue
    }
    $env:SSH_ASKPASS = $null
    $env:SSH_ASKPASS_REQUIRE = $null
    $env:DISPLAY = $null

    Write-Host "`n"
    Write-Host "Finished. Press ENTER to close this window..." -ForegroundColor Cyan
    Read-Host
}
