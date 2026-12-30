# DualNet.Common.ps1 - Shared helpers for Windows 11 Dual-Network Split & Fail-Closed Guard
# Zero driver, zero permanent static route, zero destructive system modification.

Set-StrictMode -Version Latest

$script:ToolRoot = Split-Path -Parent $PSScriptRoot
$script:ConfigPath = Join-Path $script:ToolRoot 'dualnet.config.json'
$script:BackupRoot = Join-Path $script:ToolRoot 'backups'
$script:InitialBackupDir = Join-Path $script:BackupRoot 'initial'
$script:LogDir = Join-Path $script:ToolRoot 'logs'
$script:LogFile = Join-Path $script:LogDir 'dualnet.log'
$script:StateDir = $script:LogDir

function Ensure-ToolDirectories {
    foreach ($d in @($script:BackupRoot, $script:LogDir)) {
        if (-not (Test-Path -LiteralPath $d)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
    }
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $enc)
}

function Write-DualNetLog {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'ALERT', 'OK')][string]$Level = 'INFO',
        [switch]$Quiet
    )
    Ensure-ToolDirectories
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = "[$ts] [$Level] $Message"
    try {
        [System.IO.File]::AppendAllText($script:LogFile, $line + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))
    } catch {
        # Ignore transient log lock
    }
    if (-not $Quiet) {
        $color = switch ($Level) {
            'OK'    { 'Green' }
            'WARN'  { 'Yellow' }
            'ERROR' { 'Red' }
            'ALERT' { 'Red' }
            default { 'Gray' }
        }
        Write-Host $line -ForegroundColor $color
    }
}

function Get-DualNetConfig {
    if (-not (Test-Path -LiteralPath $script:ConfigPath)) {
        $examplePath = Join-Path $script:ToolRoot 'dualnet.config.example.json'
        if (Test-Path -LiteralPath $examplePath) {
            Copy-Item -LiteralPath $examplePath -Destination $script:ConfigPath -Force
        } else {
            throw "未找到配置文件: $script:ConfigPath"
        }
    }
    $raw = [System.IO.File]::ReadAllText($script:ConfigPath, [System.Text.Encoding]::UTF8)
    $cfg = $raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($cfg.clashDataDir)) {
        $cfg.clashDataDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
    }
    if ([string]::IsNullOrWhiteSpace($cfg.mihomoExePath)) {
        $cfg.mihomoExePath = 'C:\Program Files\Clash Verge\verge-mihomo.exe'
    }
    if (-not $cfg.allowedSsids) {
        $cfg.allowedSsids = @()
    }
    if (-not $cfg.extraCampusDomains) {
        $cfg.extraCampusDomains = @()
    }
    return $cfg
}

