<#
.SYNOPSIS
    SOLVIS - Stage 1: Build & Package for CD (Optical Disc / Offline Staging)
.DESCRIPTION
    Compiles the SOLVIS solution in Release mode, manages versioning,
    and creates a clean, ready-to-burn CD staging folder containing
    the application and all offline deployment tools for server 192.165.1.180.
.PARAMETER OutputDir
    The target directory where the CD package will be created. Default: .\cd_deploy_package
.PARAMETER NewVersion
    Explicit version to assign (e.g., 1.0.1). If not supplied, increments patch version automatically.
.PARAMETER SkipBuild
    Skip dotnet publish and package existing files.
.PARAMETER CopyToDrive
    Optional drive letter of a connected CD-RW/USB drive to copy the package directly (e.g., "E:").
#>

param(
    [string]$OutputDir = "cd_deploy_package",
    [string]$NewVersion = "",
    [switch]$SkipBuild,
    [string]$CopyToDrive = ""
)

$ErrorActionPreference = "Stop"

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "   SOLVIS - Stage 1: CD Deployment Package Generator" -ForegroundColor Cyan
Write-Host "   Target Server for Offline Deployment: 192.165.1.180" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

$projectRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($projectRoot)) {
    $projectRoot = (Get-Location).Path
}
$csprojPath = Join-Path $projectRoot "StockPortal.csproj"
$versionJsonPath = Join-Path $projectRoot "version.json"
$targetOutputDir = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $OutputDir))

# -----------------------------------------------------------------------------
# 1. Version Management
# -----------------------------------------------------------------------------
Write-Host "`n[1/5] Determining version..." -ForegroundColor Yellow

$currentVersion = "1.0.0"
if (Test-Path $versionJsonPath) {
    try {
        $jsonObj = Get-Content $versionJsonPath -Raw | ConvertFrom-Json
        if ($jsonObj.version) { $currentVersion = $jsonObj.version }
    } catch {}
} elseif (Test-Path $csprojPath) {
    $csprojContent = Get-Content $csprojPath -Raw
    if ($csprojContent -match '<Version>([^<]+)</Version>') {
        $currentVersion = $matches[1].Trim()
    }
}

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
        $targetVersion = "$($parts[0]).$($parts[1]).1"
    } else {
        $targetVersion = "$currentVersion.1"
    }
}

Write-Host "      Current version: v$currentVersion" -ForegroundColor Gray
Write-Host "      Target package version: v$targetVersion" -ForegroundColor Green

# Update version in csproj
if (Test-Path $csprojPath) {
    $csprojRaw = Get-Content $csprojPath -Raw
    if ($csprojRaw -match '<Version>[^<]+</Version>') {
        $updatedCsproj = $csprojRaw -replace '<Version>[^<]+</Version>', "<Version>$targetVersion</Version>"
    } else {
        $updatedCsproj = $csprojRaw -replace '(<PropertyGroup>[\r\n]+)', "`$1    <Version>$targetVersion</Version>`r`n"
    }
    Set-Content -Path $csprojPath -Value $updatedCsproj -Encoding UTF8
}

# Update version.json
$deployTimestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
$versionPayload = [ordered]@{
    version = $targetVersion
    deployedAt = $deployTimestamp
    environment = "Production"
}
$versionJsonString = $versionPayload | ConvertTo-Json -Depth 2
Set-Content -Path $versionJsonPath -Value $versionJsonString -Encoding UTF8

# -----------------------------------------------------------------------------
# 2. Build and Publish Application
# -----------------------------------------------------------------------------
$appPublishDir = Join-Path $targetOutputDir "app"

if (-not $SkipBuild) {
    Write-Host "`n[2/5] Compiling and publishing SOLVIS (.NET 10.0 Release)..." -ForegroundColor Yellow
    
    if (-not (Test-Path $appPublishDir)) {
        New-Item -ItemType Directory -Path $appPublishDir -Force | Out-Null
    }

    & dotnet publish $csprojPath --no-restore -c Release -o $appPublishDir "-p:Version=$targetVersion"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] dotnet publish failed with exit code $LASTEXITCODE" -ForegroundColor Red
        exit $LASTEXITCODE
    }

    # Ensure version.json and updated appsettings.json are placed into app directory
    $appVersionJson = Join-Path $appPublishDir "version.json"
    Set-Content -Path $appVersionJson -Value $versionJsonString -Encoding UTF8

    $appSettingsSrc = Join-Path $projectRoot "appsettings.json"
    if (Test-Path $appSettingsSrc) {
        Copy-Item -Path $appSettingsSrc -Destination (Join-Path $appPublishDir "appsettings.json") -Force
    }

    # Clean up any inadvertently nested build artifacts
    foreach ($extra in @("cd_deploy_package", "publish_linux", "publish_ubuntu")) {
        $extraPath = Join-Path $appPublishDir $extra
        if (Test-Path $extraPath) {
            Remove-Item -Path $extraPath -Recurse -Force
        }
    }

    Write-Host "      Application published successfully to: $appPublishDir" -ForegroundColor Green
} else {
    Write-Host "`n[2/5] Skipping build (using existing build in $appPublishDir)..." -ForegroundColor Gray
}

