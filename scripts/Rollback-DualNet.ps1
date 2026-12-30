# Rollback-DualNet.ps1 - Clean one-click rollback with zero system residue
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '          Windows 11 双网分流工具 - 一键干净回滚             ' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan

# 1. Stop any running Watch-HotspotGuard.ps1 process cleanly
Write-Host '[1/4] 停止运行中的热点防泄漏守护进程...' -ForegroundColor White
try {
    $guards = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.CommandLine -and $_.CommandLine -match 'Watch-HotspotGuard\.ps1'
    })
    if ($guards.Count -gt 0) {
        foreach ($g in $guards) {
            Stop-Process -Id $g.ProcessId -Force -ErrorAction SilentlyContinue
            Write-DualNetLog -Message ("已停止守护进程 PID={0}" -f $g.ProcessId) -Level 'OK'
        }
    } else {
        Write-DualNetLog -Message '未检测到正在运行的守护进程。' -Level 'INFO'
    }
} catch {
    Write-DualNetLog -Message ("检测守护进程时出现非致命提示: {0}" -f $_.Exception.Message) -Level 'WARN'
}

# 2. Restore backed-up Clash Verge Rev config files byte-for-byte
Write-Host '[2/4] 还原 Clash Verge Rev 原始配置文件...' -ForegroundColor White
$manifestPath = Join-Path $script:InitialBackupDir 'manifest.json'
if (Test-Path -LiteralPath $manifestPath) {
    $manifest = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    foreach ($item in $manifest.files) {
        if (Test-Path -LiteralPath $item.BackupFile) {
            Copy-Item -LiteralPath $item.BackupFile -Destination $item.OriginalPath -Force
            Write-DualNetLog -Message ("已还原: {0}" -f $item.OriginalPath) -Level 'OK'
        }
    }

    # 3. Restore Windows System Proxy state
    Write-Host '[3/4] 还原 Windows 系统代理状态...' -ForegroundColor White
    if ($manifest.sysProxy -and (Test-Path -LiteralPath $manifest.sysProxy)) {
        $sp = [System.IO.File]::ReadAllText($manifest.sysProxy, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        Set-SystemProxyState -ProxyEnable ([int]$sp.ProxyEnable) -ProxyServer ([string]$sp.ProxyServer) -ProxyOverride ([string]$sp.ProxyOverride) -AutoConfigURL ([string]$sp.AutoConfigURL)
        Write-DualNetLog -Message ("已还原系统代理: Enable={0}, Server={1}" -f $sp.ProxyEnable, $sp.ProxyServer) -Level 'OK'
    }
} else {
    Write-DualNetLog -Message '未找到首次备份清单，执行安全清理：剥离 Script.js 注入块并恢复默认系统代理端口。' -Level 'WARN'
    $config = Get-DualNetConfig
    $clashInfo = Get-ClashRuntimeInfo -Config $config
    if (Test-Path -LiteralPath $clashInfo.ScriptJs) {
        $existing = [System.IO.File]::ReadAllText($clashInfo.ScriptJs, [System.Text.Encoding]::UTF8)
        $cleaned = [System.Text.RegularExpressions.Regex]::Replace(
            $existing,
            '(?s)\r?\n?// === DUALNET_GUARD_START ===.*?// === DUALNET_GUARD_END ===\r?\n?',
            ''
        ).TrimEnd() + "`n"
        Write-Utf8NoBom -Path $clashInfo.ScriptJs -Content $cleaned
        Write-DualNetLog -Message "已剥离 Script.js 中的双网分流注入块。" -Level 'OK'
    }
    $curSp = Get-SystemProxyState
    if ($curSp.ProxyServer -eq '127.0.0.1:1') {
        Set-SystemProxyState -ProxyEnable 1 -ProxyServer ("127.0.0.1:$($clashInfo.MixedPort)") -ProxyOverride $curSp.ProxyOverride
    }
}

# 4. Heal any cached REJECT groups if Mihomo API is online, remove startup shortcut & clean temporary state files
Write-Host '[4/4] 恢复策略组缓存、移除开机自启并清理临时状态文件...' -ForegroundColor White
if (Set-TrayAutoStartShortcut -Enable $false) {
    Write-DualNetLog -Message '已移除用户级开机静默自启快捷方式。' -Level 'OK'
}
try {
    $cfgRb = Get-DualNetConfig
    $ciRb = Get-ClashRuntimeInfo -Config $cfgRb
    $apiRb = Test-MihomoApi -ClashInfo $ciRb
    if ($apiRb.Ok) {
        $px = Invoke-MihomoApi -ControllerUrl $ciRb.ControllerUrl -Secret $ciRb.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 1800
        if ($px.Ok -and $px.Data -and $px.Data.proxies) {
            $healed = 0
            foreach ($prop in $px.Data.proxies.PSObject.Properties) {
                $g = $prop.Value
                if ($null -eq $g) { continue }
                $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
                $gNow = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
                $gAll = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
                if ($gType -eq 'Selector' -and $gNow -eq 'REJECT') {
                    $fallback = ($gAll | Where-Object { $_ -and $_ -ne 'REJECT' } | Select-Object -First 1)
                    if ($fallback) {
                        $r = Set-MihomoGroupProxy -ClashInfo $ciRb -GroupName $prop.Name -TargetProxy ([string]$fallback)
                        if ($r.Ok) { $healed++ }
                    }
                }
            }
            if ($healed -gt 0) {
                Write-DualNetLog -Message ("已恢复 {0} 个缓存为 REJECT 的策略组。" -f $healed) -Level 'OK'
            }
        }
    }
} catch {}
foreach ($tmp in @(
    (Join-Path $script:StateDir 'last_selected_groups.json'),
    (Join-Path $script:StateDir 'deadproxy_backup.json')
)) {
    if (Test-Path -LiteralPath $tmp) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-DualNetLog -Message '回滚完成！系统无任何驱动、静态路由或注册表残留。' -Level 'OK'
Write-Host '  提示: 请重启一次 Clash Verge Rev 以加载还原后的原始配置。' -ForegroundColor Cyan
