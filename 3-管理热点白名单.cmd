@echo off
chcp 65001 >nul
title 热点 SSID 白名单管理
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Manage-Whitelist.ps1" %*
echo.
pause