function Save-DualNetConfig {
    param([Parameter(Mandatory = $true)]$Config)
    # Persist relative empty clashDataDir if it matches default
    $defaultClashDir = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
    $copy = [ordered]@{
        allowedSsids                  = @($Config.allowedSsids | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        wifiAdapterName               = [string]$Config.wifiAdapterName
        campusAdapterName             = [string]$Config.campusAdapterName
        extraCampusDomains            = @($Config.extraCampusDomains | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
        clashDataDir                  = if ($Config.clashDataDir -eq $defaultClashDir) { '' } else { [string]$Config.clashDataDir }
        mihomoExePath                 = [string]$Config.mihomoExePath
        mixedPort                     = [int]$Config.mixedPort
        controllerHost                = [string]$Config.controllerHost
        controllerPort                = [int]$Config.controllerPort
        pollIntervalMs                = [int]$Config.pollIntervalMs
        autoRecoverOnWhitelist         = [bool]$Config.autoRecoverOnWhitelist
        autoDisconnectNonWhitelistWifi = if ($null -ne $Config.PSObject.Properties['autoDisconnectNonWhitelistWifi']) { [bool]$Config.autoDisconnectNonWhitelistWifi } else { $true }
        autoStartInTray                = if ($null -ne $Config.PSObject.Properties['autoStartInTray']) { [bool]$Config.autoStartInTray } else { $true }
        disableTunMode                 = [bool]$Config.disableTunMode
        disableSubscriptionAutoUpdate = [bool]$Config.disableSubscriptionAutoUpdate
        toastAlerts                   = [bool]$Config.toastAlerts
        beepOnAlert                   = [bool]$Config.beepOnAlert
    }
    $json = $copy | ConvertTo-Json -Depth 5
    Write-Utf8NoBom -Path $script:ConfigPath -Content ($json + "`n")
}

function Get-AdapterDetail {
    param($Adapter)
    if ($null -eq $Adapter) { return $null }
    $ipCfg = Get-NetIPConfiguration -InterfaceIndex $Adapter.ifIndex -ErrorAction SilentlyContinue
    $ipIf = Get-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $ipv4List = @()
    if ($ipCfg -and $ipCfg.IPv4Address) {
        $ipv4List = @($ipCfg.IPv4Address | ForEach-Object { $_.IPAddress })
    }
    $validIpv4 = @($ipv4List | Where-Object { $_ -and ($_ -notmatch '^169\.254\.') })
    $gw = ''
    if ($ipCfg -and $ipCfg.IPv4DefaultGateway) {
        $gw = ($ipCfg.IPv4DefaultGateway.NextHop | Select-Object -First 1)
    }
    $dns = @()
    if ($ipCfg -and $ipCfg.DNSServer) {
        $dns = @($ipCfg.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ })
    }
    return [PSCustomObject]@{
        Name                 = [string]$Adapter.Name
        InterfaceDescription = [string]$Adapter.InterfaceDescription
        Status               = [string]$Adapter.Status
        InterfaceIndex       = [int]$Adapter.ifIndex
        LinkSpeed            = [string]$Adapter.LinkSpeed
        IPv4Addresses        = $ipv4List
        ValidIPv4            = ($validIpv4 | Select-Object -First 1)
        Gateway              = [string]$gw
        DnsServers           = $dns
        InterfaceMetric      = if ($ipIf) { [int]$ipIf.InterfaceMetric } else { -1 }
        AutomaticMetric      = if ($ipIf) { [string]$ipIf.AutomaticMetric } else { 'Unknown' }
        ConnectionState      = if ($ipIf) { [string]$ipIf.ConnectionState } else { 'Unknown' }
    }
}

function Get-DualNetAdaptersFast {
    param($Config)
    # Zero-WMI / Zero-CIM ultra-lightweight adapter probe (<1ms, ~0% CPU) for background tray watchdog
    $allNics = @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces())
    $excludePattern = 'Virtual|Hyper-V|VMware|TAP|TUN|Meta|Bluetooth|Loopback|WAN Miniport|Direct Virtual|Npcap|ZeroTier|Tailscale|WireGuard'

    function Convert-NetNic {
        param($Nic)
        if ($null -eq $Nic) { return $null }
        $props = $Nic.GetIPProperties()
        $ipv4List = @()
        foreach ($ua in $props.UnicastAddresses) {
            if ($ua.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                $ipv4List += $ua.Address.IPAddressToString
            }
        }
        $validIpv4 = @($ipv4List | Where-Object { $_ -and ($_ -notmatch '^169\.254\.') } | Select-Object -First 1)
        $gw = ''
        foreach ($ga in $props.GatewayAddresses) {
            if ($ga.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                $gw = $ga.Address.IPAddressToString; break
            }
        }
        $statusStr = if ($Nic.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up) { 'Up' } else { 'Disconnected' }
        return [PSCustomObject]@{
            Name                 = [string]$Nic.Name
            InterfaceDescription = [string]$Nic.Description
            Status               = $statusStr
            IPv4Addresses        = $ipv4List
            ValidIPv4            = if ($validIpv4.Count -gt 0) { [string]$validIpv4[0] } else { '' }
            Gateway              = $gw
            InterfaceMetric      = -1
        }
    }

    $wifiNic = $null
    if ($Config -and -not [string]::IsNullOrWhiteSpace($Config.wifiAdapterName)) {
        $wifiNic = $allNics | Where-Object { $_.Name -eq $Config.wifiAdapterName } | Select-Object -First 1
    }
    if ($null -eq $wifiNic) {
        $wCands = @($allNics | Where-Object {
            $_.Description -notmatch $excludePattern -and (
                $_.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Wireless80211 -or
                $_.Name -match '^(WLAN|Wi-Fi)' -or
                $_.Description -match 'Wi-Fi|Wireless|802\.11|WLAN'
            )
        })
        $wifiNic = $wCands | Where-Object { $_.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up } | Select-Object -First 1
        if ($null -eq $wifiNic) { $wifiNic = $wCands | Select-Object -First 1 }
    }

    $campusNic = $null
    if ($Config -and -not [string]::IsNullOrWhiteSpace($Config.campusAdapterName)) {
        $campusNic = $allNics | Where-Object { $_.Name -eq $Config.campusAdapterName } | Select-Object -First 1
    }
    if ($null -eq $campusNic) {
        $eCands = @($allNics | Where-Object {
            $_.Description -notmatch $excludePattern -and
            $_.Description -notmatch 'Wi-Fi|Wireless|802\.11|WLAN' -and
            $_.Name -notmatch '^(WLAN|Wi-Fi|Meta|蓝牙|Loopback)' -and (
                $_.Description -match 'USB|GbE|Ethernet|Realtek|ASIX|LAN|Gigabit|PCIe' -or
                $_.Name -match '以太网|Ethernet'
            )
        })
        $campusNic = $eCands | Where-Object { $_.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up -and $_.Description -match 'USB' } | Select-Object -First 1
        if ($null -eq $campusNic) { $campusNic = $eCands | Where-Object { $_.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up } | Select-Object -First 1 }
        if ($null -eq $campusNic) { $campusNic = $eCands | Where-Object { $_.Description -match 'USB' } | Select-Object -First 1 }
        if ($null -eq $campusNic) { $campusNic = $eCands | Select-Object -First 1 }
    }

    $metaNic = $allNics | Where-Object { $_.Name -eq 'Meta' -or $_.Description -match 'Meta Tunnel|Wintun' } | Select-Object -First 1

    return [PSCustomObject]@{
        Wifi    = Convert-NetNic -Nic $wifiNic
        Campus  = Convert-NetNic -Nic $campusNic
        MetaTun = Convert-NetNic -Nic $metaNic
    }
}

