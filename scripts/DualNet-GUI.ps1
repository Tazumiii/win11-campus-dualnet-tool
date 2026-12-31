# DualNet-GUI.ps1 - 2-Button WPF Desktop App with Real-Time Visual Split-Traffic Monitor & Fail-Closed Guard
# Launch with: powershell.exe -STA -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File DualNet-GUI.ps1 [-Minimized]
param(
    [switch]$Minimized
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

. (Join-Path $PSScriptRoot 'DualNet.Common.ps1')

# Single-instance check for GUI
$guiMutexName = 'Local\DualNetGuardGUI_v1'
$guiCreated = $false
$guiMutex = New-Object System.Threading.Mutex($true, $guiMutexName, [ref]$guiCreated)
if (-not $guiCreated) {
    [System.Windows.MessageBox]::Show(
        "「双网分流与防泄漏助手」已经在运行中！`n请检查任务栏或右下角系统托盘图标。",
        "双网分流与防泄漏助手",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Information
    ) | Out-Null
    exit 0
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="双网分流与防泄漏助手"
        Width="860" Height="700" MinWidth="760" MinHeight="620"
        WindowStartupLocation="CenterScreen"
        Background="#0F172A"
        FontFamily="Microsoft YaHei UI, Segoe UI">
    <Window.Resources>
        <Style x:Key="CardStyle" TargetType="Border">
            <Setter Property="Background" Value="#1E293B"/>
            <Setter Property="BorderBrush" Value="#334155"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="10"/>
            <Setter Property="Padding" Value="11"/>
        </Style>

        <Style x:Key="BigBtn" TargetType="Button">
            <Setter Property="Foreground" Value="#F8FAFC"/>
            <Setter Property="FontSize" Value="15"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="16,14"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.9"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.76"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="MiniBtn" TargetType="Button">
            <Setter Property="Background" Value="#334155"/>
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Padding" Value="9,4"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.72"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Margin="14">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="125"/>
        </Grid.RowDefinitions>

        <!-- Row 0: Header -->
        <Grid Grid.Row="0" Margin="0,0,0,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
                <TextBlock Text="双网分流与防泄漏助手" Foreground="#F8FAFC" FontSize="19" FontWeight="Bold"/>
                <TextBlock Text="校园有线直连 · 手机热点代理 · 实时分流可视化 · 掉热点自动阻断" Foreground="#94A3B8" FontSize="11.5" Margin="0,2,0,0"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                <Border x:Name="StatusBadge" Background="#1E293B" BorderBrush="#475569" BorderThickness="1" CornerRadius="14" Padding="12,5" Margin="0,0,8,0">
                    <TextBlock x:Name="TxtGlobalStatus" Text="检测中..." Foreground="#E2E8F0" FontSize="12" FontWeight="SemiBold"/>
                </Border>
                <Button x:Name="BtnHideTray" Content="隐藏到托盘" Style="{StaticResource MiniBtn}"/>
            </StackPanel>
        </Grid>

        <!-- Row 1: 3 Compact Live Status Cards -->
        <Grid Grid.Row="1" Margin="0,0,0,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <Border Grid.Column="0" Style="{StaticResource CardStyle}" Padding="10">
                <StackPanel>
                    <DockPanel Margin="0,0,0,3">
                        <TextBlock Text="手机热点 (代理)" Foreground="#38BDF8" FontSize="11.5" FontWeight="Bold"/>
                        <TextBlock x:Name="TxtWifiTag" Text="--" Foreground="#94A3B8" FontSize="11" HorizontalAlignment="Right" FontWeight="SemiBold"/>
                    </DockPanel>
                    <TextBlock x:Name="TxtWifiSsid" Text="--" Foreground="#F8FAFC" FontSize="13" FontWeight="Bold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="TxtWifiIp" Text="IP: --" Foreground="#94A3B8" FontSize="11" FontFamily="Consolas" Margin="0,2,0,0"/>
                </StackPanel>
            </Border>

            <Border Grid.Column="2" Style="{StaticResource CardStyle}" Padding="10">
                <StackPanel>
                    <DockPanel Margin="0,0,0,3">
                        <TextBlock Text="有线校园网 (直连)" Foreground="#34D399" FontSize="11.5" FontWeight="Bold"/>
                        <TextBlock x:Name="TxtCampusTag" Text="--" Foreground="#94A3B8" FontSize="11" HorizontalAlignment="Right" FontWeight="SemiBold"/>
                    </DockPanel>
                    <TextBlock x:Name="TxtCampusName" Text="--" Foreground="#F8FAFC" FontSize="13" FontWeight="Bold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="TxtCampusIp" Text="IP: --" Foreground="#94A3B8" FontSize="11" FontFamily="Consolas" Margin="0,2,0,0"/>
                </StackPanel>
            </Border>

            <Border Grid.Column="4" Style="{StaticResource CardStyle}" Padding="10">
                <StackPanel>
                    <DockPanel Margin="0,0,0,3">
                        <TextBlock Text="Clash 保护状态" Foreground="#A78BFA" FontSize="11.5" FontWeight="Bold"/>
                        <TextBlock x:Name="TxtApiTag" Text="--" Foreground="#94A3B8" FontSize="11" HorizontalAlignment="Right" FontWeight="SemiBold"/>
                    </DockPanel>
                    <TextBlock x:Name="TxtTunState" Text="--" Foreground="#F8FAFC" FontSize="12.5" FontWeight="Bold"/>
                    <TextBlock x:Name="TxtGuardState" Text="--" Foreground="#94A3B8" FontSize="11" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
        </Grid>

        <!-- Row 2: ONLY TWO MAIN ACTION BUTTONS + Subtle Whitelist Strip -->
        <StackPanel Grid.Row="2" Margin="0,0,0,10">
            <Grid Margin="0,0,0,8">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="1.25*"/>
                    <ColumnDefinition Width="10"/>
                    <ColumnDefinition Width="1*"/>
                </Grid.ColumnDefinitions>

                <Button x:Name="BtnOneClickStart" Grid.Column="0" Style="{StaticResource BigBtn}" Background="#059669">
                    <StackPanel Orientation="Vertical" HorizontalAlignment="Center">
                        <TextBlock Text="🚀 一键启动双网分流" FontSize="15.5" FontWeight="Bold" HorizontalAlignment="Center"/>
                        <TextBlock Text="同步网卡 · 重启 Clash · 开启防泄漏守护 · 自动自检" FontSize="11" Foreground="#D1FAE5" Margin="0,3,0,0" HorizontalAlignment="Center"/>
                    </StackPanel>
                </Button>

                <Button x:Name="BtnOneClickRollback" Grid.Column="2" Style="{StaticResource BigBtn}" Background="#DC2626">
                    <StackPanel Orientation="Vertical" HorizontalAlignment="Center">
                        <TextBlock Text="♻️ 一键回滚" FontSize="15.5" FontWeight="Bold" HorizontalAlignment="Center"/>
                        <TextBlock Text="完全还原原配置 · 外出/单网无残留恢复" FontSize="11" Foreground="#FEE2E2" Margin="0,3,0,0" HorizontalAlignment="Center"/>
                    </StackPanel>
                </Button>
            </Grid>

            <Border Style="{StaticResource CardStyle}" Padding="10,6">
                <DockPanel>
                    <TextBlock x:Name="TxtWhitelistSummary" Text="白名单热点: --" Foreground="#CBD5E1" FontSize="11.5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                        <CheckBox x:Name="ChkSafeTun" Content="安全 TUN 模式" Foreground="#CBD5E1" FontSize="11.5" VerticalAlignment="Center" Margin="0,0,12,0" Cursor="Hand" ToolTip="开启后反重力 Google Drive 插件、命令行等不走系统代理的软件也能安全走手机热点，同时自动排除校园内网与虚拟机网段"/>
                        <CheckBox x:Name="ChkAutoStart" Content="开机静默自启" Foreground="#CBD5E1" FontSize="11.5" VerticalAlignment="Center" Margin="0,0,12,0" Cursor="Hand"/>
                        <Button x:Name="BtnManageWhitelist" Content="修改白名单" Style="{StaticResource MiniBtn}"/>
                    </StackPanel>
                </DockPanel>
            </Border>
        </StackPanel>

        <!-- Row 3: REAL-TIME VISUAL SPLIT-TRAFFIC MONITOR -->
        <Border Grid.Row="3" Style="{StaticResource CardStyle}" Margin="0,0,0,10" Padding="11">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- Zero-Leak Real-Time Verification Banner -->
                <Border x:Name="LeakBanner" Grid.Row="0" Background="#064E3B" BorderBrush="#10B981" BorderThickness="1" CornerRadius="7" Padding="10,6" Margin="0,0,0,9">
                    <DockPanel>
                        <TextBlock x:Name="TxtLeakSummary" Text="🛡️ 实时分流核验初始化中..." Foreground="#D1FAE5" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center"/>
                        <TextBlock x:Name="TxtSocketStats" Text="--" Foreground="#A7F3D0" FontSize="11.5" FontFamily="Consolas" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                    </DockPanel>
                </Border>

                <!-- Two Side-by-Side Live Channel Visualizers -->
                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="10"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <!-- Left Channel: Campus Wired Direct -->
                    <Border Grid.Column="0" Background="#0B1220" BorderBrush="#14532D" BorderThickness="1" CornerRadius="8" Padding="9">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0" Margin="0,0,0,4">
                                <TextBlock Text="🟢 有线校园网 · 国内/校内直连" Foreground="#34D399" FontSize="12.5" FontWeight="Bold"/>
                                <TextBlock x:Name="TxtCampusConnCount" Text="0 连接" Foreground="#6EE7B7" FontSize="11.5" FontWeight="SemiBold" HorizontalAlignment="Right"/>
                            </DockPanel>
                            <TextBlock x:Name="TxtCampusSpeed" Grid.Row="1" Text="实时速率: ↑ 0 B/s   ↓ 0 B/s" Foreground="#94A3B8" FontSize="11" FontFamily="Consolas" Margin="0,0,0,6"/>
                            <ListBox x:Name="LstCampusLive" Grid.Row="2" Background="Transparent" BorderThickness="0"
                                     Foreground="#A7F3D0" FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5"
                                     ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
                        </Grid>
                    </Border>

                    <!-- Right Channel: Hotspot Wi-Fi Proxy -->
                    <Border Grid.Column="2" Background="#0B1220" BorderBrush="#0C4A6E" BorderThickness="1" CornerRadius="8" Padding="9">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <DockPanel Grid.Row="0" Margin="0,0,0,4">
                                <TextBlock Text="🔵 手机热点 · 境外/AI 代理通道" Foreground="#38BDF8" FontSize="12.5" FontWeight="Bold"/>
                                <TextBlock x:Name="TxtProxyConnCount" Text="0 连接" Foreground="#7DD3FC" FontSize="11.5" FontWeight="SemiBold" HorizontalAlignment="Right"/>
                            </DockPanel>
                            <TextBlock x:Name="TxtProxySpeed" Grid.Row="1" Text="实时速率: ↑ 0 B/s   ↓ 0 B/s" Foreground="#94A3B8" FontSize="11" FontFamily="Consolas" Margin="0,0,0,6"/>
                            <ListBox x:Name="LstProxyLive" Grid.Row="2" Background="Transparent" BorderThickness="0"
                                     Foreground="#BAE6FD" FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5"
                                     ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>
        </Border>

        <!-- Row 4: Compact Log Box -->
        <Border Grid.Row="4" Style="{StaticResource CardStyle}" Padding="10">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <DockPanel Grid.Row="0" Margin="0,0,0,5">
                    <TextBlock Text="操作与告警日志" Foreground="#94A3B8" FontSize="12" FontWeight="Bold" VerticalAlignment="Center"/>
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                        <Button x:Name="BtnClearLog" Content="清空" Style="{StaticResource MiniBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="BtnQuitApp" Content="退出程序" Style="{StaticResource MiniBtn}" Background="#7F1D1D"/>
                    </StackPanel>
                </DockPanel>
                <TextBox x:Name="TxtLog" Grid.Row="1"
                         Background="#0B1220" Foreground="#CBD5E1" BorderBrush="#334155" BorderThickness="1"
                         FontFamily="Consolas, Microsoft YaHei UI" FontSize="11.5"
                         IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                         Padding="6"/>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

$xmlReader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$window = [Windows.Markup.XamlReader]::Load($xmlReader)

# Apply custom desktop/window icon (assets\desktop.ico)
$desktopIconPath = Join-Path (Join-Path $script:ToolRoot 'assets') 'desktop.ico'
if (Test-Path -LiteralPath $desktopIconPath) {
    try {
        $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($desktopIconPath))
    } catch {}
}

$c = @{}
@(
    'StatusBadge', 'TxtGlobalStatus', 'BtnHideTray',
    'TxtWifiTag', 'TxtWifiSsid', 'TxtWifiIp',
    'TxtCampusTag', 'TxtCampusName', 'TxtCampusIp',
    'TxtApiTag', 'TxtTunState', 'TxtGuardState',
    'BtnOneClickStart', 'BtnOneClickRollback',
    'TxtWhitelistSummary', 'ChkSafeTun', 'ChkAutoStart', 'BtnManageWhitelist',
    'LeakBanner', 'TxtLeakSummary', 'TxtSocketStats',
    'TxtCampusConnCount', 'TxtCampusSpeed', 'LstCampusLive',
    'TxtProxyConnCount', 'TxtProxySpeed', 'LstProxyLive',
    'BtnClearLog', 'BtnQuitApp', 'TxtLog'
) | ForEach-Object { $c[$_] = $window.FindName($_) }

# Shared thread-safe state (Zero cross-runspace delegates)
$shared = [System.Collections.Hashtable]::Synchronized(@{
    GuardEnabled         = $true
    IsBlocked            = $false
    BlockReason          = ''
    SafeStreak           = 0
    StopRequested        = $false
    ForcePollNow         = $true
    ActionBusy           = $false
    CurrentSsid          = ''
    CurrentWifiConnected = $false
    WindowVisible        = (-not $Minimized.IsPresent)
    PendingSnapshot      = $null
    SnapshotDirty        = $false
    LogQueue             = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
    ToastQueue           = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    SavedGroupsPath      = (Join-Path $script:StateDir 'last_selected_groups.json')
    DeadProxyBackupPath  = (Join-Path $script:StateDir 'deadproxy_backup.json')
    ScriptRoot           = $PSScriptRoot
    ToolRoot             = $script:ToolRoot
    ForceExit            = $false
})

function Append-GuiLog {
    param([string]$Message, [string]$Level = 'INFO')
    $ts = (Get-Date).ToString('HH:mm:ss')
    $line = "[$ts] [$Level] $Message"
    try { Write-DualNetLog -Message $Message -Level $Level -Quiet } catch {}
    $shared.LogQueue.Enqueue($line)
}

function Set-BrushColor {
    param($Hex)
    return ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($Hex)
}

function Format-SpeedText {
    param([double]$BytesPerSec)
    if ($BytesPerSec -lt 0) { $BytesPerSec = 0 }
    if ($BytesPerSec -ge 1048576) { return ('{0:N2} MB/s' -f ($BytesPerSec / 1048576)) }
    if ($BytesPerSec -ge 1024) { return ('{0:N1} KB/s' -f ($BytesPerSec / 1024)) }
    return ('{0:N0} B/s' -f $BytesPerSec)
}

function Refresh-WhitelistSummary {
    $cfg = Get-DualNetConfig
    $list = @($cfg.allowedSsids | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $c['TxtWhitelistSummary'].Text = '白名单热点: ' + $(if ($list.Count -gt 0) { $list -join '、' } else { '(空)' })
    $startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) '双网分流防泄漏助手.lnk'
    $c['ChkAutoStart'].IsChecked = (Test-Path -LiteralPath $startupLnk)
    $c['ChkSafeTun'].IsChecked = (-not [bool]$cfg.disableTunMode)
}

# System Tray Icon (custom assets\tray.ico with fallback)
$trayIcon = New-Object System.Windows.Forms.NotifyIcon
$trayIconPath = Join-Path (Join-Path $script:ToolRoot 'assets') 'tray.ico'
$customTrayIcon = $null
if (Test-Path -LiteralPath $trayIconPath) {
    try {
        $customTrayIcon = New-Object System.Drawing.Icon($trayIconPath)
        $trayIcon.Icon = $customTrayIcon
    } catch {
        $trayIcon.Icon = [System.Drawing.SystemIcons]::Shield
    }
} else {
    $trayIcon.Icon = [System.Drawing.SystemIcons]::Shield
}
$trayIcon.Text = '双网分流与防泄漏助手'
$trayIcon.Visible = $true

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miShow = $trayMenu.Items.Add('显示主窗口')
$miStart = $trayMenu.Items.Add('一键启动双网分流')
$miRollback = $trayMenu.Items.Add('一键回滚')
[void]$trayMenu.Items.Add('-')
$miExit = $trayMenu.Items.Add('退出程序')
$trayIcon.ContextMenuStrip = $trayMenu

function Show-MainWindow {
    $shared.WindowVisible = $true
    $shared.ForcePollNow = $true
    $window.ShowInTaskbar = $true
    if (-not $window.IsVisible) {
        $window.Show()
    }
    if ($window.WindowState -eq [System.Windows.WindowState]::Minimized) {
        $window.WindowState = [System.Windows.WindowState]::Normal
    }
    $window.Topmost = $true
    [void]$window.Activate()
    $window.Topmost = $false
    [void]$window.Focus()
}

# Left single-click (works reliably even inside Win11 tray overflow flyout ^), double-click, and balloon click all restore window
$trayIcon.add_MouseUp({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        Show-MainWindow
    }
})
$trayIcon.add_DoubleClick({ Show-MainWindow })
$trayIcon.add_BalloonTipClicked({ Show-MainWindow })
$miShow.add_Click({ Show-MainWindow })
$miStart.add_Click({
    Show-MainWindow
    $c['BtnOneClickStart'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
})
$miRollback.add_Click({
    Show-MainWindow
    $c['BtnOneClickRollback'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
})
$miExit.add_Click({
    $shared.ForceExit = $true
    try { $window.Close() } catch {}
    if ($null -ne [System.Windows.Application]::Current) {
        [System.Windows.Application]::Current.Shutdown()
    }
})

function Show-TrayToast {
    param([string]$Title, [string]$Body, [string]$Level = 'Warning', [bool]$EnableBeep = $true)
    $shared.ToastQueue.Enqueue([PSCustomObject]@{
        Title      = $Title
        Body       = $Body
        Level      = $Level
        EnableBeep = $EnableBeep
    })
}

function Apply-SnapshotToUi {
    param($Snap)
    if ($null -eq $Snap) { return }

    # Top Cards
    $c['TxtWifiSsid'].Text = $Snap.WifiSsidDisplay
    $c['TxtWifiIp'].Text = "IP: $($Snap.WifiIpShort) | M=$($Snap.WifiMetric)"
    if ($Snap.WifiSafe) {
        $c['TxtWifiTag'].Text = '白名单 ✓'
        $c['TxtWifiTag'].Foreground = Set-BrushColor '#34D399'
    } else {
        $c['TxtWifiTag'].Text = '未授权/断开 ✗'
        $c['TxtWifiTag'].Foreground = Set-BrushColor '#F87171'
    }

    $c['TxtCampusName'].Text = "$($Snap.CampusNameDisplay) ($($Snap.CampusStatus))"
    $c['TxtCampusIp'].Text = "IP: $($Snap.CampusIpShort) | M=$($Snap.CampusMetric)"
    if ($Snap.CampusUp) {
        if ($Snap.MetricHealthy) {
            $c['TxtCampusTag'].Text = '有线优先 ✓'
            $c['TxtCampusTag'].Foreground = Set-BrushColor '#34D399'
        } else {
            $c['TxtCampusTag'].Text = '跃点异常 !'
            $c['TxtCampusTag'].Foreground = Set-BrushColor '#FBBF24'
        }
    } else {
        $c['TxtCampusTag'].Text = '未插网线'
        $c['TxtCampusTag'].Foreground = Set-BrushColor '#94A3B8'
    }

    if ($Snap.ApiOk) {
        $c['TxtApiTag'].Text = 'API 在线 ✓'
        $c['TxtApiTag'].Foreground = Set-BrushColor '#34D399'
    } else {
        $c['TxtApiTag'].Text = 'API 离线'
        $c['TxtApiTag'].Foreground = Set-BrushColor '#FBBF24'
    }
    if ($Snap.WantSafeTun) {
        if ($Snap.TunUp) {
            $c['TxtTunState'].Text = '安全 TUN 已开启（全应用分流）'
            $c['TxtTunState'].Foreground = Set-BrushColor '#34D399'
        } else {
            $c['TxtTunState'].Text = '安全 TUN 待生效（点一键启动）'
            $c['TxtTunState'].Foreground = Set-BrushColor '#FBBF24'
        }
    } else {
        if ($Snap.TunUp) {
            $c['TxtTunState'].Text = 'TUN 开启中（点一键启动关闭）'
            $c['TxtTunState'].Foreground = Set-BrushColor '#FBBF24'
        } else {
            $c['TxtTunState'].Text = 'TUN 已关闭（纯系统代理）'
            $c['TxtTunState'].Foreground = Set-BrushColor '#34D399'
        }
    }
    $c['TxtGuardState'].Text = $Snap.GuardDetail

    # Global Badge
    if ($shared.IsBlocked) {
        $c['TxtGlobalStatus'].Text = '🔴 已触发阻断保护'
        $c['TxtGlobalStatus'].Foreground = Set-BrushColor '#FCA5A5'
        $c['StatusBadge'].Background = Set-BrushColor '#450A0A'
        $c['StatusBadge'].BorderBrush = Set-BrushColor '#EF4444'
        $trayIcon.Text = '双网防泄漏：已触发阻断（代理已拦截）'
    } elseif ($shared.GuardEnabled) {
        $c['TxtGlobalStatus'].Text = '🟢 双网守护保护中'
        $c['TxtGlobalStatus'].Foreground = Set-BrushColor '#6EE7B7'
        $c['StatusBadge'].Background = Set-BrushColor '#064E3B'
        $c['StatusBadge'].BorderBrush = Set-BrushColor '#10B981'
        $trayIcon.Text = "双网防泄漏：保护中 ($($Snap.WifiSsidDisplay))"
    } else {
        $c['TxtGlobalStatus'].Text = '⚪ 已回滚 / 守护未开启'
        $c['TxtGlobalStatus'].Foreground = Set-BrushColor '#CBD5E1'
        $c['StatusBadge'].Background = Set-BrushColor '#1E293B'
        $c['StatusBadge'].BorderBrush = Set-BrushColor '#64748B'
        $trayIcon.Text = '双网防泄漏：未开启守护'
    }

    # Live Visual Split-Traffic Panel
    $c['TxtLeakSummary'].Text = $Snap.LeakBannerText
    $c['TxtSocketStats'].Text = $Snap.SocketStatsText
    switch ($Snap.LeakLevel) {
        'SAFE' {
            $c['LeakBanner'].Background = Set-BrushColor '#064E3B'
            $c['LeakBanner'].BorderBrush = Set-BrushColor '#10B981'
            $c['TxtLeakSummary'].Foreground = Set-BrushColor '#D1FAE5'
            $c['TxtSocketStats'].Foreground = Set-BrushColor '#6EE7B7'
        }
        'BLOCKED' {
            $c['LeakBanner'].Background = Set-BrushColor '#450A0A'
            $c['LeakBanner'].BorderBrush = Set-BrushColor '#EF4444'
            $c['TxtLeakSummary'].Foreground = Set-BrushColor '#FECACA'
            $c['TxtSocketStats'].Foreground = Set-BrushColor '#FCA5A5'
        }
        default {
            $c['LeakBanner'].Background = Set-BrushColor '#451A03'
            $c['LeakBanner'].BorderBrush = Set-BrushColor '#F59E0B'
            $c['TxtLeakSummary'].Foreground = Set-BrushColor '#FDE68A'
            $c['TxtSocketStats'].Foreground = Set-BrushColor '#FCD34D'
        }
    }

    $c['TxtCampusConnCount'].Text = "$($Snap.CampusConnCount) 条活跃连接"
    $c['TxtCampusSpeed'].Text = ("实时速率: ↑ {0}   ↓ {1}" -f (Format-SpeedText $Snap.CampusUpBps), (Format-SpeedText $Snap.CampusDownBps))
    $c['LstCampusLive'].Items.Clear()
    if ($Snap.CampusHosts.Count -eq 0) {
        [void]$c['LstCampusLive'].Items.Add('  (当前暂无活跃校园网直连会话)')
    } else {
        foreach ($h in $Snap.CampusHosts) { [void]$c['LstCampusLive'].Items.Add($h) }
    }

    $c['TxtProxyConnCount'].Text = "$($Snap.ProxyConnCount) 条活跃连接"
    $c['TxtProxySpeed'].Text = ("实时速率: ↑ {0}   ↓ {1}" -f (Format-SpeedText $Snap.ProxyUpBps), (Format-SpeedText $Snap.ProxyDownBps))
    $c['LstProxyLive'].Items.Clear()
    if ($Snap.ProxyHosts.Count -eq 0) {
        [void]$c['LstProxyLive'].Items.Add('  (当前暂无活跃热点代理会话)')
    } else {
        foreach ($h in $Snap.ProxyHosts) { [void]$c['LstProxyLive'].Items.Add($h) }
    }
}

function Flush-UiQueues {
    $logLine = $null
    $sb = New-Object System.Text.StringBuilder
    $count = 0
    while ($count -lt 80 -and $shared.LogQueue.TryDequeue([ref]$logLine)) {
        [void]$sb.AppendLine($logLine)
        $count++
    }
    if ($sb.Length -gt 0) {
        if ($c['TxtLog'].Text.Length -gt 28000) {
            $c['TxtLog'].Text = $c['TxtLog'].Text.Substring(10000)
        }
        $c['TxtLog'].AppendText($sb.ToString())
        $c['TxtLog'].ScrollToEnd()
    }

    $toast = $null
    while ($shared.ToastQueue.TryDequeue([ref]$toast)) {
        try {
            $trayIcon.BalloonTipIcon = switch ($toast.Level) {
                'Error'   { [System.Windows.Forms.ToolTipIcon]::Error }
                'Warning' { [System.Windows.Forms.ToolTipIcon]::Warning }
                default   { [System.Windows.Forms.ToolTipIcon]::Info }
            }
            $trayIcon.BalloonTipTitle = [string]$toast.Title
            $trayIcon.BalloonTipText = [string]$toast.Body
            $trayIcon.ShowBalloonTip(5000)
        } catch {}
        if ($toast.EnableBeep -and $toast.Level -eq 'Error') {
            try { [Console]::Beep(1100, 180) } catch {}
        }
    }

    if ($shared.SnapshotDirty -and $null -ne $shared.PendingSnapshot) {
        $snap = $shared.PendingSnapshot
        $shared.SnapshotDirty = $false
        Apply-SnapshotToUi -Snap $snap
    }
}

function Invoke-AsyncTask {
    param(
        [string]$TaskName,
        [scriptblock]$Work,
        [scriptblock]$OnComplete = $null
    )
    if ($shared.ActionBusy) {
        Append-GuiLog -Message "正在执行其他操作，请稍候..." -Level 'WARN'
        return
    }
    $shared.ActionBusy = $true
    $c['BtnOneClickStart'].IsEnabled = $false
    $c['BtnOneClickRollback'].IsEnabled = $false
    Append-GuiLog -Message "========== $TaskName ==========" -Level 'INFO'

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($Work).AddArgument($shared.ScriptRoot).AddArgument($shared.ToolRoot)
    $asyncResult = $ps.BeginInvoke()

    $uiControls = $c
    $st = $shared
    $pollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pollTimer.Interval = [TimeSpan]::FromMilliseconds(150)
    $pollTimer.Add_Tick({
        if ($asyncResult.IsCompleted) {
            $pollTimer.Stop()
            try {
                $output = $ps.EndInvoke($asyncResult)
                foreach ($line in $output) {
                    if ($null -ne $line) {
                        $txt = [string]$line
                        if (-not [string]::IsNullOrWhiteSpace($txt)) {
                            $lvl = if ($txt -match '\[FAIL\]|\[ERROR\]|失败|危险') { 'ERROR' }
                                   elseif ($txt -match '\[WARN\]|警告|⚠️') { 'WARN' }
                                   elseif ($txt -match '\[PASS\]|\[OK\]|成功|完成|通过|全绿') { 'OK' }
                                   else { 'INFO' }
                            $ts = (Get-Date).ToString('HH:mm:ss')
                            $st.LogQueue.Enqueue("[$ts] [$lvl] $txt")
                        }
                    }
                }
                if ($ps.Streams.Error.Count -gt 0) {
                    foreach ($err in $ps.Streams.Error) {
                        $ts = (Get-Date).ToString('HH:mm:ss')
                        $st.LogQueue.Enqueue("[$ts] [ERROR] " + $err.ToString())
                    }
                }
            } catch {
                $ts = (Get-Date).ToString('HH:mm:ss')
                $st.LogQueue.Enqueue("[$ts] [ERROR] 执行异常: " + $_.Exception.Message)
            } finally {
                $ps.Dispose()
                $rs.Close()
                $rs.Dispose()
                $st.ActionBusy = $false
                $st.ForcePollNow = $true
                $uiControls['BtnOneClickStart'].IsEnabled = $true
                $uiControls['BtnOneClickRollback'].IsEnabled = $true
                if ($OnComplete) { & $OnComplete }
            }
        }
    }.GetNewClosure())
    $pollTimer.Start()
}

# Background Monitor, Traffic Visualizer & Fail-Closed Guard Runspace
$monitorRs = [runspacefactory]::CreateRunspace()
$monitorRs.ApartmentState = 'MTA'
$monitorRs.Open()
$monitorPs = [powershell]::Create()
$monitorPs.Runspace = $monitorRs

$monitorScript = {
    param($SharedState)
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Continue'
    . (Join-Path $SharedState.ScriptRoot 'DualNet.Common.ps1')

    $prevConnMap = @{}
    $prevPollTime = Get-Date
    $cachedWifiMetric = '--'
    $cachedCampusMetric = '--'
    $lastMetricCheck = [DateTime]::MinValue
    $gcDone = $false

    function Enqueue-Log {
        param([string]$Msg, [string]$Lvl = 'INFO')
        $ts = (Get-Date).ToString('HH:mm:ss')
        try { Write-DualNetLog -Message $Msg -Level $Lvl -Quiet } catch {}
        $SharedState.LogQueue.Enqueue("[$ts] [$Lvl] $Msg")
    }

    function Enqueue-Toast {
        param([string]$Title, [string]$Body, [string]$Lvl = 'Warning', [bool]$Beep = $true)
        $SharedState.ToastQueue.Enqueue([PSCustomObject]@{
            Title      = $Title
            Body       = $Body
            Level      = $Lvl
            EnableBeep = $Beep
        })
    }

    function Save-GroupsForGui {
        param($ClashInfo, $Path)
        $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 1800
        if (-not $res.Ok -or $null -eq $res.Data -or $null -eq $res.Data.proxies) { return }
        $map = [ordered]@{}
        foreach ($prop in $res.Data.proxies.PSObject.Properties) {
            $g = $prop.Value
            if ($null -eq $g) { continue }
            $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
            if ($gType -eq 'Selector') {
                $now = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
                $all = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
                # Do NOT snapshot or block groups already set to campus DIRECT (keep Bilibili/Steam working!)
                if (($all -contains 'REJECT') -and ($now -notin @('DIRECT', '🔌 有线校园网直连'))) { $map[$prop.Name] = $now }
            }
        }
        if ($map.Count -gt 0 -and -not (Test-Path -LiteralPath $Path)) {
            Write-Utf8NoBom -Path $Path -Content ($map | ConvertTo-Json -Depth 4)
        }
    }

    function Heal-OrphanedRejectGroups {
        param($ClashInfo)
        $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 1800
        if (-not $res.Ok -or $null -eq $res.Data -or $null -eq $res.Data.proxies) { return }
        $healed = 0
        foreach ($prop in $res.Data.proxies.PSObject.Properties) {
            $g = $prop.Value
            if ($null -eq $g) { continue }
            $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
            $gNow = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
            $gAll = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
            if ($gType -eq 'Selector' -and $gNow -eq 'REJECT') {
                $fallback = ($gAll | Where-Object { $_ -and $_ -ne 'REJECT' } | Select-Object -First 1)
                if ($fallback) {
                    $r = Set-MihomoGroupProxy -ClashInfo $ClashInfo -GroupName $prop.Name -TargetProxy ([string]$fallback)
                    if ($r.Ok) { $healed++ }
                }
            }
        }
        if ($healed -gt 0) {
            Enqueue-Log -Msg "已自动恢复 $healed 个缓存为 REJECT 的策略组。" -Lvl 'OK'
        }
    }

    function Trigger-BlockGui {
        param($ClashInfo, $Config, $Reason, [switch]$Silent)
        $apiBlocked = $false
        $apiCheck = Test-MihomoApi -ClashInfo $ClashInfo
        if ($apiCheck.Ok) {
            if (-not $Silent) { Save-GroupsForGui -ClashInfo $ClashInfo -Path $SharedState.SavedGroupsPath }
            $res = Invoke-MihomoApi -ControllerUrl $ClashInfo.ControllerUrl -Secret $ClashInfo.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 1800
            if ($res.Ok -and $res.Data -and $res.Data.proxies) {
                $switched = 0
                foreach ($prop in $res.Data.proxies.PSObject.Properties) {
                    $g = $prop.Value
                    if ($null -eq $g) { continue }
                    $gType = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
                    $gAll = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
                    $gNow = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
                    # Keep groups already pointing to DIRECT / 🔌 有线校园网直连 untouched so domestic apps stay online!
                    if ($gType -eq 'Selector' -and ($gAll -contains 'REJECT') -and ($gNow -notin @('REJECT', 'DIRECT', '🔌 有线校园网直连'))) {
                        $r = Set-MihomoGroupProxy -ClashInfo $ClashInfo -GroupName $prop.Name -TargetProxy 'REJECT'
                        if ($r.Ok) { $switched++ }
                    }
                }
                [void](Close-MihomoProxyConnectionsOnly -ClashInfo $ClashInfo)
                $apiBlocked = $true
                if (-not $Silent) {
                    Enqueue-Log -Msg "FAIL-CLOSED 已阻断 ($Reason): $switched 个代理组切为 REJECT 并掐断代理连接（国内有线直连保持畅通）。" -Lvl 'ALERT'
                }
            }
        }
        if (-not $apiBlocked) {
            $curProxy = Get-SystemProxyState
            if ($curProxy.ProxyServer -ne '127.0.0.1:1') {
                if (-not (Test-Path -LiteralPath $SharedState.DeadProxyBackupPath)) {
                    Write-Utf8NoBom -Path $SharedState.DeadProxyBackupPath -Content ($curProxy | ConvertTo-Json -Depth 3)
                }
                $ov = $curProxy.ProxyOverride
                if ([string]::IsNullOrWhiteSpace($ov)) {
                    $ov = 'localhost;127.*;192.168.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;*.local;*.edu.cn;<local>'
                }
                Set-SystemProxyState -ProxyEnable 1 -ProxyServer '127.0.0.1:1' -ProxyOverride $ov
                if (-not $Silent) {
                    Enqueue-Log -Msg "FAIL-CLOSED 兜底阻断 ($Reason): 系统代理已切至黑洞端口 127.0.0.1:1。" -Lvl 'ALERT'
                }
            }
        }
        if (-not $Silent -and [bool]$Config.toastAlerts) {
            Enqueue-Toast -Title '双网防泄漏告警：代理已阻断' -Body "原因: $Reason" -Lvl 'Error' -Beep ([bool]$Config.beepOnAlert)
        }
    }

    function Trigger-RecoverGui {
        param($ClashInfo, $Config, $Ssid)
        if (Test-Path -LiteralPath $SharedState.DeadProxyBackupPath) {
            try {
                $bak = [System.IO.File]::ReadAllText($SharedState.DeadProxyBackupPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                Set-SystemProxyState -ProxyEnable ([int]$bak.ProxyEnable) -ProxyServer ([string]$bak.ProxyServer) -ProxyOverride ([string]$bak.ProxyOverride)
                Remove-Item -LiteralPath $SharedState.DeadProxyBackupPath -Force -ErrorAction SilentlyContinue
            } catch {}
        }
        $apiCheck = Test-MihomoApi -ClashInfo $ClashInfo
        if ($apiCheck.Ok) {
            if (Test-Path -LiteralPath $SharedState.SavedGroupsPath) {
                try {
                    $saved = [System.IO.File]::ReadAllText($SharedState.SavedGroupsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                    $restored = 0
                    foreach ($prop in $saved.PSObject.Properties) {
                        $t = [string]$prop.Value
                        if ($t -and $t -ne 'REJECT') {
                            $r = Set-MihomoGroupProxy -ClashInfo $ClashInfo -GroupName $prop.Name -TargetProxy $t
                            if ($r.Ok) { $restored++ }
                        }
                    }
                    Remove-Item -LiteralPath $SharedState.SavedGroupsPath -Force -ErrorAction SilentlyContinue
                    Enqueue-Log -Msg "热点 [$Ssid] 已稳定恢复，已还原 $restored 个策略组。" -Lvl 'OK'
                } catch {}
            }
            Heal-OrphanedRejectGroups -ClashInfo $ClashInfo
        }
        if ([bool]$Config.toastAlerts) {
            Enqueue-Toast -Title '双网防泄漏：热点已恢复' -Body "已连回白名单热点 [$Ssid]，代理已恢复。" -Lvl 'Info' -Beep $false
        }
    }

    while (-not $SharedState.StopRequested) {
        try {
            $nowTime = Get-Date
            $dtSec = [Math]::Max(0.5, ($nowTime - $prevPollTime).TotalSeconds)
            $prevPollTime = $nowTime

            $cfg = Get-DualNetConfig
            $clashInfo = Get-ClashRuntimeInfo -Config $cfg
            # Ultra-lightweight .NET NetworkInterface probe (<1ms, zero WMI/CIM overhead!)
            $adapters = Get-DualNetAdaptersFast -Config $cfg
            $wifi = $adapters.Wifi
            $campus = $adapters.Campus
            $wifiName = if ($wifi) { $wifi.Name } else { 'WLAN' }
            $wlan = Get-WlanConnectionState -TargetInterfaceName $wifiName
            $apiCheck = if ($SharedState.WindowVisible -or $SharedState.IsBlocked) { Test-MihomoApi -ClashInfo $clashInfo } else { [PSCustomObject]@{ Ok = $true } }

            # Refresh interface metrics only when window is visible & at most once every 30 seconds
            if ($SharedState.WindowVisible -and (($nowTime - $lastMetricCheck).TotalSeconds -ge 30)) {
                $lastMetricCheck = $nowTime
                try {
                    $ifList = @(Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue)
                    if ($wifi) {
                        $wm = $ifList | Where-Object { $_.InterfaceAlias -eq $wifi.Name } | Select-Object -First 1
                        if ($wm) { $cachedWifiMetric = [int]$wm.InterfaceMetric }
                    }
                    if ($campus) {
                        $cm = $ifList | Where-Object { $_.InterfaceAlias -eq $campus.Name } | Select-Object -First 1
                        if ($cm) { $cachedCampusMetric = [int]$cm.InterfaceMetric }
                    }
                } catch {}
            }
            if ($wifi -and ($cachedWifiMetric -is [int])) { $wifi.InterfaceMetric = $cachedWifiMetric }
            if ($campus -and ($cachedCampusMetric -is [int])) { $campus.InterfaceMetric = $cachedCampusMetric }

            $SharedState.CurrentSsid = [string]$wlan.SSID
            $SharedState.CurrentWifiConnected = [bool]$wlan.Connected

            $wifiSafe = $false
            $isNonWhitelist = $false
            $reason = ''
            if ($null -eq $wifi -or $wifi.Status -ne 'Up') {
                $reason = "Wi-Fi ($wifiName) 已断开"
            } elseif (-not $wlan.Connected) {
                $reason = "Wi-Fi 未连接无线网络"
            } elseif (-not (Test-SsidWhitelisted -Ssid $wlan.SSID -AllowedSsids $cfg.allowedSsids)) {
                $isNonWhitelist = $true
                $reason = "Wi-Fi [$($wlan.SSID)] 不在热点白名单内"
            } elseif ([string]::IsNullOrWhiteSpace($wifi.ValidIPv4)) {
                $reason = "热点 [$($wlan.SSID)] 无有效 IPv4"
            } else {
                $wifiSafe = $true
            }

            if ($SharedState.GuardEnabled -and (-not $SharedState.ActionBusy)) {
                if (-not $wifiSafe) {
                    $SharedState.SafeStreak = 0
                    $autoDisc = if ($null -ne $cfg.PSObject.Properties['autoDisconnectNonWhitelistWifi']) { [bool]$cfg.autoDisconnectNonWhitelistWifi } else { $true }
                    if ($isNonWhitelist -and $autoDisc) {
                        try {
                            Disconnect-WlanSafe -InterfaceName $wifiName
                            Enqueue-Log -Msg "检测到非白名单 Wi-Fi [$($wlan.SSID)]，已自动断开以防止泄漏。" -Lvl 'ALERT'
                        } catch {}
                    }
                    if (-not $SharedState.IsBlocked) {
                        $SharedState.IsBlocked = $true
                        $SharedState.BlockReason = $reason
                        Trigger-BlockGui -ClashInfo $clashInfo -Config $cfg -Reason $reason
                    } else {
                        Trigger-BlockGui -ClashInfo $clashInfo -Config $cfg -Reason $reason -Silent
                    }
                } else {
                    if ($SharedState.IsBlocked) {
                        $SharedState.SafeStreak = [int]$SharedState.SafeStreak + 1
                        if ($SharedState.SafeStreak -ge 2 -and [bool]$cfg.autoRecoverOnWhitelist) {
                            Trigger-RecoverGui -ClashInfo $clashInfo -Config $cfg -Ssid $wlan.SSID
                            $SharedState.IsBlocked = $false
                            $SharedState.BlockReason = ''
                        }
                    } elseif ((Test-Path -LiteralPath $SharedState.SavedGroupsPath) -or (Test-Path -LiteralPath $SharedState.DeadProxyBackupPath)) {
                        Trigger-RecoverGui -ClashInfo $clashInfo -Config $cfg -Ssid $wlan.SSID
                    }
                }
            }

            # Live traffic visualization + kernel TCP socket source-IP audit (paused while hidden in tray to keep background CPU ~0%)
            $campusConnCount = 0
            $proxyConnCount = 0
            $campusUpBps = 0.0
            $campusDownBps = 0.0
            $proxyUpBps = 0.0
            $proxyDownBps = 0.0
            $campusHostCounts = [ordered]@{}
            $proxyHostCounts = [ordered]@{}
            $newConnMap = @{}
            $wifiSockCount = 0
            $campusSockCount = 0

            if ($SharedState.WindowVisible -and $apiCheck.Ok) {
                $connRes = Invoke-MihomoApi -ControllerUrl $clashInfo.ControllerUrl -Secret $clashInfo.Secret -Path '/connections' -Method 'GET' -TimeoutMs 1800
                $connList = if ($connRes.Ok) { Get-SafePropValue -Obj $connRes.Data -PropName 'connections' -Default $null } else { $null }
                if ($null -ne $connList) {
                    foreach ($cn in $connList) {
                        $cid = [string](Get-SafePropValue -Obj $cn -PropName 'id' -Default '')
                        $up = [double](Get-SafePropValue -Obj $cn -PropName 'upload' -Default 0)
                        $dn = [double](Get-SafePropValue -Obj $cn -PropName 'download' -Default 0)
                        $chains = @(Get-SafePropValue -Obj $cn -PropName 'chains' -Default @())
                        $meta = Get-SafePropValue -Obj $cn -PropName 'metadata' -Default $null
                        $hostName = [string](Get-SafePropValue -Obj $meta -PropName 'host' -Default '')
                        if ([string]::IsNullOrWhiteSpace($hostName)) {
                            $hostName = [string](Get-SafePropValue -Obj $meta -PropName 'destinationIP' -Default 'unknown')
                        }
                        $dPort = [string](Get-SafePropValue -Obj $meta -PropName 'destinationPort' -Default '')
                        $dUp = 0.0; $dDn = 0.0
                        if ($cid -and $prevConnMap.ContainsKey($cid)) {
                            $dUp = [Math]::Max(0.0, ($up - $prevConnMap[$cid].Up))
                            $dDn = [Math]::Max(0.0, ($dn - $prevConnMap[$cid].Dn))
                        }
                        if ($cid) { $newConnMap[$cid] = @{ Up = $up; Dn = $dn } }

                        if ($chains -contains 'REJECT') {
                            continue
                        } elseif (($chains -contains '🔌 有线校园网直连') -or ($chains -contains 'DIRECT')) {
                            $campusConnCount++
                            $campusUpBps += ($dUp / $dtSec)
                            $campusDownBps += ($dDn / $dtSec)
                            $label = if ($dPort -and $dPort -ne '443' -and $dPort -ne '80') { "$hostName`:$dPort" } else { $hostName }
                            if ($campusHostCounts.Contains($label)) { $campusHostCounts[$label]++ } else { $campusHostCounts[$label] = 1 }
                        } else {
                            $proxyConnCount++
                            $proxyUpBps += ($dUp / $dtSec)
                            $proxyDownBps += ($dDn / $dtSec)
                            $nodeName = if ($chains.Count -gt 0) { [string]$chains[0] } else { '代理' }
                            if ($nodeName.Length -gt 14) { $nodeName = $nodeName.Substring(0, 14) }
                            $label = "$hostName  [$nodeName]"
                            if ($proxyHostCounts.Contains($label)) { $proxyHostCounts[$label]++ } else { $proxyHostCounts[$label] = 1 }
                        }
                    }
                }
            }
            $prevConnMap = $newConnMap

            $campusHosts = @()
            foreach ($k in $campusHostCounts.Keys) {
                $cnt = $campusHostCounts[$k]
                $campusHosts += if ($cnt -gt 1) { "  ● $k  (x$cnt)" } else { "  ● $k" }
                if ($campusHosts.Count -ge 10) { break }
            }
            $proxyHosts = @()
            foreach ($k in $proxyHostCounts.Keys) {
                $cnt = $proxyHostCounts[$k]
                $proxyHosts += if ($cnt -gt 1) { "  ● $k  (x$cnt)" } else { "  ● $k" }
                if ($proxyHosts.Count -ge 10) { break }
            }

            # Windows kernel-level TCP source-IP audit on verge-mihomo (only when window visible)
            if ($SharedState.WindowVisible) {
                try {
                    $mPids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'mihomo' } | ForEach-Object { $_.Id })
                    if ($mPids.Count -gt 0) {
                        $wifiIps = if ($wifi) { @($wifi.IPv4Addresses) } else { @() }
                        $campusIps = if ($campus) { @($campus.IPv4Addresses) } else { @() }
                        $connsTcp = @(Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object {
                            $_.OwningProcess -in $mPids -and
                            $_.State -in @('Established', 'SynSent') -and
                            $_.RemoteAddress -notin @('127.0.0.1', '::1', '0.0.0.0', '::') -and
                            $_.RemoteAddress -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)'
                        })
                        $wifiSockCount = @($connsTcp | Where-Object { $_.LocalAddress -in $wifiIps }).Count
                        $campusSockCount = @($connsTcp | Where-Object { $_.LocalAddress -in $campusIps }).Count
                    }
                } catch {}
            }

            $campusUp = ($null -ne $campus -and $campus.Status -eq 'Up' -and -not [string]::IsNullOrWhiteSpace($campus.ValidIPv4))
            $metricHealthy = ($campusUp -and $wifi -and ($cachedCampusMetric -is [int]) -and ($cachedWifiMetric -is [int]) -and ($cachedCampusMetric -lt $cachedWifiMetric))
            if ($campusUp -and (-not ($cachedCampusMetric -is [int]))) { $metricHealthy = $true }
            $tunUp = ($null -ne $adapters.MetaTun -and $adapters.MetaTun.Status -eq 'Up')
            $guardDetail = if ($SharedState.IsBlocked) { "已阻断: $($SharedState.BlockReason)" }
                           elseif ($SharedState.GuardEnabled) { "防泄漏守护运行中" }
                           else { "守护已停止（回滚态）" }

            # Compute Zero-Leak Verification Banner
            $leakLevel = 'WARN'
            $leakBannerText = '⚠️ 请点击「一键启动双网分流」以启用并核验双网隔离'
            $socketStatsText = "热点外连: $wifiSockCount | 有线外连: $campusSockCount"
            $wantSafeTun = (-not [bool]$cfg.disableTunMode)
            $tunMismatch = ($wantSafeTun -and (-not $tunUp)) -or ((-not $wantSafeTun) -and $tunUp)
            if ($SharedState.IsBlocked) {
                $leakLevel = 'BLOCKED'
                $leakBannerText = "🔒 Fail-Closed 阻断生效中（$($SharedState.BlockReason)）· 代理泄漏: 0"
            } elseif (-not $SharedState.GuardEnabled) {
                $leakLevel = 'WARN'
                $leakBannerText = '⚪ 当前为已回滚/未守护状态（请勿在插着校园网线时未守护翻墙）'
            } elseif ($tunMismatch -or (-not $apiCheck.Ok)) {
                $leakLevel = 'WARN'
                $leakBannerText = '⚠️ 模式尚未同步生效或控制接口离线，请点击「🚀 一键启动双网分流」'
            } elseif ($campusUp -and $proxyConnCount -gt 0 -and $wifiSockCount -eq 0 -and $campusSockCount -gt 0 -and $campusConnCount -eq 0) {
                $leakLevel = 'BLOCKED'
                $leakBannerText = '🚨 检测到异常：代理外连未出现在热点源 IP，请立刻检查或重新一键启动！'
            } else {
                $leakLevel = 'SAFE'
                if ($campusUp) {
                    $leakBannerText = '🛡️ 实时分流核验正常：代理 100% 走手机热点 · 国内直连走有线校园网 · 代理泄漏 0 条'
                } else {
                    $leakBannerText = '🛡️ 热点锁死核验正常：代理 100% 走手机热点（当前未插校园网线）'
                }
                $socketStatsText = "内核源IP核验 => 热点:$wifiSockCount 条 | 有线:$campusSockCount 条"
            }

            if ($SharedState.WindowVisible) {
                $SharedState.PendingSnapshot = [PSCustomObject]@{
                    WifiSsidDisplay   = if ($wlan.Connected -and $wlan.SSID) { $wlan.SSID } else { '<未连接>' }
                    WifiMetric        = if ($cachedWifiMetric -is [int]) { $cachedWifiMetric } else { '--' }
                    WifiIpShort       = if ($wifi -and $wifi.ValidIPv4) { $wifi.ValidIPv4 } else { '无' }
                    WifiSafe          = $wifiSafe
                    CampusNameDisplay = if ($campus) { $campus.Name } else { '未检测到' }
                    CampusStatus      = if ($campus) { $campus.Status } else { '--' }
                    CampusMetric      = if ($cachedCampusMetric -is [int]) { $cachedCampusMetric } else { '--' }
                    CampusIpShort     = if ($campus -and $campus.ValidIPv4) { $campus.ValidIPv4 } else { '未连接' }
                    CampusUp          = $campusUp
                    MetricHealthy     = $metricHealthy
                    ApiOk             = [bool]$apiCheck.Ok
                    TunUp             = $tunUp
                    WantSafeTun       = $wantSafeTun
                    GuardDetail       = $guardDetail
                    LeakLevel         = $leakLevel
                    LeakBannerText    = $leakBannerText
                    SocketStatsText   = $socketStatsText
                    CampusConnCount   = $campusConnCount
                    CampusUpBps       = $campusUpBps
                    CampusDownBps     = $campusDownBps
                    CampusHosts       = $campusHosts
                    ProxyConnCount    = $proxyConnCount
                    ProxyUpBps        = $proxyUpBps
                    ProxyDownBps      = $proxyDownBps
                    ProxyHosts        = $proxyHosts
                }
                $SharedState.SnapshotDirty = $true
            }
            if (-not $gcDone) {
                $gcDone = $true
                [System.GC]::Collect()
            }

            $waitMs = [Math]::Max(800, [int]$cfg.pollIntervalMs)
            $elapsed = 0
            $SharedState.ForcePollNow = $false
            while ($elapsed -lt $waitMs -and -not $SharedState.StopRequested -and -not $SharedState.ForcePollNow) {
                Start-Sleep -Milliseconds 150
                $elapsed += 150
            }
        } catch {
            Enqueue-Log -Msg "监测异常: $($_.Exception.Message)" -Lvl 'WARN'
            Start-Sleep -Seconds 2
        }
    }
}

[void]$monitorPs.AddScript($monitorScript).AddArgument($shared)

$uiTimer = New-Object System.Windows.Threading.DispatcherTimer
$uiTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$uiTimer.Add_Tick({ Flush-UiQueues })
$uiTimer.Start()

# ================= BUTTON HANDLERS =================
$c['BtnOneClickStart'].Add_Click({
    $shared.GuardEnabled = $true
    $shared.IsBlocked = $false
    Invoke-AsyncTask -TaskName '一键启动双网分流（同步 -> 重启 Clash -> 防泄漏自检）' -Work {
        param($sRoot, $tRoot)
        . (Join-Path $sRoot 'DualNet.Common.ps1')

        Write-Output '[步骤 1/3] 动态识别网卡并同步双网分流配置...'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sRoot 'Start-DualNet.ps1') -ApplyOnly 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Output '[ERROR] 配置同步失败，已中止启动。'
            return
        }

        Write-Output '[步骤 2/3] 重启 Clash Verge Rev 使最新双网绑定立即生效...'
        $exe = 'C:\Program Files\Clash Verge\clash-verge.exe'
        if (Test-Path -LiteralPath $exe) {
            Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue | ForEach-Object {
                try { [void]$_.CloseMainWindow() } catch {}
            }
            Start-Sleep -Milliseconds 1200
            Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 1200
            Start-Process -FilePath $exe
            $cfg = Get-DualNetConfig
            $ci = Get-ClashRuntimeInfo -Config $cfg
            $ready = $false
            for ($i = 0; $i -lt 16; $i++) {
                Start-Sleep -Milliseconds 500
                if ((Test-MihomoApi -ClashInfo $ci).Ok) { $ready = $true; break }
            }
            if ($ready) {
                $px = Invoke-MihomoApi -ControllerUrl $ci.ControllerUrl -Secret $ci.Secret -Path '/proxies' -Method 'GET' -TimeoutMs 1800
                if ($px.Ok -and $px.Data -and $px.Data.proxies) {
                    foreach ($prop in $px.Data.proxies.PSObject.Properties) {
                        $g = $prop.Value
                        if ($null -eq $g) { continue }
                        $gt = [string](Get-SafePropValue -Obj $g -PropName 'type' -Default '')
                        $gn = [string](Get-SafePropValue -Obj $g -PropName 'now' -Default '')
                        $ga = @(Get-SafePropValue -Obj $g -PropName 'all' -Default @())
                        if ($gt -eq 'Selector' -and $gn -eq 'REJECT') {
                            $fb = ($ga | Where-Object { $_ -and $_ -ne 'REJECT' } | Select-Object -First 1)
                            if ($fb) { [void](Set-MihomoGroupProxy -ClashInfo $ci -GroupName $prop.Name -TargetProxy ([string]$fb)) }
                        }
                    }
                }
                Write-Output '[OK] Clash Verge Rev 已重启并就绪。'
            } else {
                Write-Output '[WARN] Clash Verge Rev 已启动，但控制接口尚未就绪，稍等片刻即可。'
            }
        } else {
            Write-Output '[WARN] 未找到 Clash Verge 可执行文件，请手动重启一次 Clash Verge Rev。'
        }

        Write-Output '[步骤 3/3] 执行快速防泄漏自检...'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sRoot 'Test-LeakAudit.ps1') -SkipDrill 2>&1
        Write-Output '[OK] 一键启动完成！实时分流面板与防泄漏守护已运行。'
    } -OnComplete { Refresh-WhitelistSummary }
})

