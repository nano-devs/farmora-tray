@echo off
rem Double-click this file, signed in as the cashier Windows account (not "Run as administrator").
rem Extra arguments are passed to Setup-ClientPC.ps1, e.g.  Setup-ClientPC.cmd -AppUrl https://farmora.customer.example
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-ClientPC.ps1" %*
pause
