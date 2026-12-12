@echo off
rem Starts setup on this PC (for a PC that already has Windows). Asks for admin rights.
rem conhost keeps the PowerShell window hidden: Windows Terminal leaves a blank one open.
start "" conhost.exe powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0PCSetup\Start-PCSetup.ps1"