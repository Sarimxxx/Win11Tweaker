@echo off
setlocal
title Win11 Tweaker
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "APP=%~dp0app\Tweaker.ps1"
set "SELF=%~f0"

rem -- You chose to run this file. Clear the "downloaded from the internet" mark from this launcher
rem -- only, so Windows stops asking about an unknown publisher on every start. Scripts run with
rem -- -ExecutionPolicy Bypass and keep their mark. Nothing else in the folder is touched.
set "UNBLOCK=Unblock-File -LiteralPath $env:SELF -ErrorAction SilentlyContinue"

rem -- elevate via PowerShell RunAs (no VBScript)
net session >nul 2>&1
if %errorlevel% neq 0 (
    "%PS%" -NoProfile -Command "%UNBLOCK%; Start-Process -FilePath $env:PS -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ' + [char]34 + $env:APP + [char]34) -Verb RunAs"
    exit /b
)
"%PS%" -NoProfile -Command "%UNBLOCK%"
start "" "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%APP%"
