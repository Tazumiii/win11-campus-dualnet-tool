@echo off
chcp 65001 >nul
title 双网分流同步与热点防泄漏守护
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Start-DualNet.ps1" %*
echo.
pause
