# Test-LeakAudit.ps1 - One-click 4-Part Anti-Leak Self-Audit Script
param(
    [switch]$SkipDrill
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

function Invoke-CurlText {
    param(
        [string[]]$CurlArgs,
        [int]$TimeoutSec = 8
    )
    $allArgs = @('-sS', '--max-time', "$TimeoutSec") + $CurlArgs
    $out = & curl.exe @allArgs 2>&1
    return [PSCustomObject]@{
        Ok     = ($LASTEXITCODE -eq 0)
        Output = ($out -join "`n").Trim()
    }
}

Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '       Windows 11 双网分流与防泄漏一键自检（四项核验）       ' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan

$config = Get-DualNetConfig
$clashInfo = Get-ClashRuntimeInfo -Config $config
$adapters = Get-DualNetAdapters -Config $config
$wifi = $adapters.Wifi
$campus = $adapters.Campus
$wlan = if ($wifi) { Get-WlanConnectionState -TargetInterfaceName $wifi.Name } else { $null }

$passCount = 0
$warnCount = 0
$failCount = 0

function Report-Check {
    param([string]$Status, [string]$Title, [string]$Detail)
    switch ($Status) {
        'PASS' { $script:passCount++; Write-Host ("  [PASS] {0} -> {1}" -f $Title, $Detail) -ForegroundColor Green }
        'WARN' { $script:warnCount++; Write-Host ("  [WARN] {0} -> {1}" -f $Title, $Detail) -ForegroundColor Yellow }
        'FAIL' { $script:failCount++; Write-Host ("  [FAIL] {0} -> {1}" -f $Title, $Detail) -ForegroundColor Red }
    }
}

# --- 0. Static & Topology Audit ---
Write-Host ''
Write-Host '[0/4] 静态配置、跃点数与防泄漏基线核查:' -ForegroundColor White

if ($wifi -and $wlan -and $wlan.Connected -and (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $config.allowedSsids)) {
    Report-Check 'PASS' '内置 Wi-Fi 热点白名单' ("$($wifi.Name) | SSID=$($wlan.SSID) | IP=$($wifi.ValidIPv4) | Metric=$($wifi.InterfaceMetric)")
} else {
    Report-Check 'FAIL' '内置 Wi-Fi 热点白名单' ("未连接或非白名单 SSID: $(if ($wlan) { $wlan.SSID } else { '无' })")
}

if ($campus -and $campus.Status -eq 'Up' -and $campus.ValidIPv4) {
    if ($wifi -and $campus.InterfaceMetric -lt $wifi.InterfaceMetric) {
        Report-Check 'PASS' 'USB 有线校园网与跃点数' ("$($campus.Name) | IP=$($campus.ValidIPv4) | Metric=$($campus.InterfaceMetric) < Wi-Fi($($wifi.InterfaceMetric))")
    } else {
        Report-Check 'WARN' 'USB 有线跃点数异常' ("有线 Metric=$($campus.InterfaceMetric), Wi-Fi Metric=$($wifi.InterfaceMetric)")
    }
} else {
    Report-Check 'WARN' 'USB 有线校园网状态' ("当前未插网线或未获取 IP ($(if ($campus) { "$($campus.Name)=$($campus.Status)" } else { '未检测到' }))")
}

$wantSafeTun = (-not [bool]$config.disableTunMode)
if ($wantSafeTun) {
    if ($adapters.MetaTun -and $adapters.MetaTun.Status -eq 'Up') {
        $hasExclude = (Test-Path -LiteralPath $clashInfo.ClashRuntimeYaml) -and ((Get-Content -LiteralPath $clashInfo.ClashRuntimeYaml -Encoding UTF8) -match 'route-exclude-address')
        if ($hasExclude) {
            Report-Check 'PASS' '安全防泄漏 TUN 模式' 'Meta Tunnel 已开启，且已配置 route-exclude-address 排除内网/校内/虚拟机网段'
        } else {
            Report-Check 'WARN' '安全防泄漏 TUN 模式' 'Meta Tunnel 已开启，但尚未检测到 route-exclude-address（请重启 Clash 生效）'
        }
    } else {
        Report-Check 'WARN' '安全防泄漏 TUN 模式' '配置已启用安全 TUN，但 Meta Tunnel 尚未启动（请重启 Clash Verge Rev 生效）'
    }
} else {
    if ($adapters.MetaTun -and $adapters.MetaTun.Status -eq 'Up') {
        Report-Check 'WARN' 'TUN 虚拟网卡状态' '检测到 Meta Tunnel 仍处于开启状态（请重启 Clash Verge Rev 使其按方案 A 关闭）'
    } else {
        Report-Check 'PASS' 'TUN 虚拟网卡状态' '已关闭（符合方案 A 纯系统代理零侵入架构）'
    }
}

$activeProfile = Get-ActiveProfileInfo -ProfilesYamlPath $clashInfo.ProfilesYaml
if ($activeProfile -and $activeProfile.AllowAutoUpdate -eq $false) {
    Report-Check 'PASS' '订阅后台自动更新保护' ("订阅 '$($activeProfile.Name)' 已关闭自动更新")
} else {
    Report-Check 'WARN' '订阅后台自动更新保护' '订阅自动更新未关闭，存在校园网静默直连风险'
}

if (Test-Path -LiteralPath $clashInfo.ClashRuntimeYaml) {
    $rtLines = Get-Content -LiteralPath $clashInfo.ClashRuntimeYaml -Encoding UTF8
    $inProxies = $false
    $inDns = $false
    $inProxyDns = $false
    $totalNodes = 0
    $boundNodes = 0
    $unboundSample = @()
    $curName = ''
    $curType = ''
    $curIface = ''
    $proxyDnsTotal = 0
    $proxyDnsBound = 0
    $hasCampusDirect = $false

    function Flush-ProxyNode {
        if ($script:curName -eq '') { return }
        if ($script:curName -eq '🔌 有线校园网直连') {
            $script:hasCampusDirect = $true
            return
        }
        if ($script:curType -in @('direct', 'reject', 'reject-drop', 'pass')) { return }
        $script:totalNodes++
        if ($wifi -and $script:curIface -eq $wifi.Name) {
            $script:boundNodes++
        } elseif ($script:unboundSample.Count -lt 3) {
            $script:unboundSample += $script:curName
        }
    }

    foreach ($l in $rtLines) {
        if ($l -match '^dns:') { $inDns = $true; $inProxies = $false; continue }
        if ($l -match '^proxies:') { $inProxies = $true; $inDns = $false; $inProxyDns = $false; continue }
        if ($l -match '^[a-zA-Z0-9_-]+:') {
            if ($inProxies) { Flush-ProxyNode; $curName = ''; $curType = ''; $curIface = '' }
            $inProxies = $false; $inDns = $false; $inProxyDns = $false; continue
        }

        if ($inDns) {
            if ($l -match '^\s+proxy-server-nameserver:') { $inProxyDns = $true; continue }
            if ($l -match '^\s+[a-zA-Z0-9_-]+:') { $inProxyDns = $false; continue }
            if ($inProxyDns -and $l -match '^\s*-\s*(.+)$') {
                $val = $matches[1].Trim().Trim("'").Trim('"')
                $proxyDnsTotal++
                if ($wifi -and $val -match ('#' + [regex]::Escape($wifi.Name) + '$')) {
                    $proxyDnsBound++
                }
            }
        }

        if ($inProxies) {
            if ($l -match '^-\s+([a-zA-Z0-9_-]+):\s*(.*)$') {
                Flush-ProxyNode
                $curName = ''
                $curType = ''
                $curIface = ''
                $k = $matches[1].Trim().ToLower()
                $v = $matches[2].Trim().Trim("'").Trim('"')
                if ($k -eq 'name') { $curName = $v }
                elseif ($k -eq 'type') { $curType = $v.ToLower() }
                elseif ($k -eq 'interface-name') { $curIface = $v }
            } elseif ($l -match '^\s+([a-zA-Z0-9_-]+):\s*(.*)$') {
                $k = $matches[1].Trim().ToLower()
                $v = $matches[2].Trim().Trim("'").Trim('"')
                if ($k -eq 'name') { $curName = $v }
                elseif ($k -eq 'type') { $curType = $v.ToLower() }
                elseif ($k -eq 'interface-name') { $curIface = $v }
            }
        }
    }
    if ($inProxies) { Flush-ProxyNode }

    if ($totalNodes -gt 0 -and $boundNodes -eq $totalNodes) {
        Report-Check 'PASS' '节点网卡硬绑定检查' ("$boundNodes / $totalNodes 个代理节点全部绑定 interface-name=$($wifi.Name)")
    } else {
        Report-Check 'FAIL' '节点网卡硬绑定检查' ("仅 $boundNodes / $totalNodes 绑定到 $($wifi.Name)；未绑定示例: $($unboundSample -join ', ')（请重启或重载 Clash Verge Rev）")
    }

    if ($proxyDnsTotal -gt 0 -and $proxyDnsBound -eq $proxyDnsTotal) {
        Report-Check 'PASS' '节点 DNS 防泄漏检查' ("$proxyDnsBound / $proxyDnsTotal 条 proxy-server-nameserver 全部绑定 #$($wifi.Name)")
    } else {
        Report-Check 'FAIL' '节点 DNS 防泄漏检查' ("仅 $proxyDnsBound / $proxyDnsTotal 条绑定 #$($wifi.Name)（存在节点域名 DNS 走校园网风险）")
    }

    if ($hasCampusDirect) {
        Report-Check 'PASS' '校园有线专用直连出站' '已注入 [🔌 有线校园网直连]'
    } else {
        Report-Check 'FAIL' '校园有线专用直连出站' 'clash-verge.yaml 中未检测到 [🔌 有线校园网直连]（请重载 Clash 配置）'
    }
}

$apiVer = Test-MihomoApi -ClashInfo $clashInfo
if ($apiVer.Ok) {
    Report-Check 'PASS' 'Mihomo 本地控制接口' ("$($clashInfo.ControllerUrl) 在线 | $($apiVer.Raw)")
} else {
    Report-Check 'WARN' 'Mihomo 本地控制接口' ("$($clashInfo.ControllerUrl) 暂不可达（重启 Clash Verge Rev 后生效）")
}

# --- 1. Direct Domestic Egress IP Check ---
Write-Host ''
Write-Host '[1/4] 国内直连出口 IP 验证（绕过代理直连系统默认路由）:' -ForegroundColor White
$directIp = ''
$directRes = Invoke-CurlText -CurlArgs @('--noproxy', '*', 'https://myip.ipip.net') -TimeoutSec 8
if (-not $directRes.Ok -or -not $directRes.Output) {
    $directRes = Invoke-CurlText -CurlArgs @('--noproxy', '*', 'https://ip.3322.net') -TimeoutSec 8
}
if ($directRes.Ok -and $directRes.Output) {
    $directIp = ($directRes.Output -replace '\r?\n', ' ')
    Report-Check 'PASS' '直连系统默认出口 IP' $directIp
} else {
    Report-Check 'WARN' '直连系统默认出口 IP' ('请求失败（如已插校园网线请确认已完成网页认证）: ' + $directRes.Output)
}

# Also check via Clash proxy for a CN site (should route to campus direct)
$clashCnRes = Invoke-CurlText -CurlArgs @('-x', "http://127.0.0.1:$($clashInfo.MixedPort)", 'https://myip.ipip.net') -TimeoutSec 8
if ($clashCnRes.Ok -and $clashCnRes.Output) {
    Report-Check 'PASS' '经 Clash 分流的国内出口 IP' ($clashCnRes.Output -replace '\r?\n', ' ')
} else {
    Report-Check 'WARN' '经 Clash 分流的国内出口 IP' ('探测失败: ' + $clashCnRes.Output)
}

# --- 2. Proxy Overseas Egress IP Check ---
Write-Host ''
Write-Host '[2/4] 代理出口 IP 验证（经 127.0.0.1:' -NoNewline -ForegroundColor White
Write-Host "$($clashInfo.MixedPort) 访问境外）:" -ForegroundColor White
$proxyRes = Invoke-CurlText -CurlArgs @('-x', "http://127.0.0.1:$($clashInfo.MixedPort)", 'https://api.ipify.org?format=json') -TimeoutSec 10
if (-not $proxyRes.Ok) {
    $proxyRes = Invoke-CurlText -CurlArgs @('-x', "http://127.0.0.1:$($clashInfo.MixedPort)", 'https://ifconfig.me/ip') -TimeoutSec 10
}
if ($proxyRes.Ok -and $proxyRes.Output) {
    Report-Check 'PASS' '代理节点出口 IP' ($proxyRes.Output -replace '\r?\n', ' ')
} else {
    Report-Check 'FAIL' '代理节点出口 IP' ('无法通过代理访问境外: ' + $proxyRes.Output)
}

# --- 3. Real-time Mihomo TCP Source IP Audit ---
Write-Host ''
Write-Host '[3/4] 实时核验 verge-mihomo 代理连接的本地源 IP（核心防泄漏证据）:' -ForegroundColor White
# Trigger one fresh overseas request so mihomo has an active proxy socket
[void](Invoke-CurlText -CurlArgs @('-x', "http://127.0.0.1:$($clashInfo.MixedPort)", 'https://www.google.com/generate_204') -TimeoutSec 8)

$mihomoProcs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'mihomo' })
if ($mihomoProcs.Count -eq 0) {
    Report-Check 'FAIL' 'verge-mihomo 进程检测' '未检测到 verge-mihomo 运行进程'
} else {
    $pids = @($mihomoProcs | ForEach-Object { $_.Id })
    $tcpConns = @(Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object {
        $_.OwningProcess -in $pids -and
        $_.State -in @('Established', 'SynSent') -and
        $_.RemoteAddress -notin @('127.0.0.1', '::1', '0.0.0.0', '::') -and
        $_.RemoteAddress -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)'
    })

    $wifiIps = if ($wifi) { @($wifi.IPv4Addresses) } else { @() }
    $campusIps = if ($campus) { @($campus.IPv4Addresses) } else { @() }

    $onWifi = @($tcpConns | Where-Object { $_.LocalAddress -in $wifiIps })
    $onCampus = @($tcpConns | Where-Object { $_.LocalAddress -in $campusIps })
    $onOther = @($tcpConns | Where-Object { $_.LocalAddress -notin $wifiIps -and $_.LocalAddress -notin $campusIps })

    Write-Host ("    Mihomo 活跃外网 TCP 连接统计: Wi-Fi源IP={0} 条 | 有线校园网源IP={1} 条 | 其他/IPv6={2} 条" -f $onWifi.Count, $onCampus.Count, $onOther.Count) -ForegroundColor Gray
    foreach ($c in ($onWifi | Select-Object -First 8)) {
        Write-Host ("      [Wi-Fi]  {0}:{1} -> {2}:{3} ({4})" -f $c.LocalAddress, $c.LocalPort, $c.RemoteAddress, $c.RemotePort, $c.State) -ForegroundColor DarkGreen
    }
    foreach ($c in ($onCampus | Select-Object -First 8)) {
        Write-Host ("      [有线]   {0}:{1} -> {2}:{3} ({4})" -f $c.LocalAddress, $c.LocalPort, $c.RemoteAddress, $c.RemotePort, $c.State) -ForegroundColor DarkCyan
    }

    if ($onWifi.Count -gt 0) {
        Report-Check 'PASS' '代理连接源 IP 归属' ("确认存在 $($onWifi.Count) 条 Mihomo 外连使用 Wi-Fi 热点源 IP ($($wifi.ValidIPv4))")
    } else {
        Report-Check 'WARN' '代理连接源 IP 归属' '当前瞬间未抓到 Wi-Fi 源 IP 的活跃 TCP 连接（可能使用 UDP/QUIC 或连接已复用关闭）'
    }

    # Cross-check with Mihomo /connections API to verify zero proxy chains on campus
    if ($apiVer.Ok) {
        $apiConns = Invoke-MihomoApi -ControllerUrl $clashInfo.ControllerUrl -Secret $clashInfo.Secret -Path '/connections' -Method 'GET' -TimeoutMs 2000
        $connList = Get-SafePropValue -Obj $apiConns.Data -PropName 'connections' -Default $null
        if ($apiConns.Ok -and $null -ne $connList) {
            $proxyChains = @($connList | Where-Object {
                $ch = @(Get-SafePropValue -Obj $_ -PropName 'chains' -Default @())
                ($ch -notcontains '🔌 有线校园网直连') -and ($ch -notcontains 'DIRECT') -and ($ch -notcontains 'REJECT')
            })
            $directChains = @($connList | Where-Object {
                $ch = @(Get-SafePropValue -Obj $_ -PropName 'chains' -Default @())
                ($ch -contains '🔌 有线校园网直连') -or ($ch -contains 'DIRECT')
            })
            Write-Host ("    Mihomo API 活跃会话明细: 代理会话={0} | 有线直连会话={1}" -f $proxyChains.Count, $directChains.Count) -ForegroundColor Gray
            if ($onCampus.Count -gt 0 -and $directChains.Count -eq 0 -and $proxyChains.Count -gt 0) {
                Report-Check 'FAIL' '校园网泄漏交叉核验' '检测到有线网卡源 IP 上存在外连且无直连会话，请立刻检查 Clash 是否已重载最新 Script.js！'
            } else {
                Report-Check 'PASS' '校园网泄漏交叉核验' '未发现代理流量经由有线校园网接口流出'
            }
        }
    }
}