# -----------------------------------------------------------------------------
# 3. Assemble Offline CD Deployment Kit
# -----------------------------------------------------------------------------
Write-Host "`n[3/5] Assembling CD Package contents..." -ForegroundColor Yellow

# Copy Stage 2 deploy scripts into CD root
$offlineDeployPs1 = Join-Path $projectRoot "deploy-to-server.ps1"
$offlineDeployBat = Join-Path $projectRoot "deploy-to-server.bat"
$testConnPs1 = Join-Path $projectRoot "test-server-connection.ps1"
$testConnBat = Join-Path $projectRoot "test-server-connection.bat"

if (Test-Path $offlineDeployPs1) {
    Copy-Item -Path $offlineDeployPs1 -Destination (Join-Path $targetOutputDir "deploy-to-server.ps1") -Force
}
if (Test-Path $offlineDeployBat) {
    Copy-Item -Path $offlineDeployBat -Destination (Join-Path $targetOutputDir "deploy-to-server.bat") -Force
}
if (Test-Path $testConnPs1) {
    Copy-Item -Path $testConnPs1 -Destination (Join-Path $targetOutputDir "test-server-connection.ps1") -Force
}
if (Test-Path $testConnBat) {
    Copy-Item -Path $testConnBat -Destination (Join-Path $targetOutputDir "test-server-connection.bat") -Force
}