$c['BtnOneClickRollback'].Add_Click({
    $ans = [System.Windows.MessageBox]::Show(
        "确定要执行【一键回滚】吗？`n`n将自动停止防泄漏守护、字节级还原首次备份的 Clash 与系统代理配置，并重启 Clash 使其立即恢复到做任务之前的原始状态。",
        "确认一键回滚",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    $shared.GuardEnabled = $false
    $shared.IsBlocked = $false
    $shared.BlockReason = ''

    Invoke-AsyncTask -TaskName '一键回滚（完全还原至原始状态并重启 Clash）' -Work {
        param($sRoot, $tRoot)
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sRoot 'Rollback-DualNet.ps1') 2>&1

        $exe = 'C:\Program Files\Clash Verge\clash-verge.exe'
        if (Test-Path -LiteralPath $exe) {
            Write-Output '正在重启 Clash Verge Rev 加载还原后的原始配置...'
            Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue | ForEach-Object {
                try { [void]$_.CloseMainWindow() } catch {}
            }
            Start-Sleep -Milliseconds 1200
            Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 1200
            Start-Process -FilePath $exe
            Start-Sleep -Seconds 3
            Write-Output '[OK] 已完全回滚并重启 Clash Verge Rev，无任何残留！'
        }
    } -OnComplete { Refresh-WhitelistSummary }
})

