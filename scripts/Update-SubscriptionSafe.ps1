# Update-SubscriptionSafe.ps1 - Leak-free Clash subscription updater (strictly via whitelisted hotspot proxy)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '            安全更新 Clash 订阅（严禁走校园网）              ' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan

$config = Get-DualNetConfig
$clashInfo = Get-ClashRuntimeInfo -Config $config
$adapters = Get-DualNetAdapters -Config $config
$wifi = $adapters.Wifi

if ($null -eq $wifi -or $wifi.Status -ne 'Up' -or [string]::IsNullOrWhiteSpace($wifi.ValidIPv4)) {
    Write-DualNetLog -Message '拒绝更新：内置 Wi-Fi 未连接或无有效热点 IP，禁止在无热点环境下更新订阅！' -Level 'ERROR'
    exit 1
}

$wlan = Get-WlanConnectionState -TargetInterfaceName $wifi.Name
if (-not $wlan.Connected -or -not (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $config.allowedSsids)) {
    Write-DualNetLog -Message ("拒绝更新：当前 Wi-Fi [{0}] 不在手机热点白名单内！" -f $(if ($wlan.SSID) { $wlan.SSID } else { '<未连接>' })) -Level 'ERROR'
    exit 1
}

# Verify Clash runtime config has interface-name bound to Wi-Fi before sending subscription request through proxy
if (Test-Path -LiteralPath $clashInfo.ClashRuntimeYaml) {
    $rtContent = [System.IO.File]::ReadAllText($clashInfo.ClashRuntimeYaml, [System.Text.Encoding]::UTF8)
    if ($rtContent -notmatch [regex]::Escape("interface-name: $($wifi.Name)") -and $rtContent -notmatch [regex]::Escape("interface-name: `"$($wifi.Name)`"")) {
        Write-DualNetLog -Message "拒绝更新：检测到当前生效的 clash-verge.yaml 尚未将代理节点绑定到 $($wifi.Name)！请先运行 1-启动双网分流与守护.cmd 并重载 Clash。" -Level 'ERROR'
        exit 1
    }
}

$profile = Get-ActiveProfileInfo -ProfilesYamlPath $clashInfo.ProfilesYaml
if ($null -eq $profile -or [string]::IsNullOrWhiteSpace($profile.Url) -or [string]::IsNullOrWhiteSpace($profile.File)) {
    Write-DualNetLog -Message '未在 profiles.yaml 中找到当前活动的远程订阅链接。' -Level 'ERROR'
    exit 1
}

$proxyAddr = "http://127.0.0.1:$($clashInfo.MixedPort)"
Write-DualNetLog -Message ("白名单校验通过 [{0} | {1}]，即将强制经由本机热点代理 {2} 拉取订阅 [{3}]（域名: {4}）..." -f $wlan.SSID, $wifi.ValidIPv4, $proxyAddr, $profile.Name, $profile.UrlHost) -Level 'INFO'

$targetFile = Join-Path (Join-Path $clashInfo.ClashDataDir 'profiles') $profile.File
$tmpFile = Join-Path ([System.IO.Path]::GetTempPath()) ("dualnet_sub_" + [guid]::NewGuid().ToString('N') + ".yaml")

try {
    $curlArgs = @(
        '-fsSL',
        '--max-time', '25',
        '-x', $proxyAddr,
        '-A', 'clash-verge/v2.0',
        '-o', $tmpFile,
        $profile.Url
    )
    & curl.exe @curlArgs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmpFile)) {
        Write-DualNetLog -Message '通过热点代理拉取订阅失败（可能当前代理未连通或处于阻断态）。未改动现有订阅文件。' -Level 'ERROR'
        exit 1
    }

    $downloaded = [System.IO.File]::ReadAllText($tmpFile, [System.Text.Encoding]::UTF8)
    if ($downloaded.Length -lt 200 -or ($downloaded -notmatch '(?m)^proxies:')) {
        Write-DualNetLog -Message '下载的内容不是有效的 Clash 订阅 YAML（缺少 proxies 段），已放弃覆盖！' -Level 'ERROR'
        exit 1
    }

    # Backup previous subscription before atomic replace
    Ensure-ToolDirectories
    $subBackup = Join-Path $script:BackupRoot ("sub_{0}_{1}.yaml" -f $profile.Name, (Get-Date).ToString('yyyyMMdd_HHmmss'))
    if (Test-Path -LiteralPath $targetFile) {
        Copy-Item -LiteralPath $targetFile -Destination $subBackup -Force
    }

    Copy-Item -LiteralPath $tmpFile -Destination $targetFile -Force
    Write-DualNetLog -Message ("订阅 [{0}] 已通过热点代理安全更新！旧订阅已备份至: {1}" -f $profile.Name, $subBackup) -Level 'OK'
    Write-Host '  下一步: 请在 Clash Verge Rev 中点击一次【重新加载/切换一下再切回】，以应用最新节点并重新运行全局扩展脚本。' -ForegroundColor Cyan
} finally {
    Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
}
