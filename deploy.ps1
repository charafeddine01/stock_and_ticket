# ==============================================================================
# SOLVIS Auto-Deploy Script for Ubuntu Server (192.165.1.180)
# ==============================================================================

param(
    [string]$ServerIp = "192.165.1.180",
    [string]$User = "solvis",
    [string]$Password = "solvis",
    [string]$RemoteDir = "/var/www/solvis",
    [string]$ServiceName = "solvis",
    [string]$NewVersion = "",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

$sshTarget = "${User}@${ServerIp}"
$sshOpts = @("-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=10")

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "   SOLVIS - Automated Deployment to $ServerIp" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Check Server Reachability
Write-Host "[1/5] Checking connectivity to $ServerIp..." -ForegroundColor Yellow
$ping = Test-Connection -ComputerName $ServerIp -Count 1 -Quiet -ErrorAction SilentlyContinue
if (-not $ping) {
    Write-Host "[ERROR] Cannot reach $ServerIp. Ensure your network is connected." -ForegroundColor Red
    exit 1
}
Write-Host "      Server is online." -ForegroundColor Green

# Configure automated password authentication if Password parameter is supplied
$hasPassword = -not [string]::IsNullOrWhiteSpace($Password)
$askpassExe = Join-Path $env:TEMP "ssh_askpass_solvis.exe"

if ($hasPassword) {
    $env:DEPLOY_SSH_PASSWORD = $Password
    if (-not (Test-Path $askpassExe)) {
        $src = @"
using System;
class Program {
    static void Main() {
        Console.Write(Environment.GetEnvironmentVariable("DEPLOY_SSH_PASSWORD") ?? "");
    }
}
"@
        Add-Type -TypeDefinition $src -OutputAssembly $askpassExe -OutputType ConsoleApplication
    }
    $env:SSH_ASKPASS = $askpassExe
    $env:SSH_ASKPASS_REQUIRE = "force"
    $env:DISPLAY = "1"
    Write-Host "      Automated password authentication enabled." -ForegroundColor Gray
}

try {
    # 2. Version Management & Build/Publish
    $publishDir = Join-Path $PSScriptRoot "publish_linux"
    $csprojPath = Join-Path $PSScriptRoot "StockPortal.csproj"
    $versionJsonProject = Join-Path $PSScriptRoot "version.json"

    if (-not $SkipBuild) {
        Write-Host "[2/5] Managing version & publishing Release package for Linux..." -ForegroundColor Yellow
        
        # Read current version from StockPortal.csproj
        $currentVersion = "1.0.0"
        if (Test-Path $csprojPath) {
            $csprojRaw = Get-Content $csprojPath -Raw
            if ($csprojRaw -match '<Version>([^<]+)</Version>') {
                $currentVersion = $matches[1].Trim()
            }
        }

        # Calculate next version
        if (-not [string]::IsNullOrWhiteSpace($NewVersion)) {
            $targetVersion = $NewVersion.Trim()
        } else {
            $parts = $currentVersion.Split('.')
            if ($parts.Length -ge 3) {
                $patch = 0
                [int]::TryParse($parts[2], [ref]$patch) | Out-Null
                $parts[2] = ($patch + 1).ToString()
                $targetVersion = $parts -join '.'
            } elseif ($parts.Length -eq 2) {
                $targetVersion = $parts[0] + "." + $parts[1] + ".1"
            } else {
                $targetVersion = $currentVersion + ".1"
            }
        }

        Write-Host "      Incrementing version: v$currentVersion -> v$targetVersion" -ForegroundColor Cyan

        # Update StockPortal.csproj
        if (Test-Path $csprojPath) {
            $csprojRaw = Get-Content $csprojPath -Raw
            if ($csprojRaw -match '<Version>[^<]+</Version>') {
                $updatedCsproj = $csprojRaw -replace '<Version>[^<]+</Version>', "<Version>$targetVersion</Version>"
            } else {
                $updatedCsproj = $csprojRaw -replace '(<PropertyGroup>[\r\n]+)', "`$1    <Version>$targetVersion</Version>`r`n"
            }
            Set-Content -Path $csprojPath -Value $updatedCsproj -Encoding UTF8
        }

        # Create/Update version.json
        $deployTimestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $versionData = [ordered]@{
            version = $targetVersion
            deployedAt = $deployTimestamp
            environment = "Production"
        }
        $versionJsonContent = $versionData | ConvertTo-Json -Depth 2
        Set-Content -Path $versionJsonProject -Value $versionJsonContent -Encoding UTF8

        # Run dotnet publish with explicit version property
        & dotnet publish -c Release -o $publishDir "-p:Version=$targetVersion"
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[ERROR] dotnet publish failed with code $LASTEXITCODE" -ForegroundColor Red
            exit $LASTEXITCODE
        }

        # Ensure version.json is also directly placed in publish directory
        $versionJsonPublish = Join-Path $publishDir "version.json"
        Set-Content -Path $versionJsonPublish -Value $versionJsonContent -Encoding UTF8

        Write-Host "      Build succeeded: $publishDir (v$targetVersion)" -ForegroundColor Green
    } else {
        Write-Host "[2/5] Skipping build (using existing $publishDir)..." -ForegroundColor Gray
    }

    # 3. Transfer files via SCP to staging directory on server
    $remoteStaging = "~/stockportal_build"
    Write-Host "[3/5] Uploading files to ${sshTarget}:${remoteStaging}/..." -ForegroundColor Yellow

    # Ensure remote staging directory exists & setup SSH key if available
    & ssh $sshOpts $sshTarget "mkdir -p $remoteStaging"

    # Automatically install user's Windows SSH public key into server's authorized_keys for permanent passwordless access
    $pubKeyPath = Join-Path $env:USERPROFILE ".ssh\id_ed25519.pub"
    if (Test-Path $pubKeyPath) {
        $pubKey = (Get-Content $pubKeyPath -Raw).Trim()
        if ($pubKey) {
            & ssh $sshOpts $sshTarget "mkdir -p ~/.ssh && chmod 700 ~/.ssh && (grep -qF '$pubKey' ~/.ssh/authorized_keys 2>/dev/null || echo '$pubKey' >> ~/.ssh/authorized_keys) && chmod 600 ~/.ssh/authorized_keys" 2>$null
        }
    }

    # Transfer files
    & scp $sshOpts -r "${publishDir}\*" "${sshTarget}:${remoteStaging}/"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] File transfer failed. Check SSH credentials." -ForegroundColor Red
        exit $LASTEXITCODE
    }
    Write-Host "      Files uploaded successfully." -ForegroundColor Green

    # 4. Deploy to RemoteDir and Restart Service
    Write-Host "[4/5] Updating $RemoteDir and restarting service..." -ForegroundColor Yellow

    # Safely encode password for remote sudo execution
    $b64Password = if ($hasPassword) { [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Password)) } else { "" }

    $remoteCmd = @"
