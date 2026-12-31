# Start-DualNet.ps1 - Dynamic dual-network detection, safe Clash Verge Rev sync, and Fail-Closed watchdog launcher
param(
    [switch]$ApplyOnly,
    [switch]$ForceBindCampus,
    [switch]$NoWatch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

function Build-DualNetJsBlock {
    param(
        [Parameter(Mandatory = $true)][string]$WifiIface,
        [string]$CampusIface = '',
        [bool]$BindCampusDirect = $false,
        [bool]$EnableSafeTun = $false,
        [string[]]$CampusDnsServers = @(),
        [string[]]$ExtraCampusDomains = @(),
        [string[]]$SubscriptionDomains = @()
    )

    $cfgObj = [ordered]@{
        wifiIface           = $WifiIface
        campusIface         = $CampusIface
        bindCampusDirect    = $BindCampusDirect
        enableSafeTun       = $EnableSafeTun
        campusDnsServers    = @($CampusDnsServers | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        extraCampusDomains  = @($ExtraCampusDomains | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        subscriptionDomains = @($SubscriptionDomains | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    }
    $cfgJson = $cfgObj | ConvertTo-Json -Depth 5 -Compress

    $js = @"
// === DUALNET_GUARD_START ===
// Managed automatically by DualNet Guard (scripts/Start-DualNet.ps1)
// Do NOT edit between DUALNET_GUARD_START and DUALNET_GUARD_END manually.
(function () {
  const __origMain = typeof main === 'function' ? main : function (c) { return c; };
  const __DUALNET_CFG = $cfgJson;

  function __dualnetApply(config, profileName) {
    if (!config || typeof config !== 'object') return config;

    const WIFI_IFACE = __DUALNET_CFG.wifiIface || 'WLAN';
    const CAMPUS_IFACE = __DUALNET_CFG.campusIface || '';
    const BIND_CAMPUS = Boolean(__DUALNET_CFG.bindCampusDirect && CAMPUS_IFACE);
    const CAMPUS_DIRECT_NAME = '🔌 有线校园网直连';
    const WIFI_DIRECT_NAME = '📱 热点直连(仅订阅)';

    // 1. Ensure proxies array & bind every real proxy node strictly to built-in Wi-Fi
    if (!Array.isArray(config.proxies)) {
      config.proxies = [];
    }
    const cleanedProxies = config.proxies.filter(function (p) {
      return p && p.name !== CAMPUS_DIRECT_NAME && p.name !== WIFI_DIRECT_NAME;
    });

    for (let i = 0; i < cleanedProxies.length; i++) {
      const p = cleanedProxies[i];
      if (!p || typeof p !== 'object') continue;
      const pType = String(p.type || '').toLowerCase();
      if (pType === 'direct' || pType === 'reject' || pType === 'reject-drop' || pType === 'pass') {
        continue;
      }
      p['interface-name'] = WIFI_IFACE;
    }

    const campusDirectProxy = {
      name: CAMPUS_DIRECT_NAME,
      type: 'direct',
    };
    if (BIND_CAMPUS) {
      campusDirectProxy['interface-name'] = CAMPUS_IFACE;
    }

    const wifiDirectProxy = {
      name: WIFI_DIRECT_NAME,
      type: 'direct',
      'interface-name': WIFI_IFACE,
    };

    cleanedProxies.push(campusDirectProxy, wifiDirectProxy);
    config.proxies = cleanedProxies;

    // 2. Map DIRECT inside proxy-groups to CAMPUS_DIRECT_NAME & ensure every select group includes REJECT for Fail-Closed
    if (Array.isArray(config['proxy-groups'])) {
      for (let i = 0; i < config['proxy-groups'].length; i++) {
        const g = config['proxy-groups'][i];
        if (!g || typeof g !== 'object' || !Array.isArray(g.proxies)) continue;
        g.proxies = g.proxies.map(function (name) {
          return name === 'DIRECT' ? CAMPUS_DIRECT_NAME : name;
        });
        if (String(g.type || '').toLowerCase() === 'select') {
          if (g.proxies.indexOf('REJECT') === -1) {
            g.proxies.push('REJECT');
          }
        }
      }
    }

    // 3. Rewrite rules: campus/LAN/CN -> CAMPUS_DIRECT_NAME, airport/subscription domains -> WIFI_DIRECT_NAME
    const subDomains = Array.isArray(__DUALNET_CFG.subscriptionDomains) ? __DUALNET_CFG.subscriptionDomains : [];
    const extraCampus = Array.isArray(__DUALNET_CFG.extraCampusDomains) ? __DUALNET_CFG.extraCampusDomains : [];

    const campusPriorityRules = [
      'IP-CIDR,127.0.0.0/8,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,10.0.0.0/8,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,172.16.0.0/12,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,192.168.0.0/16,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,100.64.0.0/10,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,169.254.0.0/16,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR,224.0.0.0/4,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'IP-CIDR6,fe80::/10,' + CAMPUS_DIRECT_NAME + ',no-resolve',
      'DOMAIN-SUFFIX,local,' + CAMPUS_DIRECT_NAME,
      'DOMAIN-SUFFIX,lan,' + CAMPUS_DIRECT_NAME,
      'DOMAIN-SUFFIX,edu.cn,' + CAMPUS_DIRECT_NAME,
      'DOMAIN,www.msftconnecttest.com,' + CAMPUS_DIRECT_NAME,
      'DOMAIN,www.msftncsi.com,' + CAMPUS_DIRECT_NAME,
      'DOMAIN,captive.apple.com,' + CAMPUS_DIRECT_NAME,
    ];

    for (let i = 0; i < extraCampus.length; i++) {
      const d = String(extraCampus[i] || '').trim();
      if (d) {
        campusPriorityRules.push('DOMAIN-SUFFIX,' + d + ',' + CAMPUS_DIRECT_NAME);
      }
    }

    const subShieldRules = [];
    for (let i = 0; i < subDomains.length; i++) {
      const h = String(subDomains[i] || '').trim();
      if (h) {
        subShieldRules.push('DOMAIN-SUFFIX,' + h + ',' + WIFI_DIRECT_NAME);
      }
    }

    const uuidLikeDomainRe = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\./i;
    const subSet = new Set(subDomains.map(function (x) { return String(x || '').toLowerCase(); }));
    const existingRules = Array.isArray(config.rules) ? config.rules : [];
    const rewrittenRules = [];
    let cnGeositeInserted = false;

    for (let i = 0; i < existingRules.length; i++) {
      const raw = existingRules[i];
      if (typeof raw !== 'string') continue;
      const parts = raw.split(',');
      if (parts.length >= 3) {
        const ruleType = parts[0].trim().toUpperCase();
        const ruleVal = parts[1].trim();
        const target = parts[2].trim();
        // Insert domain-only GEOSITE,cn right before GEOIP,CN so domestic sites match & work even when hotspot is off!
        if (!cnGeositeInserted && ruleType === 'GEOIP' && ruleVal.toUpperCase() === 'CN') {
          rewrittenRules.push('GEOSITE,cn,' + CAMPUS_DIRECT_NAME);
          rewrittenRules.push('DOMAIN-SUFFIX,cn,' + CAMPUS_DIRECT_NAME);
          cnGeositeInserted = true;
        }
        if (target === 'DIRECT') {
          const lowerVal = ruleVal.toLowerCase();
          const isAirportDirect =
            (ruleType === 'DOMAIN' || ruleType === 'DOMAIN-SUFFIX') &&
            (uuidLikeDomainRe.test(ruleVal) || subSet.has(lowerVal));
          parts[2] = isAirportDirect ? WIFI_DIRECT_NAME : CAMPUS_DIRECT_NAME;
          rewrittenRules.push(parts.join(','));
          continue;
        }
      } else if (parts.length === 2 && parts[0].trim().toUpperCase() === 'MATCH') {
        if (!cnGeositeInserted) {
          rewrittenRules.push('GEOSITE,cn,' + CAMPUS_DIRECT_NAME);
          rewrittenRules.push('DOMAIN-SUFFIX,cn,' + CAMPUS_DIRECT_NAME);
          cnGeositeInserted = true;
        }
        if (parts[1].trim() === 'DIRECT') {
          rewrittenRules.push('MATCH,' + CAMPUS_DIRECT_NAME);
          continue;
        }
      }
      rewrittenRules.push(raw);
    }
    if (!cnGeositeInserted) {
      rewrittenRules.push('GEOSITE,cn,' + CAMPUS_DIRECT_NAME);
      rewrittenRules.push('DOMAIN-SUFFIX,cn,' + CAMPUS_DIRECT_NAME);
    }

    const dedupSet = new Set();
    const finalRules = [];
    const combined = subShieldRules.concat(campusPriorityRules, rewrittenRules);
    for (let i = 0; i < combined.length; i++) {
      const r = combined[i];
      if (!dedupSet.has(r)) {
        dedupSet.add(r);
        finalRules.push(r);
      }
    }
    config.rules = finalRules;

    // 4. Harden DNS: lock proxy-server-nameserver, default-nameserver & general nameserver to Wi-Fi (#WLAN)
    if (!config.dns || typeof config.dns !== 'object') {
      config.dns = {};
    }
    config.dns.enable = true;
    const wifiDns = [
      'https://223.5.5.5/dns-query#' + WIFI_IFACE,
      'https://120.53.53.53/dns-query#' + WIFI_IFACE,
      '223.5.5.5#' + WIFI_IFACE,
      '119.29.29.29#' + WIFI_IFACE,
    ];
    const wifiBootstrapDns = [
      '223.5.5.5#' + WIFI_IFACE,
      '119.29.29.29#' + WIFI_IFACE,
    ];

    config.dns['default-nameserver'] = wifiBootstrapDns;
    config.dns['proxy-server-nameserver'] = wifiDns;
    config.dns['nameserver'] = wifiDns;

    const existingPolicy = (config.dns['nameserver-policy'] && typeof config.dns['nameserver-policy'] === 'object')
      ? Object.assign({}, config.dns['nameserver-policy'])
      : {};
    const campusCnDns = BIND_CAMPUS
      ? ['223.5.5.5#' + CAMPUS_IFACE, '119.29.29.29#' + CAMPUS_IFACE]
      : ['system'];
    const rawCampusDns = Array.isArray(__DUALNET_CFG.campusDnsServers) ? __DUALNET_CFG.campusDnsServers : [];
    const campusInternalDns = (BIND_CAMPUS && rawCampusDns.length > 0)
      ? rawCampusDns.map(function (ip) { return ip + '#' + CAMPUS_IFACE; })
      : ['system'];

    existingPolicy['geosite:cn'] = campusCnDns;
    existingPolicy['+.cn'] = campusCnDns;
    existingPolicy['+.edu.cn'] = campusInternalDns;
    existingPolicy['+.local'] = campusInternalDns;
    existingPolicy['+.lan'] = campusInternalDns;
    existingPolicy['www.msftconnecttest.com'] = campusInternalDns;
    existingPolicy['www.msftncsi.com'] = campusInternalDns;
    existingPolicy['captive.apple.com'] = campusInternalDns;
    for (let i = 0; i < extraCampus.length; i++) {
      const d = String(extraCampus[i] || '').trim();
      if (d) existingPolicy['+.' + d] = campusInternalDns;
    }
    config.dns['nameserver-policy'] = existingPolicy;

    // Ensure direct-nameserver uses campus wired DNS for explicit DIRECT targets (zero TUN loop, works with hotspot off)
    config.dns['direct-nameserver'] = campusCnDns;
    config.dns['direct-nameserver-follow-policy'] = true;

    // 5. Optional Safe Anti-Leak TUN hardening (excludes campus/LAN/VM subnets & captive portals)
    if (__DUALNET_CFG.enableSafeTun) {
      if (!config.tun || typeof config.tun !== 'object') {
        config.tun = {};
      }
      config.tun.enable = true;
      config.tun['auto-route'] = true;
      config.tun['strict-route'] = false;
      config.tun['auto-detect-interface'] = true;
      config.tun['dns-hijack'] = ['any:53'];
      config.tun['route-exclude-address'] = [
        '10.0.0.0/8',
        '172.16.0.0/12',
        '192.168.0.0/16',
        '100.64.0.0/10',
        '169.254.0.0/16',
        '224.0.0.0/4',
      ];

      const baseFilters = Array.isArray(config.dns['fake-ip-filter']) ? config.dns['fake-ip-filter'].slice() : [];
      const mustFilters = [
        '*.lan',
        '*.local',
        '*.edu.cn',
        'www.msftconnecttest.com',
        'www.msftncsi.com',
        'captive.apple.com',
        'time.*.com',
        'ntp.*.com',
        'localhost.ptlogin2.qq.com',
      ];
      for (let i = 0; i < extraCampus.length; i++) {
        const d = String(extraCampus[i] || '').trim();
        if (d) mustFilters.push('*.' + d);
      }
      for (let i = 0; i < mustFilters.length; i++) {
        if (baseFilters.indexOf(mustFilters[i]) === -1) {
          baseFilters.push(mustFilters[i]);
        }
      }
      config.dns['fake-ip-filter'] = baseFilters;
    }

    return config;
  }

  main = function (config, profileName) {
    const base = __origMain(config, profileName);
    return __dualnetApply(base, profileName);
  };
})();
// === DUALNET_GUARD_END ===
"@

    return $js
}

function Update-ScriptJsFile {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptJsPath,
        [Parameter(Mandatory = $true)][string]$DualNetBlock
    )
    $existing = ''
    if (Test-Path -LiteralPath $ScriptJsPath) {
        $existing = [System.IO.File]::ReadAllText($ScriptJsPath, [System.Text.Encoding]::UTF8)
    } else {
        $existing = "function main(config, profileName) {`n  return config;`n}`n"
    }

    # Strip previous DualNet managed block cleanly (idempotent)
    $stripped = [System.Text.RegularExpressions.Regex]::Replace(
        $existing,
        '(?s)\r?\n?// === DUALNET_GUARD_START ===.*?// === DUALNET_GUARD_END ===\r?\n?',
        ''
    ).TrimEnd()

    $updated = $stripped + "`n`n" + $DualNetBlock.Trim() + "`n"
    Write-Utf8NoBom -Path $ScriptJsPath -Content $updated
}

function Update-VergeYamlSurgical {
    param(
        [Parameter(Mandatory = $true)][string]$VergeYamlPath,
        [Parameter(Mandatory = $true)][bool]$DisableTun,
        [string[]]$ExtraCampusDomains = @()
    )
    if (-not (Test-Path -LiteralPath $VergeYamlPath)) {
        Write-DualNetLog -Message "未找到 verge.yaml，跳过修改: $VergeYamlPath" -Level 'WARN'
        return $false
    }
    $raw = [System.IO.File]::ReadAllText($VergeYamlPath, [System.Text.Encoding]::UTF8)
    $orig = $raw

    $tunVal = if ($DisableTun) { 'false' } else { 'true' }
    $raw = [System.Text.RegularExpressions.Regex]::Replace($raw, '(?m)^enable_tun_mode:\s*.*$', "enable_tun_mode: $tunVal")
    $raw = [System.Text.RegularExpressions.Regex]::Replace($raw, '(?m)^enable_system_proxy:\s*.*$', 'enable_system_proxy: true')
    $raw = [System.Text.RegularExpressions.Regex]::Replace($raw, '(?m)^enable_external_controller:\s*.*$', 'enable_external_controller: true')

    $bypassItems = @('*.edu.cn', 'www.msftconnecttest.com', 'www.msftncsi.com', 'captive.apple.com')
    foreach ($d in $ExtraCampusDomains) {
        if (-not [string]::IsNullOrWhiteSpace($d)) {
            $bypassItems += "*.$($d.Trim())"
        }
    }
    $bypassStr = ($bypassItems | Select-Object -Unique) -join ';'
    $raw = [System.Text.RegularExpressions.Regex]::Replace($raw, '(?m)^system_proxy_bypass:\s*.*$', "system_proxy_bypass: `"$bypassStr`"")

    if ($raw -ne $orig) {
        Write-Utf8NoBom -Path $VergeYamlPath -Content $raw
        return $true
    }
    return $false
}

function Update-ProfilesYamlDisableAutoUpdate {
    param(
        [Parameter(Mandatory = $true)][string]$ProfilesYamlPath,
        [Parameter(Mandatory = $true)][string]$ActiveUid
    )
    if (-not (Test-Path -LiteralPath $ProfilesYamlPath) -or -not $ActiveUid) { return $false }
    $lines = [System.IO.File]::ReadAllLines($ProfilesYamlPath, [System.Text.Encoding]::UTF8)
    $changed = $false
    $inTarget = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^- uid:\s*(.+)$') {
            $uid = $matches[1].Trim().Trim("'").Trim('"')
            $inTarget = ($uid -eq $ActiveUid)
            continue
        }
        if ($inTarget -and $lines[$i] -match '^(\s+allow_auto_update:\s*)true\s*$') {
            $lines[$i] = $matches[1] + 'false'
            $changed = $true
        }
    }
    if ($changed) {
        Write-Utf8NoBom -Path $ProfilesYamlPath -Content (($lines -join "`n") + "`n")
    }
    return $changed
}

function Test-MihomoGeneratedSyntax {
    param(
        [Parameter(Mandatory = $true)][string]$MihomoExePath,
        [Parameter(Mandatory = $true)][string]$ClashDataDir,
        [Parameter(Mandatory = $true)][string]$WifiIface,
        [string]$CampusIface = '',
        [bool]$BindCampusDirect = $false
    )
    if (-not (Test-Path -LiteralPath $MihomoExePath)) {
        Write-DualNetLog -Message "未找到 Mihomo 可执行文件，跳过离线语法校验: $MihomoExePath" -Level 'WARN'
        return $true
    }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("dualnet_mihomo_check_" + [guid]::NewGuid().ToString('N') + ".yaml")
    $campusLine = if ($BindCampusDirect -and $CampusIface) { "    interface-name: `"$CampusIface`"" } else { '' }
    $yaml = @"
mixed-port: 7897
mode: rule
dns:
  enable: true
  enhanced-mode: fake-ip
  default-nameserver:
    - 223.5.5.5#$WifiIface
    - 119.29.29.29#$WifiIface
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query#$WifiIface
    - https://120.53.53.53/dns-query#$WifiIface
    - 223.5.5.5#$WifiIface
    - 119.29.29.29#$WifiIface
  nameserver:
    - https://223.5.5.5/dns-query#$WifiIface
    - 223.5.5.5#$WifiIface
  direct-nameserver:
    - system
  direct-nameserver-follow-policy: true
  nameserver-policy:
    'geosite:cn': system
    '+.cn': system
    '+.edu.cn': system
proxies:
  - name: "🔌 有线校园网直连"
    type: direct
$campusLine
  - name: "📱 热点直连(仅订阅)"
    type: direct
    interface-name: "$WifiIface"
rules:
  - GEOSITE,cn,🔌 有线校园网直连
  - DOMAIN-SUFFIX,edu.cn,🔌 有线校园网直连
  - MATCH,🔌 有线校园网直连
"@
    Write-Utf8NoBom -Path $tmp -Content $yaml
    try {
        $out = & $MihomoExePath -t -d $ClashDataDir -f $tmp 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-DualNetLog -Message ("Mihomo 语法校验失败: " + ($out -join ' | ')) -Level 'ERROR'
            return $false
        }
        Write-DualNetLog -Message "Mihomo 离线配置语法校验通过 (v1.19+ interface-name & #WLAN DNS)" -Level 'OK'
        return $true
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

# ================= MAIN =================
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '   Windows 11 双网分流与防泄漏辅助工具（方案 A） - 同步启动   ' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan

$config = Get-DualNetConfig
$clashInfo = Get-ClashRuntimeInfo -Config $config
$adapters = Get-DualNetAdapters -Config $config

if ($null -eq $adapters.Wifi) {
    Write-DualNetLog -Message '未检测到可用的内置 Wi-Fi 网卡！请检查无线网卡是否已启用。' -Level 'ERROR'
    exit 1
}

$wifi = $adapters.Wifi
$campus = $adapters.Campus
$wlan = Get-WlanConnectionState -TargetInterfaceName $wifi.Name

Write-Host ''
Write-Host '[1/5] 动态网卡与环境探测结果:' -ForegroundColor White
Write-Host ("  内置 Wi-Fi (代理出口) : {0}  [{1}]  Status={2}  IP={3}  Metric={4}" -f $wifi.Name, $wifi.InterfaceDescription, $wifi.Status, $(if ($wifi.ValidIPv4) { $wifi.ValidIPv4 } else { '无' }), $wifi.InterfaceMetric)
Write-Host ("  当前 Wi-Fi SSID       : {0}  (Connected={1}, 白名单命中={2})" -f $(if ($wlan.SSID) { $wlan.SSID } else { '<未连接>' }), $wlan.Connected, (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $config.allowedSsids))
if ($campus) {
    Write-Host ("  USB 有线   (校园网)   : {0}  [{1}]  Status={2}  IP={3}  Metric={4}" -f $campus.Name, $campus.InterfaceDescription, $campus.Status, $(if ($campus.ValidIPv4) { $campus.ValidIPv4 } else { '未连接/未分配' }), $campus.InterfaceMetric)
} else {
    Write-Host '  USB 有线   (校园网)   : 未检测到物理有线网卡（当前按安全预锁定模式运行）' -ForegroundColor Yellow
}

# Metric sanity check (non-intrusive)
if ($campus -and $campus.Status -eq 'Up' -and $wifi.Status -eq 'Up') {
    if ($campus.InterfaceMetric -gt 0 -and $wifi.InterfaceMetric -gt 0) {
        if ($campus.InterfaceMetric -lt $wifi.InterfaceMetric) {
            Write-DualNetLog -Message ("跃点数健康: 有线({0}={1}) < 无线({2}={3})，系统默认出口天然走有线校园网。" -f $campus.Name, $campus.InterfaceMetric, $wifi.Name, $wifi.InterfaceMetric) -Level 'OK'
        } else {
            Write-DualNetLog -Message ("⚠️ 跃点数异常: 有线({0}={1}) >= 无线({2}={3})！系统默认路由可能偏向手机热点而非校园网。" -f $campus.Name, $campus.InterfaceMetric, $wifi.Name, $wifi.InterfaceMetric) -Level 'WARN'
            Write-Host '  建议修复方式（无需永久静态路由）: 在管理员 PowerShell 中运行:' -ForegroundColor Yellow
            Write-Host ("    Set-NetIPInterface -InterfaceAlias '{0}' -InterfaceMetric 10" -f $campus.Name) -ForegroundColor Yellow
        }
    }
}

Write-Host ''
Write-Host '[2/5] 检查并创建首次原始配置备份...' -ForegroundColor White
$createdBackup = Backup-InitialState -ClashInfo $clashInfo
if (-not $createdBackup) {
    Write-DualNetLog -Message "首次原始备份已存在，保留原快照不覆盖: $script:InitialBackupDir" -Level 'INFO'
}

Write-Host ''
Write-Host '[3/5] 同步 Clash Verge Rev 全局扩展脚本与安全设置...' -ForegroundColor White
$activeProfile = Get-ActiveProfileInfo -ProfilesYamlPath $clashInfo.ProfilesYaml
$subDomains = @()
if ($activeProfile -and $activeProfile.UrlHost) {
    $subDomains += $activeProfile.UrlHost
    Write-DualNetLog -Message ("已自动识别当前订阅域名（已隐去路径/密钥）并加入热点隔离保护: {0}" -f $activeProfile.UrlHost) -Level 'INFO'
}

$campusUp = ($null -ne $campus -and $campus.Status -eq 'Up' -and -not [string]::IsNullOrWhiteSpace($campus.ValidIPv4))
$bindCampus = ($ForceBindCampus.IsPresent -or $campusUp)
$campusName = if ($campus) { $campus.Name } else { '' }

if ($bindCampus) {
    Write-DualNetLog -Message ("模式: 双网分流全绑定模式 (代理/DNS -> '{0}', 直连/校园网 -> '{1}')" -f $wifi.Name, $campusName) -Level 'OK'
} else {
    Write-DualNetLog -Message ("模式: 插网线前安全上锁模式 (代理/DNS 100% 锁死在 '{0}'; 有线网卡未接通，暂不强绑断开的有线口，插网线后再运行一次本脚本即可自动绑定有线直连)" -f $wifi.Name) -Level 'WARN'
}

$enableSafeTun = (-not [bool]$config.disableTunMode)
$campusDnsList = if ($campus -and $campus.DnsServers) { @($campus.DnsServers | Where-Object { $_ -and $_ -notmatch '^198\.18\.' }) } else { @() }

$syntaxOk = Test-MihomoGeneratedSyntax -MihomoExePath $config.mihomoExePath -ClashDataDir $clashInfo.ClashDataDir -WifiIface $wifi.Name -CampusIface $campusName -BindCampusDirect $bindCampus
if (-not $syntaxOk) {
    Write-DualNetLog -Message 'Mihomo 语法校验未通过，已中止写入，未改动任何 Clash 文件。' -Level 'ERROR'
    exit 1
}

$jsBlock = Build-DualNetJsBlock -WifiIface $wifi.Name -CampusIface $campusName -BindCampusDirect $bindCampus -EnableSafeTun $enableSafeTun -CampusDnsServers $campusDnsList -ExtraCampusDomains $config.extraCampusDomains -SubscriptionDomains $subDomains
Update-ScriptJsFile -ScriptJsPath $clashInfo.ScriptJs -DualNetBlock $jsBlock
Write-DualNetLog -Message ("已无损更新全局扩展脚本（保留原有 AI/Antigravity 分流，安全 TUN={0}）: {1}" -f $enableSafeTun, $clashInfo.ScriptJs) -Level 'OK'

$vergeChanged = Update-VergeYamlSurgical -VergeYamlPath $clashInfo.VergeYaml -DisableTun ([bool]$config.disableTunMode) -ExtraCampusDomains $config.extraCampusDomains
if ($vergeChanged) {
    $tunMsg = if ($enableSafeTun) { '开启安全防泄漏 TUN（已排除私网/校内/虚拟机网段）' } else { '关闭 TUN（纯系统代理）' }
    Write-DualNetLog -Message ("已更新 verge.yaml（{0}、开启系统代理、开启仅本机 127.0.0.1:9097 控制接口、补充校内域名绕过）。" -f $tunMsg) -Level 'OK'
}

$profileChanged = $false
if ($config.disableSubscriptionAutoUpdate -and $activeProfile) {
    $profileChanged = Update-ProfilesYamlDisableAutoUpdate -ProfilesYamlPath $clashInfo.ProfilesYaml -ActiveUid $activeProfile.Uid
    if ($profileChanged) {
        Write-DualNetLog -Message ("已关闭订阅 '{0}' 的后台自动更新（防校园网静默直连泄漏）。" -f $activeProfile.Name) -Level 'OK'
    }
}

$wantAutoStart = if ($null -ne $config.PSObject.Properties['autoStartInTray']) { [bool]$config.autoStartInTray } else { $true }
if ($wantAutoStart) {
    if (Set-TrayAutoStartShortcut -Enable $true) {
        Write-DualNetLog -Message '已启用开机静默托盘自启（用户级启动文件夹快捷方式，回滚时自动移除）。' -Level 'OK'
    }
}

Write-Host ''
Write-Host '[4/5] 检查 Clash Verge Rev 运行态生效情况...' -ForegroundColor White
$apiCheck = Test-MihomoApi -ClashInfo (Get-ClashRuntimeInfo -Config $config)
if ($vergeChanged -or $profileChanged -or (-not $apiCheck.Ok)) {
    Write-Host ''
    Write-Host '  >>> 需要使配置在 Clash Verge Rev 中生效 <<<' -ForegroundColor Yellow
    if ($vergeChanged -or $profileChanged) {
        Write-Host '  因为更新了 verge.yaml / profiles.yaml（如关闭 TUN、启用本地控制端口），' -ForegroundColor Yellow
        Write-Host '  请完全退出并重新打开一次 Clash Verge Rev（托盘右键退出 -> 重新启动）。' -ForegroundColor Yellow
    } else {
        Write-Host '  请点击 Clash Verge Rev 中的【订阅 -> 重新加载/刷新】或重启 Clash Verge Rev 以重新执行 Script.js。' -ForegroundColor Yellow
    }
    Write-Host '  （注意：请务必在插校园网网线之前完成重启并确认代理正常！）' -ForegroundColor Cyan
} else {
    Write-DualNetLog -Message ("Mihomo 本地控制接口在线 ({0})，请在 Clash Verge Rev 中点一次【重新加载配置】以应用最新 Script.js。" -f $clashInfo.ControllerUrl) -Level 'OK'
}

if ($ApplyOnly -or $NoWatch) {
    Write-Host ''
    Write-DualNetLog -Message '已完成配置同步（ApplyOnly 模式，未启动守护循环）。' -Level 'OK'
    exit 0
}

Write-Host ''
Write-Host '[5/5] 启动方案 A 专属防泄漏守护（SSID 强校验 Fail-Closed）...' -ForegroundColor White
& (Join-Path $PSScriptRoot 'Watch-HotspotGuard.ps1')