function Get-DualNetAdapters {
    param($Config)
    $all = @(Get-NetAdapter -ErrorAction Stop)
    $excludePattern = 'Virtual|Hyper-V|VMware|TAP|TUN|Meta|Bluetooth|Loopback|WAN Miniport|Direct Virtual|Npcap|ZeroTier|Tailscale|WireGuard'

    # 1. Wi-Fi Adapter
    $wifiRaw = $null
    if ($Config -and -not [string]::IsNullOrWhiteSpace($Config.wifiAdapterName)) {
        $wifiRaw = $all | Where-Object { $_.Name -eq $Config.wifiAdapterName } | Select-Object -First 1
    }
    if ($null -eq $wifiRaw) {
        $wifiCandidates = @($all | Where-Object {
            $_.InterfaceDescription -notmatch $excludePattern -and (
                $_.Name -match '^(WLAN|Wi-Fi)' -or
                $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN'
            )
        })
        $wifiRaw = ($wifiCandidates | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1)
        if ($null -eq $wifiRaw) { $wifiRaw = $wifiCandidates | Select-Object -First 1 }
    }

    # 2. USB / Wired Campus Adapter
    $campusRaw = $null
    if ($Config -and -not [string]::IsNullOrWhiteSpace($Config.campusAdapterName)) {
        $campusRaw = $all | Where-Object { $_.Name -eq $Config.campusAdapterName } | Select-Object -First 1
    }
    if ($null -eq $campusRaw) {
        $ethCandidates = @($all | Where-Object {
            $_.InterfaceDescription -notmatch $excludePattern -and
            $_.InterfaceDescription -notmatch 'Wi-Fi|Wireless|802\.11|WLAN' -and
            $_.Name -notmatch '^(WLAN|Wi-Fi|Meta|蓝牙)' -and (
                $_.InterfaceDescription -match 'USB|GbE|Ethernet|Realtek|ASIX|LAN|Gigabit|PCIe' -or
                $_.Name -match '以太网|Ethernet'
            )
        })
        # Prefer Up + USB -> Up -> USB -> first wired
        $campusRaw = $ethCandidates | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'USB' } | Select-Object -First 1
        if ($null -eq $campusRaw) { $campusRaw = $ethCandidates | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1 }
        if ($null -eq $campusRaw) { $campusRaw = $ethCandidates | Where-Object { $_.InterfaceDescription -match 'USB' } | Select-Object -First 1 }
        if ($null -eq $campusRaw) { $campusRaw = $ethCandidates | Select-Object -First 1 }
    }

    $metaTun = $all | Where-Object { $_.Name -eq 'Meta' -or $_.InterfaceDescription -match 'Meta Tunnel|Wintun' } | Select-Object -First 1

    return [PSCustomObject]@{
        Wifi    = Get-AdapterDetail -Adapter $wifiRaw
        Campus  = Get-AdapterDetail -Adapter $campusRaw
        MetaTun = Get-AdapterDetail -Adapter $metaTun
        All     = $all
    }
}