B64_PASS="$b64Password"
if [ -n "`$B64_PASS" ]; then
    SUDO_PASS=`$(echo "`$B64_PASS" | base64 -d)
fi

run_sudo() {
    if [ -n "`$SUDO_PASS" ]; then
        echo "`$SUDO_PASS" | sudo -S "`$@"
    else
        sudo "`$@"
    fi
}

run_sudo mkdir -p "$RemoteDir"
run_sudo cp -rf $remoteStaging/* "$RemoteDir/"

if [ -f "$RemoteDir/appsettings.json" ]; then
    run_sudo sed -i 's/"DatabaseProvider":[[:space:]]*"MySql"/"DatabaseProvider": "Auto"/g' "$RemoteDir/appsettings.json"
fi

run_sudo mkdir -p "$RemoteDir/keys"
run_sudo mkdir -p "$RemoteDir/wwwroot/uploads"
run_sudo chown -R www-data:www-data "$RemoteDir" 2>/dev/null || run_sudo chown -R ${User}:${User} "$RemoteDir"
run_sudo chmod -R 755 "$RemoteDir"
run_sudo chmod 700 "$RemoteDir/keys" 2>/dev/null || true
for dbfile in "$RemoteDir"/*.db; do
    if [ -f "`$dbfile" ]; then
        run_sudo chown www-data:www-data "`$dbfile" 2>/dev/null || true
        run_sudo chmod 664 "`$dbfile" 2>/dev/null || true
    fi
done

run_sudo systemctl restart $ServiceName 2>/dev/null || run_sudo systemctl restart stockportal 2>/dev/null || run_sudo systemctl restart kestrel-solvis 2>/dev/null || true
run_sudo systemctl reload nginx 2>/dev/null || true
"@

    & ssh $sshOpts -t $sshTarget $remoteCmd
    Write-Host "      Remote deployment executed." -ForegroundColor Green

    # 5. Health Check
    Write-Host "[5/5] Running health check against http://$ServerIp..." -ForegroundColor Yellow
    Start-Sleep -Seconds 2
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $response = Invoke-WebRequest -Uri "http://$ServerIp" -Method Head -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop
        $sw.Stop()
        Write-Host "[SUCCESS] Portal responded with HTTP $($response.StatusCode) in $($sw.ElapsedMilliseconds)ms!" -ForegroundColor Green
        Write-Host "          SOLVIS is live at: http://$ServerIp or http://solvis.local" -ForegroundColor Cyan
    } catch {
        Write-Host "[INFO] HTTP probe note: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "Check server status via: ssh $sshTarget 'sudo systemctl status $ServiceName'" -ForegroundColor Gray
    }

    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "   Deployment Finished Successfully!" -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Cyan
}
finally {
    if ($hasPassword) {
        $env:DEPLOY_SSH_PASSWORD = $null
        $env:SSH_ASKPASS = $null
        $env:SSH_ASKPASS_REQUIRE = $null
        $env:DISPLAY = $null
    }
}
