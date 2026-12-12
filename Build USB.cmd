@echo off
rem Opens the window for building the Open PC Setup USB drive on Windows. The same steps can be run from PowerShell with build\make-usb.ps1.
rem conhost keeps the PowerShell window hidden: Windows Terminal leaves a blank one open.
start "" conhost.exe powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0build\make-usb-gui.ps1"