# Native Win32 wlanapi.dll helper (0 subprocesses, locale-independent, immune to hidden-window codepage issues)
if (-not ('DualNet.NativeWlanHelper' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace DualNet {
    public static class NativeWlanHelper {
        [DllImport("wlanapi.dll")]
        private static extern int WlanOpenHandle(uint dwClientVersion, IntPtr pReserved, out uint pdwNegotiatedVersion, out IntPtr phClientHandle);

        [DllImport("wlanapi.dll")]
        private static extern int WlanCloseHandle(IntPtr hClientHandle, IntPtr pReserved);

        [DllImport("wlanapi.dll")]
        private static extern int WlanEnumInterfaces(IntPtr hClientHandle, IntPtr pReserved, out IntPtr ppInterfaceList);

        [DllImport("wlanapi.dll")]
        private static extern int WlanQueryInterface(IntPtr hClientHandle, ref Guid pInterfaceGuid, int OpCode, IntPtr pReserved, out uint pdwDataSize, out IntPtr ppData, out int pWlanOpcodeValueType);

        [DllImport("wlanapi.dll")]
        private static extern int WlanDisconnect(IntPtr hClientHandle, ref Guid pInterfaceGuid, IntPtr pReserved);

        [DllImport("wlanapi.dll")]
        private static extern void WlanFreeMemory(IntPtr pMemory);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WLAN_INTERFACE_INFO {
            public Guid InterfaceGuid;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string strInterfaceDescription;
            public int isState;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct DOT11_SSID {
            public uint uSSIDLength;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)]
            public byte[] ucSSID;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WLAN_ASSOCIATION_ATTRIBUTES {
            public DOT11_SSID dot11Ssid;
            public int dot11BssType;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)]
            public byte[] dot11Bssid;
            public int dot11PhyType;
            public uint uDot11PhyIndex;
            public uint wlanSignalQuality;
            public uint ulRxRate;
            public uint ulTxRate;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WLAN_CONNECTION_ATTRIBUTES {
            public int isState;
            public int wlanConnectionMode;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string strProfileName;
            public WLAN_ASSOCIATION_ATTRIBUTES wlanAssociationAttributes;
        }

        public static bool Query(out bool isConnected, out string stateName, out string ssid, out string profileName, out string desc, out uint signal) {
            isConnected = false;
            stateName = "disconnected";
            ssid = "";
            profileName = "";
            desc = "";
            signal = 0;

            IntPtr handle = IntPtr.Zero;
            uint negotiated = 0;
            int rc = WlanOpenHandle(2, IntPtr.Zero, out negotiated, out handle);
            if (rc != 0 || handle == IntPtr.Zero) return false;

            IntPtr listPtr = IntPtr.Zero;
            try {
                rc = WlanEnumInterfaces(handle, IntPtr.Zero, out listPtr);
                if (rc != 0 || listPtr == IntPtr.Zero) return false;
                int count = Marshal.ReadInt32(listPtr, 0);
                int infoSize = Marshal.SizeOf(typeof(WLAN_INTERFACE_INFO));
                IntPtr itemPtr = new IntPtr(listPtr.ToInt64() + 8);
                for (int i = 0; i < count; i++) {
                    var info = (WLAN_INTERFACE_INFO)Marshal.PtrToStructure(itemPtr, typeof(WLAN_INTERFACE_INFO));
                    itemPtr = new IntPtr(itemPtr.ToInt64() + infoSize);
                    desc = info.strInterfaceDescription ?? "";
                    if (info.isState == 1) {
                        isConnected = true;
                        stateName = "connected";
                        IntPtr dataPtr = IntPtr.Zero;
                        uint dataSize = 0;
                        int valType = 0;
                        Guid guid = info.InterfaceGuid;
                        int qrc = WlanQueryInterface(handle, ref guid, 7, IntPtr.Zero, out dataSize, out dataPtr, out valType);
                        if (qrc == 0 && dataPtr != IntPtr.Zero) {
                            try {
                                var conn = (WLAN_CONNECTION_ATTRIBUTES)Marshal.PtrToStructure(dataPtr, typeof(WLAN_CONNECTION_ATTRIBUTES));
                                profileName = conn.strProfileName ?? "";
                                signal = conn.wlanAssociationAttributes.wlanSignalQuality;
                                int len = (int)Math.Min(conn.wlanAssociationAttributes.dot11Ssid.uSSIDLength, 32u);
                                if (len > 0 && conn.wlanAssociationAttributes.dot11Ssid.ucSSID != null) {
                                    ssid = Encoding.UTF8.GetString(conn.wlanAssociationAttributes.dot11Ssid.ucSSID, 0, len);
                                } else {
                                    ssid = profileName;
                                }
                            } finally {
                                WlanFreeMemory(dataPtr);
                            }
                        }
                        return true;
                    } else if (info.isState == 4) {
                        stateName = "disconnected";
                    } else if (info.isState == 5) {
                        stateName = "associating";
                    } else if (info.isState == 7) {
                        stateName = "authenticating";
                    }
                }
                return true;
            } finally {
                if (listPtr != IntPtr.Zero) WlanFreeMemory(listPtr);
                WlanCloseHandle(handle, IntPtr.Zero);
            }
        }

        public static bool DisconnectAll() {
            IntPtr handle = IntPtr.Zero;
            uint negotiated = 0;
            int rc = WlanOpenHandle(2, IntPtr.Zero, out negotiated, out handle);
            if (rc != 0 || handle == IntPtr.Zero) return false;
            IntPtr listPtr = IntPtr.Zero;
            try {
                rc = WlanEnumInterfaces(handle, IntPtr.Zero, out listPtr);
                if (rc != 0 || listPtr == IntPtr.Zero) return false;
                int count = Marshal.ReadInt32(listPtr, 0);
                int infoSize = Marshal.SizeOf(typeof(WLAN_INTERFACE_INFO));
                IntPtr itemPtr = new IntPtr(listPtr.ToInt64() + 8);
                for (int i = 0; i < count; i++) {
                    var info = (WLAN_INTERFACE_INFO)Marshal.PtrToStructure(itemPtr, typeof(WLAN_INTERFACE_INFO));
                    itemPtr = new IntPtr(itemPtr.ToInt64() + infoSize);
                    if (info.isState == 1) {
                        Guid g = info.InterfaceGuid;
                        WlanDisconnect(handle, ref g, IntPtr.Zero);
                    }
                }
                return true;
            } finally {
                if (listPtr != IntPtr.Zero) WlanFreeMemory(listPtr);
                WlanCloseHandle(handle, IntPtr.Zero);
            }
        }
    }
}
"@
}