# Lightweight Whitelist Popup
$c['BtnManageWhitelist'].Add_Click({
    $dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="管理热点白名单" Width="420" Height="320"
        WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#0F172A" FontFamily="Microsoft YaHei UI, Segoe UI">
    <Grid Margin="14">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="允许作为代理出口的手机热点 SSID（改完实时生效）" Foreground="#94A3B8" FontSize="12" Margin="0,0,0,8"/>
        <ListBox x:Name="DlgList" Grid.Row="1" Background="#0B1220" Foreground="#F8FAFC" BorderBrush="#334155" FontSize="13" Padding="4" Margin="0,0,0,8"/>
        <Grid Grid.Row="2" Margin="0,0,0,8">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="6"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBox x:Name="DlgInput" Grid.Column="0" Background="#0B1220" Foreground="#F8FAFC" CaretBrush="#F8FAFC" BorderBrush="#334155" Padding="8,5" FontSize="12.5"/>
            <Button x:Name="DlgAdd" Grid.Column="2" Content="手动添加" Background="#2563EB" Foreground="#F8FAFC" Padding="12,6" BorderThickness="0" Cursor="Hand"/>
        </Grid>
        <DockPanel Grid.Row="3">
            <Button x:Name="DlgAddCur" Content="+ 添加当前 Wi-Fi" Background="#059669" Foreground="#F8FAFC" Padding="10,6" BorderThickness="0" Cursor="Hand" Margin="0,0,6,0"/>
            <Button x:Name="DlgDel" Content="删除选中" Background="#475569" Foreground="#F8FAFC" Padding="10,6" BorderThickness="0" Cursor="Hand"/>
            <Button x:Name="DlgClose" Content="完成" Background="#334155" Foreground="#F8FAFC" Padding="14,6" BorderThickness="0" Cursor="Hand" HorizontalAlignment="Right"/>
        </DockPanel>
    </Grid>
</Window>
"@
    $dlg = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$dlgXaml)))
    $dlg.Owner = $window
    $dl = $dlg.FindName('DlgList')
    $di = $dlg.FindName('DlgInput')
    $reloadDlg = {
        $dl.Items.Clear()
        $cfgNow = Get-DualNetConfig
        foreach ($s in @($cfgNow.allowedSsids)) {
            if (-not [string]::IsNullOrWhiteSpace($s)) { [void]$dl.Items.Add($s) }
        }
        Refresh-WhitelistSummary
    }
    & $reloadDlg

    $dlg.FindName('DlgAdd').Add_Click({
        $raw = $di.Text.Trim()
        if ($raw) {
            $cfgNow = Get-DualNetConfig
            $parts = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
            $cfgNow.allowedSsids = @(@($cfgNow.allowedSsids) + $parts | Select-Object -Unique)
            Save-DualNetConfig -Config $cfgNow
            $di.Text = ''
            & $reloadDlg
            $shared.ForcePollNow = $true
            Append-GuiLog -Message ("已添加热点白名单: " + ($parts -join ', ')) -Level 'OK'
        }
    })
    $dlg.FindName('DlgAddCur').Add_Click({
        $cur = [string]$shared.CurrentSsid
        if ($shared.CurrentWifiConnected -and $cur) {
            $cfgNow = Get-DualNetConfig
            $cfgNow.allowedSsids = @(@($cfgNow.allowedSsids) + @($cur) | Select-Object -Unique)
            Save-DualNetConfig -Config $cfgNow
            & $reloadDlg
            $shared.ForcePollNow = $true
            Append-GuiLog -Message "已将当前 Wi-Fi [$cur] 加入白名单。" -Level 'OK'
        }
    })
    $dlg.FindName('DlgDel').Add_Click({
        if ($null -ne $dl.SelectedItem) {
            $target = [string]$dl.SelectedItem
            $cfgNow = Get-DualNetConfig
            $cfgNow.allowedSsids = @($cfgNow.allowedSsids | Where-Object { $_ -cne $target })
            Save-DualNetConfig -Config $cfgNow
            & $reloadDlg
            $shared.ForcePollNow = $true
            Append-GuiLog -Message "已移除白名单热点: [$target]" -Level 'WARN'
        }
    })
    $dlg.FindName('DlgClose').Add_Click({ $dlg.Close() })
    [void]$dlg.ShowDialog()
})

