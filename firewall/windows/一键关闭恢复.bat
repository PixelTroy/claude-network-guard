@echo off
setlocal
chcp 65001 >nul
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges ^(UAC^)...
    set "TARGET_BAT=%~f0"
    powershell.exe -NoProfile -Command "Start-Process -FilePath $env:TARGET_BAT -Verb RunAs"
    exit /b
)
set "TARGET_PS1=%~dp0scripts\disable_antidirect.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TARGET_PS1%"
echo.
pause