# --- 4. Interactive Fail-Closed Hotspot Disconnect Drill ---
Write-Host ''
Write-Host '[4/4] 断热点 Fail-Closed 防泄漏演练:' -ForegroundColor White
if ($SkipDrill) {
    Write-Host '  已按参数跳过交互式演练（-SkipDrill）。' -ForegroundColor DarkGray
} else {
    $ans = Read-Host '  是否现在进行【关闭手机热点 -> 验证代理彻底阻断 -> 重连恢复】实弹演练? (Y/N)'
    if ($ans -match '^[Yy]$') {
        Write-Host '  步骤 A: 请确保【1-启动双网分流与守护.cmd】窗口正在运行，然后现在在手机上【暂时关闭个人热点】...' -ForegroundColor Yellow
        $deadline = (Get-Date).AddSeconds(45)
        $dropped = $false
        while ((Get-Date) -lt $deadline) {
            $wNow = Get-WlanConnectionState -TargetInterfaceName $wifi.Name
            if (-not $wNow.Connected -or -not (Test-SsidWhitelisted -Ssid $wNow.SSID -AllowedSsids $config.allowedSsids)) {
                $dropped = $true
                break
            }
            Write-Host '.' -NoNewline
            Start-Sleep -Milliseconds 1000
        }
        Write-Host ''
        if (-not $dropped) {
            Report-Check 'WARN' '断热点演练' '45 秒内未检测到热点断开，已跳过演练。'
        } else {
            Write-Host '  已检测到热点断开！等待 2 秒让 Fail-Closed 生效后发起境外探测...' -ForegroundColor Cyan
            Start-Sleep -Seconds 2
            $leakTest = Invoke-CurlText -CurlArgs @('-x', "http://127.0.0.1:$($clashInfo.MixedPort)", 'https://www.google.com/generate_204') -TimeoutSec 6
            if (-not $leakTest.Ok) {
                Report-Check 'PASS' '断热点 Fail-Closed 阻断演练' '热点断开后境外代理请求已彻底阻断（0 泄漏回落）！'
            } else {
                Report-Check 'FAIL' '断热点 Fail-Closed 阻断演练' '⚠️ 危险：热点断开后代理仍能连通，请立刻检查守护进程是否已运行且代理已绑定 WLAN！'
            }
            Write-Host '  步骤 B: 请重新打开手机热点并等待电脑连回白名单热点...' -ForegroundColor Yellow
            $rDeadline = (Get-Date).AddSeconds(60)
            while ((Get-Date) -lt $rDeadline) {
                $wBack = Get-WlanConnectionState -TargetInterfaceName $wifi.Name
                if ($wBack.Connected -and (Test-SsidWhitelisted -Ssid $wBack.SSID -AllowedSsids $config.allowedSsids)) {
                    Write-Host ("  已检测到重连至白名单热点: {0}，演练结束！" -f $wBack.SSID) -ForegroundColor Green
                    break
                }
                Start-Sleep -Milliseconds 1500
            }
        }
    } else {
        Write-Host '  已跳过实弹演练（随时可再运行 2-防泄漏自检.cmd 进行验证）。' -ForegroundColor DarkGray
    }
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host ("  自检汇总: PASS={0} | WARN={1} | FAIL={2}" -f $passCount, $warnCount, $failCount) -ForegroundColor $(if ($failCount -gt 0) { 'Red' } elseif ($warnCount -gt 0) { 'Yellow' } else { 'Green' })
Write-Host '============================================================' -ForegroundColor Cyan
if ($failCount -gt 0) { exit 2 }