function Disconnect-WlanSafe {
    param([string]$InterfaceName = 'WLAN')
    try {
        if ([DualNet.NativeWlanHelper]::DisconnectAll()) { return }
    } catch {}
    try { & netsh wlan disconnect interface="$InterfaceName" | Out-Null } catch {}
}

function Get-WlanConnectionState {
    param([string]$TargetInterfaceName = '')
    try {
        $isConn = $false
        $stName = ''
        $ssid = ''
        $prof = ''
        $desc = ''
        [uint32]$sig = 0
        if ([DualNet.NativeWlanHelper]::Query([ref]$isConn, [ref]$stName, [ref]$ssid, [ref]$prof, [ref]$desc, [ref]$sig)) {
            return [PSCustomObject]@{
                InterfaceName = if ($TargetInterfaceName) { $TargetInterfaceName } else { 'WLAN' }
                State         = $stName
                Connected     = $isConn
                SSID          = $ssid
                BSSID         = ''
                Signal        = "$sig%"
                Profile       = $prof
            }
        }
    } catch {
        # Fallback to netsh below
    }

    $output = @(netsh wlan show interfaces 2>&1)
    $blocks = @()
    $current = $null

    foreach ($rawLine in $output) {
        $line = [string]$rawLine
        if ($line -match '^\s*(Name|名称)\s*:\s*(.+)$') {
            if ($current) { $blocks += [PSCustomObject]$current }
            $current = [ordered]@{
                InterfaceName = $matches[2].Trim()
                State         = ''
                Connected     = $false
                SSID          = ''
                BSSID         = ''
                Signal        = ''
                Profile       = ''
            }
            continue
        }
        if ($null -eq $current) { continue }
        if ($line -match '^\s*(State|状态)\s*:\s*(.+)$') {
            $st = $matches[2].Trim()
            $current.State = $st
            $current.Connected = ($st -match '^(connected|已连接)$')
        } elseif ($line -match '^\s*SSID\s*:\s*(.*)$' -and $line -notmatch 'BSSID') {
            $current.SSID = $matches[1].Trim()
        } elseif ($line -match '^\s*(AP\s+)?BSSID\s*:\s*(.+)$') {
            $current.BSSID = $matches[2].Trim()
        } elseif ($line -match '^\s*(Signal|信号)\s*:\s*(.+)$') {
            $current.Signal = $matches[2].Trim()
        } elseif ($line -match '^\s*(Profile|配置文件)\s*:\s*(.+)$') {
            $current.Profile = $matches[2].Trim()
        }
    }
    if ($current) { $blocks += [PSCustomObject]$current }

    $picked = $null
    if ($TargetInterfaceName) {
        $picked = $blocks | Where-Object { $_.InterfaceName -eq $TargetInterfaceName } | Select-Object -First 1
    }
    if ($null -eq $picked) {
        $picked = $blocks | Where-Object { $_.Connected } | Select-Object -First 1
    }
    if ($null -eq $picked) {
        $picked = $blocks | Select-Object -First 1
    }
    if ($null -eq $picked) {
        return [PSCustomObject]@{
            InterfaceName = $TargetInterfaceName
            State         = 'unavailable'
            Connected     = $false
            SSID          = ''
            BSSID         = ''
            Signal        = ''
            Profile       = ''
        }
    }
    return $picked
}

function Test-SsidWhitelisted {
    param(
        [string]$Ssid,
        [string[]]$AllowedSsids
    )
    if ([string]::IsNullOrWhiteSpace($Ssid)) { return $false }
    foreach ($allowed in $AllowedSsids) {
        if (-not [string]::IsNullOrWhiteSpace($allowed) -and ($Ssid.Trim() -ceq $allowed.Trim())) {
            return $true
        }
    }
    return $false
}

