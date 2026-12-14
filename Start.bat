@echo off
setlocal
title Win11 Tweaker
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "APP=%~dp0app\Tweaker.ps1"

rem -- elevate via PowerShell RunAs (no VBScript)
net session >nul 2>&1
if %errorlevel% neq 0 (
    "%PS%" -NoProfile -Command "Start-Process -FilePath $env:PS -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ' + [char]34 + $env:APP + [char]34) -Verb RunAs"
    exit /b
)
start "" "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%APP%"
