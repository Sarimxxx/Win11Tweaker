@echo off
setlocal
title Win11 Tweaker
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "APP=%~dp0app\Tweaker.ps1"
set "ROOT=%~dp0"

rem -- You chose to run the app. Clear the "downloaded from the internet" mark from its own
rem -- launcher and scripts so Windows stops asking about an unknown publisher on every start.
set "UNBLOCK=foreach ($d in @($env:ROOT, (Join-Path $env:ROOT 'app'), (Join-Path $env:ROOT 'app\lang'))) { Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.bat','.ps1','.xaml' } | Unblock-File -ErrorAction SilentlyContinue }"

rem -- elevate via PowerShell RunAs (no VBScript)
net session >nul 2>&1
if %errorlevel% neq 0 (
    "%PS%" -NoProfile -Command "%UNBLOCK%; Start-Process -FilePath $env:PS -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ' + [char]34 + $env:APP + [char]34) -Verb RunAs"
    exit /b
)
"%PS%" -NoProfile -Command "%UNBLOCK%"
start "" "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%APP%"
