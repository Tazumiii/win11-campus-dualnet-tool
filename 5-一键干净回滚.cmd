@echo off
chcp 65001 >nul
title 一键干净回滚（无残留还原）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Rollback-DualNet.ps1" %*
echo.
pause