function Get-ClashRuntimeInfo {
    param($Config)
    $dir = $Config.clashDataDir
    $clashYaml = Join-Path $dir 'clash-verge.yaml'
    $cfgYaml = Join-Path $dir 'config.yaml'
    $vergeYaml = Join-Path $dir 'verge.yaml'

    $secret = ''
    $controller = ''
    $mixedPort = [int]$Config.mixedPort

    foreach ($file in @($clashYaml, $cfgYaml)) {
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $lines = Get-Content -LiteralPath $file -Encoding UTF8
        if (-not $secret) {
            $m = $lines | Select-String '^secret:\s*(.+)$' | Select-Object -First 1
            if ($m) { $secret = $m.Matches[0].Groups[1].Value.Trim().Trim("'").Trim('"') }
        }
        if (-not $controller) {
            $m = $lines | Select-String '^external-controller:\s*(.+)$' | Select-Object -First 1
            if ($m) {
                $val = $m.Matches[0].Groups[1].Value.Trim().Trim("'").Trim('"')
                if ($val -and $val -ne "''" -and $val -ne '""') { $controller = $val }
            }
        }
        $mp = $lines | Select-String '^mixed-port:\s*(\d+)' | Select-Object -First 1
        if ($mp) { $mixedPort = [int]$mp.Matches[0].Groups[1].Value }
    }

    if (-not $controller) {
        $controller = "$($Config.controllerHost):$($Config.controllerPort)"
    }
    if ($controller -notmatch '^https?://') {
        $controllerUrl = "http://$controller"
    } else {
        $controllerUrl = $controller
    }

    $tunEnabled = $false
    $extCtrlEnabled = $false
    if (Test-Path -LiteralPath $vergeYaml) {
        $vLines = Get-Content -LiteralPath $vergeYaml -Encoding UTF8
        if ($vLines | Select-String '^enable_tun_mode:\s*true\b') { $tunEnabled = $true }
        if ($vLines | Select-String '^enable_external_controller:\s*true\b') { $extCtrlEnabled = $true }
    }

    return [PSCustomObject]@{
        ClashDataDir       = $dir
        ClashRuntimeYaml   = $clashYaml
        ConfigYaml         = $cfgYaml
        VergeYaml          = $vergeYaml
        ProfilesYaml       = (Join-Path $dir 'profiles.yaml')
        ScriptJs           = (Join-Path $dir 'profiles\Script.js')
        MergeYaml          = (Join-Path $dir 'profiles\Merge.yaml')
        ControllerUrl      = $controllerUrl
        Secret             = $secret
        MixedPort          = $mixedPort
        TunEnabled         = $tunEnabled
        ExternalCtrlConfig = $extCtrlEnabled
    }
}

function Get-ActiveProfileInfo {
    param([Parameter(Mandatory = $true)][string]$ProfilesYamlPath)
    if (-not (Test-Path -LiteralPath $ProfilesYamlPath)) { return $null }
    $lines = Get-Content -LiteralPath $ProfilesYamlPath -Encoding UTF8
    $currentUid = ''
    foreach ($l in $lines) {
        if ($l -match '^current:\s*(.+)$') {
            $currentUid = $matches[1].Trim().Trim("'").Trim('"')
            break
        }
    }
    if (-not $currentUid) { return $null }

    $inBlock = $false
    $info = [ordered]@{
        Uid             = $currentUid
        Type            = ''
        Name            = ''
        File            = ''
        Url             = ''
        UrlHost         = ''
        AllowAutoUpdate = $null
    }

    foreach ($l in $lines) {
        if ($l -match '^- uid:\s*(.+)$') {
            $uid = $matches[1].Trim().Trim("'").Trim('"')
            if ($inBlock) { break }
            if ($uid -eq $currentUid) { $inBlock = $true }
            continue
        }
        if (-not $inBlock) { continue }
        if ($l -match '^\s+type:\s*(.+)$') { $info.Type = $matches[1].Trim().Trim("'").Trim('"') }
        elseif ($l -match '^\s+name:\s*(.+)$') { $info.Name = $matches[1].Trim().Trim("'").Trim('"') }
        elseif ($l -match '^\s+file:\s*(.+)$') { $info.File = $matches[1].Trim().Trim("'").Trim('"') }
        elseif ($l -match '^\s+url:\s*(.+)$') {
            $u = $matches[1].Trim().Trim("'").Trim('"')
            $info.Url = $u
            try { $info.UrlHost = ([System.Uri]$u).Host } catch { $info.UrlHost = '' }
        } elseif ($l -match '^\s+allow_auto_update:\s*(true|false)') {
            $info.AllowAutoUpdate = ($matches[1] -eq 'true')
        }
    }

    return [PSCustomObject]$info
}

# WinINET System Proxy helpers (non-destructive, instant refresh)
if (-not ('DualNet.WinInetHelper' -as [type])) {
    Add-Type -Namespace 'DualNet' -Name 'WinInetHelper' -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("wininet.dll", SetLastError = true)]
public static extern bool InternetSetOption(System.IntPtr hInternet, int dwOption, System.IntPtr lpBuffer, int dwBufferLength);
"@
}

function Get-SafePropValue {
    param($Obj, [string]$PropName, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    $prop = $Obj.PSObject.Properties[$PropName]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return $prop.Value
}

function Get-SystemProxyState {
    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $p = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
    return [PSCustomObject]@{
        ProxyEnable   = [int](Get-SafePropValue -Obj $p -PropName 'ProxyEnable' -Default 0)
        ProxyServer   = [string](Get-SafePropValue -Obj $p -PropName 'ProxyServer' -Default '')
        ProxyOverride = [string](Get-SafePropValue -Obj $p -PropName 'ProxyOverride' -Default '')
        AutoConfigURL = [string](Get-SafePropValue -Obj $p -PropName 'AutoConfigURL' -Default '')
    }
}

function Set-SystemProxyState {
    param(
        [int]$ProxyEnable,
        [string]$ProxyServer = '',
        [string]$ProxyOverride = '',
        [string]$AutoConfigURL = $null
    )
    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    Set-ItemProperty -Path $regPath -Name 'ProxyEnable' -Value $ProxyEnable -Type DWord
    if ($null -ne $ProxyServer) {
        Set-ItemProperty -Path $regPath -Name 'ProxyServer' -Value $ProxyServer -Type String
    }
    if ($null -ne $ProxyOverride -and $ProxyOverride -ne '') {
        Set-ItemProperty -Path $regPath -Name 'ProxyOverride' -Value $ProxyOverride -Type String
    }
    if ($null -ne $AutoConfigURL) {
        if ($AutoConfigURL -eq '') {
            Remove-ItemProperty -Path $regPath -Name 'AutoConfigURL' -ErrorAction SilentlyContinue
        } else {
            Set-ItemProperty -Path $regPath -Name 'AutoConfigURL' -Value $AutoConfigURL -Type String
        }
    }
    # INTERNET_OPTION_SETTINGS_CHANGED (39) & INTERNET_OPTION_REFRESH (37)
    [void][DualNet.WinInetHelper]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0)
    [void][DualNet.WinInetHelper]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0)
}

