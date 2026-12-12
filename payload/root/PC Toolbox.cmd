@echo off
rem Opens the PC Toolbox: PC and setup information, tests, build sheet, logs. Asks for admin rights.
rem conhost keeps the PowerShell window hidden: Windows Terminal leaves a blank one open.
start "" conhost.exe powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0PCSetup\Toolbox.ps1"