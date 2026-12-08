@echo off
title SOLVIS - Create Offline CD Deployment Package
cd /d "%~dp0"

echo ======================================================================
echo    SOLVIS - Stage 1: Build & Create CD Deployment Package
echo    Target Server: 192.165.1.180
echo ======================================================================
echo.

set "PS_CMD="

where pwsh.exe >nul 2>&1
if not errorlevel 1 set "PS_CMD=pwsh.exe"
if defined PS_CMD goto :FOUND_PS

if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "PS_CMD=%ProgramFiles%\PowerShell\7\pwsh.exe"
if defined PS_CMD goto :FOUND_PS

if exist "C:\Program Files\PowerShell\7\pwsh.exe" set "PS_CMD=C:\Program Files\PowerShell\7\pwsh.exe"
if defined PS_CMD goto :FOUND_PS

set "PS_CMD=powershell.exe"

:FOUND_PS
echo Starting package build for CD using %PS_CMD%...
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0create-cd-deploy-package.ps1" %*

echo.
pause
