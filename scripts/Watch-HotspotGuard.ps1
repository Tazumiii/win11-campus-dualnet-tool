# Watch-HotspotGuard.ps1 - Scheme A Fail-Closed Hotspot SSID Whitelist Watchdog
# Monitors built-in Wi-Fi SSID every ~1.5s; blocks ALL proxy traffic immediately on disconnect or non-whitelist Wi-Fi.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

$mutexName = 'Local\DualNetHotspotGuard_v1'
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$createdNew)
if (-not $createdNew) {
    Write-DualNetLog -Message '检测到已有另一个热点防泄漏守护进程正在运行，避免重复启动，本次退出。' -Level 'WARN'
    exit 0
}

$savedGroupsPath = Join-Path $script:StateDir 'last_selected_groups.json'
$deadProxyBackupPath = Join-Path $script:StateDir 'deadproxy_backup.json'

function Save-CurrentProxySelections {
    param($ClashInfo)
    $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 2000
    if (-not $res.Ok -or $null -eq $res.Data -or $null -eq $res.Data.proxies) {
        return $null
    }
    $map = [ordered]@{}
    foreach ($prop in $res.Data.proxies.PSObject.Properties) {
        $g = $prop.Value
        if ($null -eq $g) { continue }
        $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
        if ($gType -eq 'Selector') {
            $now = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
            $all = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
            if (($all -contains 'REJECT') -and ($now -notin @('DIRECT', '🔌 有线校园网直连'))) {
                $map[$prop.Name] = $now
            }
        }
    }
    if ($map.Count -gt 0 -and -not (Test-Path -LiteralPath $savedGroupsPath)) {
        Write-Utf8NoBom -Path $savedGroupsPath -Content ($map | ConvertTo-Json -Depth 4)
    }
    return $map
}

function Invoke-FailClosedBlock {
    param(
        $ClashInfo,
        $Config,
        [string]$Reason,
        [switch]$SilentReassert
    )
    $apiBlocked = $false
    $apiCheck = Test-MihomoApi -ClashInfo $ClashInfo
    if ($apiCheck.Ok) {
        if (-not $SilentReassert) {
            [void](Save-CurrentProxySelections -ClashInfo $ClashInfo)
        }
        $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 2000
        if ($res.Ok -and $res.Data -and $res.Data.proxies) {
            $switched = 0
            foreach ($prop in $res.Data.proxies.PSObject.Properties) {
                $g = $prop.Value
                if ($null -eq $g) { continue }
                $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
                $gAll = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
                $gNow = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
                if ($gType -eq 'Selector' -and ($gAll -contains 'REJECT') -and ($gNow -notin @('REJECT', 'DIRECT', '🔌 有线校园网直连'))) {
                    $r = Set-MihomoGroupProxy -ClashInfo $ClashInfo -GroupName $prop.Name -TargetProxy 'REJECT'
                    if ($r.Ok) { $switched++ }
                }
            }
            [void](Close-MihomoProxyConnectionsOnly -ClashInfo $ClashInfo)
            $apiBlocked = $true
            if (-not $SilentReassert) {
                Write-DualNetLog -Message ("已通过 Mihomo 控制接口触发 Fail-Closed: {0} 个代理组切为 REJECT 并掐断代理连接（国内有线直连保持畅通）。" -f $switched) -Level 'ALERT'
            }
        }
    }

    if (-not $apiBlocked) {
        # Fallback blackhole system proxy (keeps LAN/campus ProxyOverride intact, prevents browser/app fallback to campus)
        $curProxy = Get-SystemProxyState
        if ($curProxy.ProxyServer -ne '127.0.0.1:1') {
            if (-not (Test-Path -LiteralPath $deadProxyBackupPath)) {
                Write-Utf8NoBom -Path $deadProxyBackupPath -Content ($curProxy | ConvertTo-Json -Depth 3)
            }
            $override = $curProxy.ProxyOverride
            if ([string]::IsNullOrWhiteSpace($override)) {
                $override = 'localhost;127.*;192.168.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;*.local;*.edu.cn;<local>'
            }
            Set-SystemProxyState -ProxyEnable 1 -ProxyServer '127.0.0.1:1' -ProxyOverride $override
            if (-not $SilentReassert) {
                Write-DualNetLog -Message 'Mihomo 控制接口暂不可达，已启用兜底阻断：系统代理已重定向至黑洞端口 127.0.0.1:1（校内网/局域网仍直连）。' -Level 'ALERT'
            }
        }
    }

    if (-not $SilentReassert) {
        Write-Host ''
        Write-Host '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!' -ForegroundColor Red
        Write-Host ("  [FAIL-CLOSED 已触发阻断] 原因: $Reason") -ForegroundColor Red
        Write-Host '  所有代理流量已立即拦截，严禁回落至校园网！' -ForegroundColor Red
        Write-Host '  恢复方法: 重连白名单手机热点，或运行 3-管理热点白名单.cmd' -ForegroundColor Yellow
        Write-Host '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!' -ForegroundColor Red
        Write-Host ''
        Show-DualNetAlert -Title '双网防泄漏告警：代理已阻断' -Body ("原因: $Reason`n所有代理流量已切为 REJECT 阻断，避免泄漏至校园网。") -Severity 'Error' -EnableToast ([bool]$Config.toastAlerts) -EnableBeep ([bool]$Config.beepOnAlert)
    }
}

