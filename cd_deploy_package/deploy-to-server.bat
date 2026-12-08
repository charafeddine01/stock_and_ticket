@echo off
title SOLVIS - Deploy to Server (192.165.1.180) [PowerShell 7 Launcher]
cd /d "%~dp0"

echo ======================================================================
echo    SOLVIS - Stage 2: Offline Windows PC to Server Deployment
echo    Target Server: 192.165.1.180
echo ======================================================================
echo.

set "PS_EXE="

where pwsh.exe >nul 2>&1
if not errorlevel 1 set "PS_EXE=pwsh.exe"
if defined PS_EXE goto :FOUND_PS

if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "PS_EXE=%ProgramFiles%\PowerShell\7\pwsh.exe"
if defined PS_EXE goto :FOUND_PS

if exist "C:\Program Files\PowerShell\7\pwsh.exe" set "PS_EXE=C:\Program Files\PowerShell\7\pwsh.exe"
if defined PS_EXE goto :FOUND_PS

set "PS_EXE=powershell.exe"

:FOUND_PS
if "%PS_EXE%"=="powershell.exe" goto :USE_WIN_PS
echo [OK] Using PowerShell 7 engine: %PS_EXE%
goto :RUN_PS

:USE_WIN_PS
echo [INFO] Using Windows PowerShell...

:RUN_PS
echo.
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy-to-server.ps1" %*

echo.
echo ======================================================================
echo Finished. Press any key to close this window...
pause >nul