# Copy Linux server deployment helper script
$serverDeploySh = Join-Path $projectRoot "server-deploy.sh"
if (Test-Path $serverDeploySh) {
    # Ensure LF line endings for Linux execution
    $shContent = [System.IO.File]::ReadAllText($serverDeploySh) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText((Join-Path $targetOutputDir "server-deploy.sh"), $shContent, [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::WriteAllText((Join-Path $appPublishDir "server-deploy.sh"), $shContent, [System.Text.UTF8Encoding]::new($false))
}

# Copy offline setup tools (SSL, network, domain GPO)
$offlineSetupSrc = Join-Path $projectRoot "offline_server_setup"
if (Test-Path $offlineSetupSrc) {
    $offlineSetupDest = Join-Path $targetOutputDir "offline_server_setup"
    Copy-Item -Path $offlineSetupSrc -Destination $offlineSetupDest -Recurse -Force
}

# Create README and Guide files in CD root
$readmeContent = @"
================================================================================
 SOLVIS Offline CD Deployment Kit (v$targetVersion)
 Target Server: 192.165.1.180
 Packaging Date: $deployTimestamp
================================================================================

[ENGLISH INSTRUCTIONS]
This CD contains the offline deployment package for the SOLVIS Hospital Asset System.

HOW TO DEPLOY FROM THE OFFLINE WINDOWS PC:
1. Insert this CD into the offline Windows PC (or copy this folder to Desktop).
2. Ensure the offline PC is connected to the hospital network where 192.165.1.180 is reachable.
3. (Optional) Run 'test-server-connection.bat' to verify connectivity to 192.165.1.180.
4. Deployment Options:
   - OPTION A (Recommended - 1 Click):
     Double-click 'deploy-to-server.bat'.
     It automatically detects PowerShell 7 (pwsh.exe) or Windows PowerShell, bypasses execution policy,
     runs the full deployment, and keeps the window open so you can view the complete log!
   - OPTION B (Inside PowerShell 7 Terminal):
     Open PowerShell 7 (pwsh), navigate to this folder, and run:
     .\deploy-to-server.ps1
5. The automated script will:
   - Connect to server 192.165.1.180 via OpenSSH/SCP.
   - Backup existing server configurations (appsettings.json) and database.
   - Copy and replace the new application files into /var/www/solvis/.
   - Restart the solvis systemd service and reload nginx.
   - Run a health check and confirm the portal is live.
6. Open your browser and navigate to:
   http://192.165.1.180  or  https://solvis.local
7. Login credentials:
   - Username: admin (or abbas)
   - Password: Admin@123
   (Or click 'Sign In with Windows Domain (Auto-Login)' for instant SSO)

--------------------------------------------------------------------------------
[تعليمات باللغة العربية]
تحتوي هذه الاسطوانة (CD) على حزمة الترقية والنشر غير المتصلة (Offline) لنظام SOLVIS.

طريقة التثبيت من جهاز الويندوز غير المتصل (Offline Windows PC):
1. أدخل الأسطوانة (CD) في محرك الأقراص أو انسخ محتويات المجلد إلى سطح المكتب.
2. تأكد من اتصال جهاز الويندوز بالشبكة الداخلية الموجود بها الخادم (192.165.1.180).
3. (اختياري) شغّل 'test-server-connection.bat' للتأكد من وصول الشبكة للخادم 192.165.1.180.
4. خيارات التشغيل:
   - الخيار الأول (الأسهل بنقرة واحدة):
     اضغط مرتين على 'deploy-to-server.bat'.
     سيقوم السكربت تلقائياً باكتشاف وتشغيل PowerShell 7 الجديد (pwsh.exe)، وتجاوز سياسة الأمان،
     وإبقاء النافذة مفتوحة أمامك بشكل دائم لمتابعة التقرير دون أن تغلق تلقائياً.
   - الخيار الثاني (مباشرة عبر سطر أوامر PowerShell 7):
     افتح نافذة PowerShell 7 (pwsh) وانتقل لمجلد الأسطوانة ثم نفذ:
     .\deploy-to-server.ps1
5. سيقوم السكربت تلقائياً بـ:
   - الاتصال بالخادم 192.165.1.180.
   - أخذ نسخة احتياطية من إعدادات الخادم وقاعدة البيانات (appsettings.json).
   - نسخ واستبدال كافة ملفات النظام في المسار /var/www/solvis/.
   - إعادة تشغيل خدمة solvis وخدمة nginx.
   - فحص استجابة النظام وتأكيد نجاح الترقية.
6. افتح المتصفح وتأكد من فتح الرابط:
   http://192.165.1.180  أو  https://solvis.local
7. بيانات تسجيل الدخول:
   - اسم المستخدم: admin (أو abbas)
   - كلمة المرور: Admin@123
   (أو اضغط زر 'الدخول التلقائي بحساب ويندوز (SSO)' للدخول الفوري)
================================================================================
"@

Set-Content -Path (Join-Path $targetOutputDir "README_CD_DEPLOY.txt") -Value $readmeContent -Encoding UTF8

# Also create package metadata file
$manifest = [ordered]@{
    System = "SOLVIS Hospital Asset & Operations System"
    Version = $targetVersion
    CreatedDate = $deployTimestamp
    TargetServer = "192.165.1.180"
    RemotePath = "/var/www/solvis"
    FilesCount = (Get-ChildItem -Path $appPublishDir -Recurse -File).Count
}
$manifest | ConvertTo-Json -Depth 3 | Set-Content -Path (Join-Path $targetOutputDir "package-manifest.json") -Encoding UTF8

Write-Host "      CD Staging Folder assembled: $targetOutputDir" -ForegroundColor Green

# -----------------------------------------------------------------------------
# 4. Optional Copy to Optical Drive / USB Letter
# -----------------------------------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($CopyToDrive)) {
    Write-Host "`n[4/5] Copying package directly to media drive: $CopyToDrive..." -ForegroundColor Yellow
    $cleanDrive = $CopyToDrive.TrimEnd('\')
    if (-not $cleanDrive.EndsWith(':')) { $cleanDrive += ":" }
    $cleanDrive += "\"
    
    if (Test-Path $cleanDrive) {
        Copy-Item -Path "$targetOutputDir\*" -Destination $cleanDrive -Recurse -Force
        Write-Host "      Successfully copied to drive $cleanDrive" -ForegroundColor Green
    } else {
        Write-Host "      [WARNING] Drive $cleanDrive not found or not ready. Package remains in $targetOutputDir" -ForegroundColor Yellow
    }
} else {
    Write-Host "`n[4/5] Staged for CD burning (no direct drive specified)." -ForegroundColor Gray
}

# -----------------------------------------------------------------------------
# 5. Instructions for Burning
# -----------------------------------------------------------------------------
Write-Host "`n======================================================================" -ForegroundColor Cyan
Write-Host "   STAGE 1 CD PACKAGE CREATED SUCCESSFULLY!" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "Version: v$targetVersion" -ForegroundColor White
Write-Host "Target Server: 192.165.1.180" -ForegroundColor White
Write-Host "CD Package Location: $targetOutputDir" -ForegroundColor White
Write-Host ""
Write-Host "HOW TO BURN THIS TO CD:" -ForegroundColor Yellow
Write-Host "  1. Insert a blank CD-R/RW or DVD into your optical drive." -ForegroundColor Gray
Write-Host "  2. In Windows Explorer, navigate to: $targetOutputDir" -ForegroundColor Gray
Write-Host "  3. Select all files and folders inside '$targetOutputDir'." -ForegroundColor Gray
Write-Host "  4. Right-click -> 'Send to' -> 'CD/DVD drive' (or click 'Share' -> 'Burn to disc')." -ForegroundColor Gray
Write-Host "  5. Eject CD, take it to the offline Windows PC, and run 'deploy-to-server.bat'!" -ForegroundColor Gray
Write-Host "======================================================================" -ForegroundColor Cyan
