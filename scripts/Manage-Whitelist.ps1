# Manage-Whitelist.ps1 - Interactive SSID Whitelist Manager (hot-reloaded by Watch-HotspotGuard)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

while ($true) {
    $config = Get-DualNetConfig
    $adapters = Get-DualNetAdapters -Config $config
    $wifiName = if ($adapters.Wifi) { $adapters.Wifi.Name } else { 'WLAN' }
    $wlan = Get-WlanConnectionState -TargetInterfaceName $wifiName

    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '               热点 SSID 白名单管理工具                      ' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host ("  当前连接的 Wi-Fi : {0} (Connected={1})" -f $(if ($wlan.SSID) { $wlan.SSID } else { '<未连接>' }), $wlan.Connected)
    Write-Host ("  自动恢复代理开关 : {0}" -f $config.autoRecoverOnWhitelist)
    Write-Host '  当前白名单列表   :' -ForegroundColor White
    if ($config.allowedSsids.Count -eq 0) {
        Write-Host '    (空)' -ForegroundColor Yellow
    } else {
        for ($i = 0; $i -lt $config.allowedSsids.Count; $i++) {
            Write-Host ("    [{0}] {1}" -f ($i + 1), $config.allowedSsids[$i]) -ForegroundColor Green
        }
    }

    Write-Host ''
    Write-Host '  请选择操作:' -ForegroundColor White
    Write-Host '    1. 将【当前已连接的 Wi-Fi】一键加入白名单'
    Write-Host '    2. 手动输入新的热点 SSID（支持英文逗号分隔多个）'
    Write-Host '    3. 删除白名单中的某个 SSID'
    Write-Host '    4. 切换“重连白名单热点后自动恢复代理”开关'
    Write-Host '    0. 退出'
    $choice = Read-Host '请输入编号'

    switch ($choice.Trim()) {
        '1' {
            if (-not $wlan.Connected -or [string]::IsNullOrWhiteSpace($wlan.SSID)) {
                Write-Host '  [提示] 当前未连接任何 Wi-Fi，无法添加。' -ForegroundColor Yellow
            } elseif (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $config.allowedSsids) {
                Write-Host ("  [提示] '{0}' 已在白名单中，无需重复添加。" -f $wlan.SSID) -ForegroundColor Cyan
            } else {
                $list = @($config.allowedSsids) + @($wlan.SSID)
                $config.allowedSsids = $list
                Save-DualNetConfig -Config $config
                Write-DualNetLog -Message ("已将当前 Wi-Fi '{0}' 加入白名单（守护进程将自动热加载）。" -f $wlan.SSID) -Level 'OK'
            }
        }
        '2' {
            $inputStr = Read-Host '请输入热点名称（多个用英文逗号隔开，严格区分大小写）'
            $parts = @($inputStr -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
            if ($parts.Count -eq 0) {
                Write-Host '  [提示] 未输入有效名称。' -ForegroundColor Yellow
            } else {
                $list = @($config.allowedSsids) + $parts
                $config.allowedSsids = @($list | Select-Object -Unique)
                Save-DualNetConfig -Config $config
                Write-DualNetLog -Message ("已添加 SSID: [{0}]（守护进程将自动热加载）。" -f ($parts -join ', ')) -Level 'OK'
            }
        }
        '3' {
            if ($config.allowedSsids.Count -eq 0) {
                Write-Host '  [提示] 白名单为空。' -ForegroundColor Yellow
                continue
            }
            $idxStr = Read-Host '请输入要删除的序号'
            $idx = 0
            if ([int]::TryParse($idxStr, [ref]$idx) -and $idx -ge 1 -and $idx -le $config.allowedSsids.Count) {
                $removed = $config.allowedSsids[$idx - 1]
                $newList = @()
                for ($i = 0; $i -lt $config.allowedSsids.Count; $i++) {
                    if ($i -ne ($idx - 1)) { $newList += $config.allowedSsids[$i] }
                }
                $config.allowedSsids = $newList
                Save-DualNetConfig -Config $config
                Write-DualNetLog -Message ("已从白名单移除: '{0}'" -f $removed) -Level 'OK'
            } else {
                Write-Host '  [提示] 无效序号。' -ForegroundColor Yellow
            }
        }
        '4' {
            $config.autoRecoverOnWhitelist = -not [bool]$config.autoRecoverOnWhitelist
            Save-DualNetConfig -Config $config
            Write-DualNetLog -Message ("autoRecoverOnWhitelist 已切换为: {0}" -f $config.autoRecoverOnWhitelist) -Level 'OK'
        }
        '0' {
            break
        }
        default {
            Write-Host '  [提示] 请输入 0-4。' -ForegroundColor Yellow
        }
    }
    if ($choice.Trim() -eq '0') { break }
}