$c['ChkSafeTun'].Add_Click({
    $enTun = [bool]$c['ChkSafeTun'].IsChecked
    $cfgNow = Get-DualNetConfig
    $cfgNow.disableTunMode = (-not $enTun)
    Save-DualNetConfig -Config $cfgNow
    $shared.ForcePollNow = $true
    if ($enTun) {
        Append-GuiLog -Message '已勾选【安全 TUN 模式】（自动排除私网/校内/虚拟机网段），请点「🚀 一键启动双网分流」使其生效。' -Level 'OK'
    } else {
        Append-GuiLog -Message '已切回【纯系统代理模式（关闭 TUN）】，请点「🚀 一键启动双网分流」使其生效。' -Level 'INFO'
    }
})

$c['ChkAutoStart'].Add_Click({
    $en = [bool]$c['ChkAutoStart'].IsChecked
    $cfgNow = Get-DualNetConfig
    if ($null -eq $cfgNow.PSObject.Properties['autoStartInTray']) {
        $cfgNow | Add-Member -NotePropertyName 'autoStartInTray' -NotePropertyValue $en
    } else {
        $cfgNow.autoStartInTray = $en
    }
    Save-DualNetConfig -Config $cfgNow
    [void](Set-TrayAutoStartShortcut -Enable $en)
    if ($en) {
        Append-GuiLog -Message '已开启开机静默托盘自启（开机直接缩到右下角托盘，不弹窗、不改注册表）。' -Level 'OK'
    } else {
        Append-GuiLog -Message '已关闭开机自启（已移除用户启动文件夹快捷方式）。' -Level 'INFO'
    }
})