function Backup-InitialState {
    param($ClashInfo)
    Ensure-ToolDirectories
    $manifestPath = Join-Path $script:InitialBackupDir 'manifest.json'
    if (Test-Path -LiteralPath $manifestPath) {
        return $false
    }
    New-Item -ItemType Directory -Path $script:InitialBackupDir -Force | Out-Null
    $filesToBackup = @(
        @{ Key = 'Script.js';     Src = $ClashInfo.ScriptJs },
        @{ Key = 'Merge.yaml';    Src = $ClashInfo.MergeYaml },
        @{ Key = 'profiles.yaml'; Src = $ClashInfo.ProfilesYaml },
        @{ Key = 'verge.yaml';    Src = $ClashInfo.VergeYaml },
        @{ Key = 'config.yaml';   Src = $ClashInfo.ConfigYaml }
    )
    $backedUp = @()
    foreach ($item in $filesToBackup) {
        if (Test-Path -LiteralPath $item.Src) {
            $dst = Join-Path $script:InitialBackupDir $item.Key
            Copy-Item -LiteralPath $item.Src -Destination $dst -Force
            $backedUp += [ordered]@{ Key = $item.Key; OriginalPath = $item.Src; BackupFile = $dst }
        }
    }
    $sysProxy = Get-SystemProxyState
    $sysProxyPath = Join-Path $script:InitialBackupDir 'sysproxy_backup.json'
    Write-Utf8NoBom -Path $sysProxyPath -Content ($sysProxy | ConvertTo-Json -Depth 3)

    $manifest = [ordered]@{
        createdAt = (Get-Date).ToString('o')
        files     = $backedUp
        sysProxy  = $sysProxyPath
    }
    Write-Utf8NoBom -Path $manifestPath -Content ($manifest | ConvertTo-Json -Depth 5)
    Write-DualNetLog -Message "已创建首次原始配置完整备份: $script:InitialBackupDir" -Level 'OK'
    return $true
}

function Invoke-MihomoApi {
    param(
        [Parameter(Mandatory = $true)][string]$ControllerUrl,
        [string]$Secret = '',
        [Parameter(Mandatory = $true)][string]$Path,
        [ValidateSet('GET', 'PUT', 'POST', 'DELETE')][string]$Method = 'GET',
        [string]$BodyJson = '',
        [int]$TimeoutMs = 2500
    )
    $uri = ($ControllerUrl.TrimEnd('/')) + $Path
    $req = [System.Net.HttpWebRequest]::Create($uri)
    $req.Method = $Method
    $req.Timeout = $TimeoutMs
    $req.ReadWriteTimeout = $TimeoutMs
    # Crucial: NEVER send localhost controller traffic through Windows System Proxy!
    $req.Proxy = $null
    if ($Secret) {
        $req.Headers.Add('Authorization', "Bearer $Secret")
    }
    if ($BodyJson -ne '') {
        $req.ContentType = 'application/json; charset=utf-8'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($BodyJson)
        $req.ContentLength = $bytes.Length
        $stream = $req.GetRequestStream()
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Close()
    } elseif ($Method -in @('PUT', 'POST')) {
        $req.ContentLength = 0
    }

    try {
        $resp = $req.GetResponse()
        $status = [int]$resp.StatusCode
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $reader.Close()
        $resp.Close()
        $jsonObj = $null
        if (-not [string]::IsNullOrWhiteSpace($text)) {
            try { $jsonObj = $text | ConvertFrom-Json } catch { $jsonObj = $null }
        }
        return [PSCustomObject]@{ Ok = $true; StatusCode = $status; Raw = $text; Data = $jsonObj; Error = '' }
    } catch [System.Net.WebException] {
        $errMsg = $_.Exception.Message
        $status = 0
        if ($_.Exception.Response) {
            try { $status = [int]$_.Exception.Response.StatusCode } catch {}
        }
        return [PSCustomObject]@{ Ok = $false; StatusCode = $status; Raw = ''; Data = $null; Error = $errMsg }
    } catch {
        return [PSCustomObject]@{ Ok = $false; StatusCode = 0; Raw = ''; Data = $null; Error = $_.Exception.Message }
    }
}

