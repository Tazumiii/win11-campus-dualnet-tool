@echo off
chcp 65001 >nul
title 安装桌面快捷方式与开机静默自启
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$root = (Resolve-Path '%~dp0').Path.TrimEnd('\'); $vbs = Join-Path $root '启动双网分流助手.vbs'; $ico = Join-Path (Join-Path $root 'assets') 'desktop.ico'; $iconLoc = if (Test-Path -LiteralPath $ico) { \"$ico,0\" } else { \"$env:SystemRoot\System32\imageres.dll,102\" }; $wsh = New-Object -ComObject WScript.Shell; $desk = Join-Path ([Environment]::GetFolderPath('Desktop')) '双网分流防泄漏助手.lnk'; $s1 = $wsh.CreateShortcut($desk); $s1.TargetPath = \"$env:SystemRoot\System32\wscript.exe\"; $s1.Arguments = '\"' + $vbs + '\"'; $s1.WorkingDirectory = $root; $s1.IconLocation = $iconLoc; $s1.Save(); $start = Join-Path ([Environment]::GetFolderPath('Startup')) '双网分流防泄漏助手.lnk'; $s2 = $wsh.CreateShortcut($start); $s2.TargetPath = \"$env:SystemRoot\System32\wscript.exe\"; $s2.Arguments = '\"' + $vbs + '\" -Minimized'; $s2.WorkingDirectory = $root; $s2.IconLocation = $iconLoc; $s2.Save(); Write-Host '[OK] 已创建极其猫桌面快捷方式与开机静默托盘自启快捷方式！' -ForegroundColor Green"
echo.
pause