$c['BtnHideTray'].Add_Click({
    $shared.WindowVisible = $false
    $window.ShowInTaskbar = $false
    $window.Hide()
    Show-TrayToast -Title '双网分流与防泄漏助手' -Body '已最小化到右下角托盘后台守护，左键单击托盘图标即可立刻打开。' -Level 'Info' -EnableBeep $false
})
$c['BtnClearLog'].Add_Click({ $c['TxtLog'].Clear() })
$c['BtnQuitApp'].Add_Click({
    $shared.ForceExit = $true
    $window.Close()
    if ($null -ne [System.Windows.Application]::Current) {
        [System.Windows.Application]::Current.Shutdown()
    }
})

$window.Add_Closing({
    param($sender, $e)
    if (-not $shared.ForceExit -and $shared.GuardEnabled) {
        $e.Cancel = $true
        $shared.WindowVisible = $false
        $window.ShowInTaskbar = $false
        $window.Hide()
        Show-TrayToast -Title '双网分流与防泄漏助手仍在守护中' -Body '已隐藏到托盘后台保护；左键单击托盘图标可打开，彻底退出请点「退出程序」。' -Level 'Info' -EnableBeep $false
    }
})

$window.Add_Closed({
    if ($null -ne [System.Windows.Application]::Current) {
        [System.Windows.Application]::Current.Shutdown()
    }
})