function Test-MihomoApi {
    param($ClashInfo)
    $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/version' -Method 'GET' -TimeoutMs 1500
    return $res
}

function Set-MihomoGroupProxy {
    param(
        $ClashInfo,
        [Parameter(Mandatory = $true)][string]$GroupName,
        [Parameter(Mandatory = $true)][string]$TargetProxy
    )
    $encoded = [System.Uri]::EscapeDataString($GroupName)
    $body = (@{ name = $TargetProxy } | ConvertTo-Json -Compress)
    return Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path "/proxies/$encoded" -Method 'PUT' -BodyJson $body -TimeoutMs 2000
}

function Close-MihomoAllConnections {
    param($ClashInfo)
    return Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/connections' -Method 'DELETE' -TimeoutMs 2000
}

function Close-MihomoProxyConnectionsOnly {
    param($ClashInfo)
    # Surgically close ONLY proxy connections so active campus/domestic DIRECT streams stay uninterrupted
    $listRes = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/connections' -Method 'GET' -TimeoutMs 1800
    if (-not $listRes.Ok -or $null -eq $listRes.Data) {
        return Close-MihomoAllConnections -ClashInfo $ClashInfo
    }
    $conns = Get-SafePropValue -Obj $listRes.Data -PropName 'connections' -Default $null
    if ($null -eq $conns) {
        return [PSCustomObject]@{ Ok = $true; Closed = 0 }
    }
    $closed = 0
    foreach ($cn in $conns) {
        $cid = [string](Get-SafePropValue -Obj $cn -PropName 'id' -Default '')
        $chains = @(Get-SafePropValue -Obj $cn -PropName 'chains' -Default @())
        $isCampusDirect = ($chains -contains '🔌 有线校园网直连') -or ($chains -contains 'DIRECT')
        if ($cid -and (-not $isCampusDirect)) {
            $r = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path "/connections/$cid" -Method 'DELETE' -TimeoutMs 1200
            if ($r.Ok) { $closed++ }
        }
    }
    return [PSCustomObject]@{ Ok = $true; Closed = $closed }
}

function Set-TrayAutoStartShortcut {
    param([bool]$Enable)
    $startupDir = [Environment]::GetFolderPath('Startup')
    $lnkPath = Join-Path $startupDir '双网分流防泄漏助手.lnk'
    if ($Enable) {
        $vbsPath = Join-Path $script:ToolRoot '启动双网分流助手.vbs'
        if (-not (Test-Path -LiteralPath $vbsPath)) { return $false }
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        $sc.TargetPath = "$env:SystemRoot\System32\wscript.exe"
        $sc.Arguments = "`"$vbsPath`" -Minimized"
        $sc.WorkingDirectory = $script:ToolRoot
        $sc.Description = 'Windows 11 双网分流与防泄漏助手（开机静默托盘守护）'
        $deskIco = Join-Path (Join-Path $script:ToolRoot 'assets') 'desktop.ico'
        $sc.IconLocation = if (Test-Path -LiteralPath $deskIco) { "$deskIco,0" } else { "$env:SystemRoot\System32\imageres.dll,102" }
        $sc.Save()
        return $true
    } else {
        if (Test-Path -LiteralPath $lnkPath) {
            Remove-Item -LiteralPath $lnkPath -Force -ErrorAction SilentlyContinue
            return $true
        }
        return $false
    }
}

function Show-DualNetAlert {
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Body,
        [ValidateSet('Info', 'Warning', 'Error')][string]$Severity = 'Warning',
        [bool]$EnableToast = $true,
        [bool]$EnableBeep = $true
    )
    if ($EnableBeep) {
        try {
            if ($Severity -eq 'Error') {
                [Console]::Beep(1200, 220)
                Start-Sleep -Milliseconds 80
                [Console]::Beep(900, 300)
            } elseif ($Severity -eq 'Warning') {
                [Console]::Beep(1000, 250)
            }
        } catch {}
    }
    if ($EnableToast) {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            Add-Type -AssemblyName System.Drawing -ErrorAction Stop
            $notify = New-Object System.Windows.Forms.NotifyIcon
            $notify.Icon = switch ($Severity) {
                'Error'   { [System.Drawing.SystemIcons]::Error }
                'Warning' { [System.Drawing.SystemIcons]::Warning }
                default   { [System.Drawing.SystemIcons]::Information }
            }
            $notify.BalloonTipIcon = switch ($Severity) {
                'Error'   { [System.Windows.Forms.ToolTipIcon]::Error }
                'Warning' { [System.Windows.Forms.ToolTipIcon]::Warning }
                default   { [System.Windows.Forms.ToolTipIcon]::Info }
            }
            $notify.BalloonTipTitle = $Title
            $notify.BalloonTipText = $Body
            $notify.Visible = $true
            $notify.ShowBalloonTip(6000)
            Start-Sleep -Milliseconds 800
            $notify.Dispose()
        } catch {
            # Non-fatal if desktop session unavailable
        }
    }
}
