@echo off
chcp 65001 >nul
title 安全更新 Clash 订阅（仅走热点代理）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Update-SubscriptionSafe.ps1" %*
echo.
pause