function Invoke-SafeRecover {
    param(
        $ClashInfo,
        $Config,
        [string]$Ssid
    )
    # 1. Restore dead-port fallback if it was used
    if (Test-Path -LiteralPath $deadProxyBackupPath) {
        try {
            $bak = [System.IO.File]::ReadAllText($deadProxyBackupPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            Set-SystemProxyState -ProxyEnable ([int]$bak.ProxyEnable) -ProxyServer ([string]$bak.ProxyServer) -ProxyOverride ([string]$bak.ProxyOverride)
            Remove-Item -LiteralPath $deadProxyBackupPath -Force -ErrorAction SilentlyContinue
            Write-DualNetLog -Message ("已解除黑洞端口兜底，恢复系统代理: {0}" -f $bak.ProxyServer) -Level 'OK'
        } catch {
            Write-DualNetLog -Message ("恢复系统代理备份失败: {0}" -f $_.Exception.Message) -Level 'WARN'
        }
    }

    # 2. Restore Mihomo selector groups
    if (Test-Path -LiteralPath $savedGroupsPath) {
        $apiCheck = Test-MihomoApi -ClashInfo $ClashInfo
        if ($apiCheck.Ok) {
            try {
                $saved = [System.IO.File]::ReadAllText($savedGroupsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                $restored = 0
                foreach ($prop in $saved.PSObject.Properties) {
                    $target = [string]$prop.Value
                    if ($target -and $target -ne 'REJECT') {
                        $r = Set-MihomoGroupProxy -ClashInfo $ClashInfo -GroupName $prop.Name -TargetProxy $target
                        if ($r.Ok) { $restored++ }
                    }
                }
                Remove-Item -LiteralPath $savedGroupsPath -Force -ErrorAction SilentlyContinue
                Write-DualNetLog -Message ("已恢复 {0} 个 Mihomo 策略组至断线前所选节点。" -f $restored) -Level 'OK'
            } catch {
                Write-DualNetLog -Message ("恢复策略组失败: {0}" -f $_.Exception.Message) -Level 'WARN'
            }
        }
    }

    Show-DualNetAlert -Title '双网防泄漏：热点已恢复' -Body ("已重新连接白名单热点 [$Ssid]，代理通道已安全恢复。") -Severity 'Info' -EnableToast ([bool]$Config.toastAlerts) -EnableBeep $false
}

try {
    $config = Get-DualNetConfig
    $configMtime = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
    $clashInfo = Get-ClashRuntimeInfo -Config $config

    Write-DualNetLog -Message ("热点防泄漏守护已启动 | 白名单 SSID: [{0}] | 轮询间隔: {1}ms | 按 Ctrl+C 停止" -f ($config.allowedSsids -join ', '), $config.pollIntervalMs) -Level 'OK'
    Write-Host '  提示: 可随时打开【3-管理热点白名单.cmd】动态增删热点名称，守护进程会在 1.5 秒内自动生效。' -ForegroundColor DarkGray

    $state = 'INIT'
    $safeStreak = 0
    $lastCampusStatus = ''
    $lastSsid = ''

    while ($true) {
        # Hot-reload config if edited via Manage-Whitelist.cmd
        try {
            $curMtime = (Get-Item -LiteralPath $script:ConfigPath).LastWriteTimeUtc
            if ($curMtime -ne $configMtime) {
                $config = Get-DualNetConfig
                $configMtime = $curMtime
                $clashInfo = Get-ClashRuntimeInfo -Config $config
                Write-DualNetLog -Message ("检测到配置更新，已热加载白名单 SSID: [{0}]" -f ($config.allowedSsids -join ', ')) -Level 'INFO'
            }
        } catch {}

        $adapters = Get-DualNetAdapters -Config $config
        $wifi = $adapters.Wifi
        $campus = $adapters.Campus
        $wifiName = if ($wifi) { $wifi.Name } else { 'WLAN' }
        $wlan = Get-WlanConnectionState -TargetInterfaceName $wifiName

        # Track campus adapter transitions & metric health
        $campusSig = if ($campus) { "$($campus.Name)|$($campus.Status)|$($campus.ValidIPv4)|$($campus.InterfaceMetric)" } else { 'NONE' }
        if ($campusSig -ne $lastCampusStatus) {
            if ($lastCampusStatus -ne '') {
                Write-DualNetLog -Message ("检测到有线网卡状态变化: {0}" -f $campusSig) -Level 'INFO'
                if ($campus -and $campus.Status -eq 'Up' -and $wifi -and $wifi.Status -eq 'Up' -and $campus.InterfaceMetric -ge $wifi.InterfaceMetric) {
                    Write-DualNetLog -Message ("⚠️ 有线跃点数({0}) >= 无线跃点数({1})，请检查系统路由优先级！" -f $campus.InterfaceMetric, $wifi.InterfaceMetric) -Level 'WARN'
                }
            }
            $lastCampusStatus = $campusSig
        }

        # Evaluate Fail-Closed condition
        $isSafe = $false
        $isNonWhitelistWifi = $false
        $reason = ''
        if ($null -eq $wifi -or $wifi.Status -ne 'Up') {
            $reason = "内置 Wi-Fi ($wifiName) 未开启或已断开"
        } elseif (-not $wlan.Connected) {
            $reason = "内置 Wi-Fi 未连接任何无线网络 (State=$($wlan.State))"
        } elseif (-not (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $config.allowedSsids)) {
            $isNonWhitelistWifi = $true
            $reason = "当前 Wi-Fi SSID [$($wlan.SSID)] 不在白名单 [$($config.allowedSsids -join ', ')] 内"
        } elseif ([string]::IsNullOrWhiteSpace($wifi.ValidIPv4)) {
            $reason = "热点 [$($wlan.SSID)] 尚未获取到有效 IPv4 地址 (仅 APIPA 或空)"
        } else {
            $isSafe = $true
        }

        if (-not $isSafe) {
            $safeStreak = 0
            if ($isNonWhitelistWifi -and ($null -eq $config.PSObject.Properties['autoDisconnectNonWhitelistWifi'] -or [bool]$config.autoDisconnectNonWhitelistWifi)) {
                try {
                    Disconnect-WlanSafe -InterfaceName $wifiName
                    Write-DualNetLog -Message ("安全断开非白名单 Wi-Fi [{0}]，彻底阻止后台测速/节点连接经非授权 Wi-Fi 流出（如需放行新热点，请用 3-管理热点白名单.cmd 选项2添加）。" -f $wlan.SSID) -Level 'ALERT'
                } catch {}
            }
            if ($state -ne 'BLOCKED') {
                $state = 'BLOCKED'
                $lastSsid = $wlan.SSID
                Invoke-FailClosedBlock -ClashInfo $clashInfo -Config $config -Reason $reason
            } else {
                # Periodically reassert REJECT in case user/group tried to switch while still unsafe
                Invoke-FailClosedBlock -ClashInfo $clashInfo -Config $config -Reason $reason -SilentReassert
            }
        } else {
            if ($state -eq 'BLOCKED') {
                $safeStreak++
                if ($safeStreak -ge 2) {
                    if ($config.autoRecoverOnWhitelist) {
                        Write-DualNetLog -Message ("白名单热点 [$($wlan.SSID)] 已稳定恢复 (IP=$($wifi.ValidIPv4))，正在恢复代理通道..." ) -Level 'OK'
                        Invoke-SafeRecover -ClashInfo $clashInfo -Config $config -Ssid $wlan.SSID
                        $state = 'SAFE'
                        $lastSsid = $wlan.SSID
                    } else {
                        Write-DualNetLog -Message ("白名单热点 [$($wlan.SSID)] 已重连，但 autoRecoverOnWhitelist=false，保持阻断态。" ) -Level 'WARN'
                    }
                }
            } elseif ($state -eq 'INIT' -or $lastSsid -ne $wlan.SSID) {
                $state = 'SAFE'
                $lastSsid = $wlan.SSID
                # Also recover any leftover blocked state from a previous crashed run
                if ((Test-Path -LiteralPath $savedGroupsPath) -or (Test-Path -LiteralPath $deadProxyBackupPath)) {
                    Invoke-SafeRecover -ClashInfo $clashInfo -Config $config -Ssid $wlan.SSID
                }
                Write-DualNetLog -Message ("状态正常 [SAFE] | 热点: $($wlan.SSID) ($($wifi.ValidIPv4)) | 校园有线: $(if ($campus) { "$($campus.Name)=$($campus.Status)" } else { '无' })") -Level 'OK'
            }
        }

        Start-Sleep -Milliseconds ([Math]::Max(500, [int]$config.pollIntervalMs))
    }
} finally {
    Write-DualNetLog -Message '热点防泄漏守护进程已停止。若当前处于阻断态，请运行 5-一键干净回滚.cmd 或重连热点后再次启动守护。' -Level 'WARN'
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
}
