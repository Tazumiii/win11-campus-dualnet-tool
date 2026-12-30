@echo off
chcp 65001 >nul
title 双网分流防泄漏四项自检
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Test-LeakAudit.ps1" %*
echo.
pause