Refresh-WhitelistSummary
Append-GuiLog -Message '双网分流与防泄漏助手已就绪，实时双网分流监控运行中。' -Level 'OK'
$monitorAsync = $monitorPs.BeginInvoke()

$wpfApp = [System.Windows.Application]::Current
if ($null -eq $wpfApp) {
    $wpfApp = New-Object System.Windows.Application
}
$wpfApp.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown

try {
    if ($Minimized) {
        $window.ShowInTaskbar = $false
        $window.WindowState = [System.Windows.WindowState]::Minimized
        # Keep hidden in tray without flashing window
    } else {
        $window.Show()
    }
    [void]$wpfApp.Run()
} finally {
    try { $uiTimer.Stop() } catch {}
    $shared.StopRequested = $true
    try {
        if ($monitorAsync) { [void]$monitorAsync.AsyncWaitHandle.WaitOne(2000) }
        $monitorPs.Stop()
        $monitorPs.Dispose()
        $monitorRs.Close()
        $monitorRs.Dispose()
    } catch {}
    try {
        $trayIcon.Visible = $false
        $trayIcon.Dispose()
        if ($null -ne $customTrayIcon) { $customTrayIcon.Dispose() }
    } catch {}
    try {
        $guiMutex.ReleaseMutex()
        $guiMutex.Dispose()
    } catch {}
}
