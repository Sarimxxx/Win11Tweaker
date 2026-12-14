#requires -Version 5.1
# =====================================================================
#  Win11 Tweaker — каталог твиков (данные)
#  Reg: @{P=путь; N=имя; On=значение «применено»; Off=значение по умолчанию ('<del>' = удалить, $null = не трогать)}
#  Svc: @{N=служба; On=режим «применено»; Off=режим по умолчанию}
#  Task: полные пути задач (применено = Disabled)      Appx: пакеты (применено = удалены)
#  Rec = входит в «Рекомендуемое»; NoRevertAll = «Откатить всё» не трогает (наш вариант = стандарт Windows)
# =====================================================================

$script:TwCategories = [ordered]@{
    security    = (Get-TwText 'cat.security')
    performance = (Get-TwText 'cat.performance')
    games       = (Get-TwText 'cat.games')
    privacy     = (Get-TwText 'cat.privacy')
    interface   = (Get-TwText 'cat.interface')
    explorer    = (Get-TwText 'cat.explorer')
    services    = (Get-TwText 'cat.services')
    tasks       = (Get-TwText 'cat.tasks')
    apps        = (Get-TwText 'cat.apps')
}

function New-TwRegistrySpec([string]$P, [string]$N, $On, $Off, [string]$T = 'DWord') { @{ P = $P; N = $N; On = $On; Off = $Off; T = $T } }
function New-TwServiceSpec([string]$N, [string]$On, [string]$Off) { @{ N = $N; On = $On; Off = $Off } }

$D = $script:D
$ADV  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$CDM  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$CLS  = 'HKCU:\Software\Classes\CLSID'
$BGA  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'
$GPU  = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'

# ---------------------------------------------------------- помощники
function Get-TwDxSettings {
    $cur = Get-TwRegValue $GPU 'DirectXUserGlobalSettings'
    $map = [ordered]@{}
    if ($cur -is [string] -and $cur -ne $D) {
        foreach ($kv in ($cur -split ';')) { if ($kv -match '^\s*([^=]+)=(.*)$') { $map[$Matches[1].Trim()] = $Matches[2] } }
    }
    return $map
}
function Set-TwDxSetting([string]$Key, $Value) {
    $map = Get-TwDxSettings
    if ($null -eq $Value) { $map.Remove($Key) } else { $map[$Key] = [string]$Value }
    $s = (@($map.Keys) | ForEach-Object { "$_=$($map[$_])" }) -join ';'
    if ($s) { Set-TwRegValue $GPU 'DirectXUserGlobalSettings' ($s + ';') 'String' }
    else { Set-TwRegValue $GPU 'DirectXUserGlobalSettings' $D }
}

function Find-TwSteamGame([string]$Relative) {
    $steam = Get-TwRegValue 'HKCU:\Software\Valve\Steam' 'SteamPath'
    if ($steam -eq $script:D) { $steam = Get-TwRegValue 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' 'InstallPath' }
    if ($steam -notmatch '^[a-z]:[\\/]') { return $null }
    $steam = $steam.Replace('/', '\')
    $libs = @($steam)
    $vdf = "$steam\steamapps\libraryfolders.vdf"
    if (Test-Path -LiteralPath $vdf -PathType Leaf) {
        $data = Get-Content -LiteralPath $vdf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        foreach ($m in [regex]::Matches([string]$data, '"path"\s+"([^"]+)"')) {
            $lib = $m.Groups[1].Value.Replace('\\', '\')
            if ($lib -match '^[a-z]:\\') { $libs += $lib }
        }
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $path = "$lib\steamapps\common\$Relative"
        if (Test-Path -LiteralPath $path -PathType Leaf -ErrorAction SilentlyContinue) { return $path }
    }
    return $null
}

$script:TwWin10 = (Get-TwSystemInfo -PlatformOnly).Os -eq 'Win10'

function Test-TwGraphics {
    if (-not $script:TwCache.ContainsKey('Graphics')) {
        $script:TwCache.Graphics = @(Get-TwGraphicsControllers | Where-Object {
            $_.PNPDeviceID -like 'PCI\*' -and $_.DriverVersion -and $_.ConfigManagerErrorCode -eq 0
        })
    }
    return ($script:TwCache.Graphics.Count -gt 0)
}

function Get-TwPowerState {
    Initialize-TwNative
    $text = [string](& powercfg.exe /getactivescheme 2>$null)
    if ($LASTEXITCODE -ne 0 -or $text -notmatch '[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}') { throw (Get-TwText 'power.unavailable') }
    $scheme = $Matches[0]
    $overlay = [guid]::Empty
    if ([TwNative]::PowerGetActualOverlayScheme([ref]$overlay) -ne 0) { throw (Get-TwText 'power.unavailable') }
    return @{ Scheme = $scheme; Overlay = $overlay.ToString() }
}

function Set-TwPowerState([guid]$Scheme, [guid]$Overlay) {
    if ((& powercfg.exe /list | Out-String) -notmatch [regex]::Escape($Scheme.ToString())) { throw (Get-TwText 'power.unavailable') }
    & powercfg.exe /setactive $Scheme.ToString() | Out-Null
    if ($LASTEXITCODE -ne 0 -or [TwNative]::PowerSetActiveOverlayScheme($Overlay) -ne 0) { throw (Get-TwText 'power.unavailable') }
}

$script:TwBalanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:TwOverlay = 'ded574b5-45a0-4f42-8737-46345c09c238'
$script:TwPowerFile = Join-Path $script:TwBackupDir 'power-before.json'

$script:TwBgAllow = 'WhatsApp', 'Telegram', 'GalaxyBuds', 'YourPhone', 'CrossDevice', 'GamingApp', 'WindowsStore'
function Get-TwBgPackages {
    Get-TwAppxPackages | Where-Object {
        -not $_.IsFramework -and -not $_.NonRemovable -and ([string]$_.SignatureKind -in 'Store', 'Developer')
    }
}
function Test-TwBgAllowed($Pkg) { foreach ($a in $script:TwBgAllow) { if ($Pkg.Name -like "*$a*") { return $true } }; return $false }

function Set-TwMouseAccel([bool]$On) {
    Initialize-TwNative
    $p = if ($On) { [int[]](6, 10, 1) } else { [int[]](0, 0, 0) }
    [void][TwNative]::SystemParametersInfo(0x0004, 0, $p, 3)
}

$script:TwOneDrive = @("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe",
    "$([Environment]::GetFolderPath('ProgramFilesX86'))\Microsoft OneDrive\OneDrive.exe") |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1

# ============================================================ КАТАЛОГ
$script:TwCatalog = @(

# ---------------------------------------------------------- Безопасность
@{ Id = 'sec.defender'; Cat = 'security'; Rec = $false; NoRevertAll = $true; EnableOnly = $true; Risk = 'Security'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'sec.defender.why'); Tags = @('defender', 'realtime')
   Name = (Get-TwText 'sec.defender.name')
   Desc = (Get-TwText 'sec.defender.desc')
   Available = { [bool](Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) -and [bool](Get-Command Set-MpPreference -ErrorAction SilentlyContinue) }
   Test = {
       $st = Get-TwDefenderStatus
       $st.RealTimeProtectionEnabled -and $st.BehaviorMonitorEnabled
   }
   Apply = { Enable-TwDefender }
   Revert = { throw (Get-TwText 'guard.enableOnly') } }

@{ Id = 'sec.cloud'; Cat = 'security'; Rec = $false; NoRevertAll = $true; EnableOnly = $true; Risk = 'Security'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'sec.cloud.why'); Tags = @('defender', 'cloud')
   Name = (Get-TwText 'sec.cloud.name')
   Desc = (Get-TwText 'sec.cloud.desc')
   Available = { [bool](Get-Command Get-MpPreference -ErrorAction SilentlyContinue) -and [bool](Get-Command Set-MpPreference -ErrorAction SilentlyContinue) }
   Test = { (Get-MpPreference -ErrorAction Stop).MAPSReporting -ne 0 }
   Apply = { Enable-TwCloudProtection }
   Revert = { throw (Get-TwText 'guard.enableOnly') } }

@{ Id = 'sec.fileext'; Cat = 'security'; Rec = $true; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'sec.fileext.why'); Tags = @('explorer', 'extensions')
   Name = (Get-TwText 'sec.fileext.name')
   Desc = (Get-TwText 'sec.fileext.desc')
   Reg = @(New-TwRegistrySpec $ADV 'HideFileExt' 0 1) }

@{ Id = 'sec.autorun'; Cat = 'security'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'sec.autorun.why'); Tags = @('drives', 'autorun')
   Name = (Get-TwText 'sec.autorun.name')
   Desc = (Get-TwText 'sec.autorun.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun' 255 $D) }

# ------------------------------------------------------ Производительность
@{ Id = 'perf.power'; Cat = 'performance'; Rec = $false; NoRevertAll = $true; Risk = 'Caution'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'perf.power.why'); Tags = @('power', 'cpu')
   Name = (Get-TwText 'perf.power.name')
   Desc = (Get-TwText 'perf.power.desc')
   Available = {
       $null = Get-TwPowerState
       ((& powercfg.exe /list | Out-String) -match $script:TwBalanced) -and
           (Test-TwRegKey "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$script:TwOverlay")
   }
   Test = {
       $power = Get-TwPowerState
       $power.Scheme -eq $script:TwBalanced -and $power.Overlay -eq $script:TwOverlay
   }
   Apply = {
       $old = Get-TwPowerState
       Write-TwJson $script:TwPowerFile $old
       try { Set-TwPowerState $script:TwBalanced $script:TwOverlay }
       catch { Set-TwPowerState $old.Scheme $old.Overlay; throw }
   }
   Revert = {
       $old = Get-Content -LiteralPath $script:TwPowerFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
       Set-TwPowerState $old.Scheme $old.Overlay
   } }

@{ Id = 'perf.hibernate'; Cat = 'performance'; Rec = $true; NoRevertAll = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'perf.hibernate.why'); Tags = @('power', 'sleep')
   Name = (Get-TwText 'perf.hibernate.name')
   Desc = (Get-TwText 'perf.hibernate.desc')
   Test = { (Get-TwRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled') -eq 1 }
   Apply = {
       $fs = Get-TwRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
       & powercfg.exe /hibernate on | Out-Null
       if ($fs -eq 0) { Set-TwRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 }
   }
   Revert = { & powercfg.exe /hibernate off | Out-Null } }

@{ Id = 'perf.faststartup'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'perf.faststartup.why'); Tags = @('power', 'boot')
   Name = (Get-TwText 'perf.faststartup.name')
   Desc = (Get-TwText 'perf.faststartup.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 1) }

@{ Id = 'perf.menudelay'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Latency'; Reboot = 'None'
   Why = (Get-TwText 'perf.menudelay.why'); Tags = @('menus', 'desktop')
   Name = (Get-TwText 'perf.menudelay.name')
   Desc = (Get-TwText 'perf.menudelay.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' '20' '400' 'String')
   Apply = { Initialize-TwNative; [void][TwNative]::SystemParametersInfoPtr(0x006B, 20, [IntPtr]::Zero, 3) }
   Revert = { Initialize-TwNative; [void][TwNative]::SystemParametersInfoPtr(0x006B, 400, [IntPtr]::Zero, 3) } }

@{ Id = 'perf.wallpaper'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'perf.wallpaper.why'); Tags = @('desktop', 'jpeg')
   Name = (Get-TwText 'perf.wallpaper.name')
   Desc = (Get-TwText 'perf.wallpaper.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Control Panel\Desktop' 'JPEGImportQuality' 100 $D) }

@{ Id = 'perf.transparency'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'perf.transparency.why'); Tags = @('effects', 'desktop')
   Name = (Get-TwText 'perf.transparency.name')
   Desc = (Get-TwText 'perf.transparency.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0 1) }

@{ Id = 'perf.animations'; Cat = 'performance'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'Logoff'
   Why = (Get-TwText 'perf.animations.why'); Tags = @('desktop', 'animations')
   Name = (Get-TwText 'perf.animations.name')
   Desc = (Get-TwText 'perf.animations.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' '1' 'String'), (New-TwRegistrySpec $ADV 'TaskbarAnimations' 0 1)) }

@{ Id = 'perf.startupdelay'; Cat = 'performance'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'Logoff'
   Why = (Get-TwText 'perf.startupdelay.why'); Tags = @('startup', 'logon')
   Name = (Get-TwText 'perf.startupdelay.name')
   Desc = (Get-TwText 'perf.startupdelay.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 $D) }

@{ Id = 'perf.edge'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'perf.edge.why'); Tags = @('edge', 'background')
   Available = {
       (Test-Path -LiteralPath "$([Environment]::GetFolderPath('ProgramFilesX86'))\Microsoft\Edge\Application\msedge.exe") -or
       (Test-Path -LiteralPath "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe")
   }
   Name = (Get-TwText 'perf.edge.name')
   Desc = (Get-TwText 'perf.edge.desc')
   Reg = @((New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0 $D), (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0 $D)) }

@{ Id = 'perf.bgsmart'; Cat = 'performance'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'perf.bgsmart.why'); Tags = @('appx', 'background')
   Name = (Get-TwText 'perf.bgsmart.name')
   Desc = (Get-TwText 'perf.bgsmart.desc')
   Test = {
       if ((Get-TwRegValue $BGA 'GlobalUserDisabled') -eq 1) { return $false }
       foreach ($p in Get-TwBgPackages) {
           $dis = (Get-TwRegValue "$BGA\$($p.PackageFamilyName)" 'Disabled') -eq 1
           if ((Test-TwBgAllowed $p) -eq $dis) { return $false }
       }
       return $true
   }
   Apply = {
       Set-TwRegValue $BGA 'GlobalUserDisabled' 0
       foreach ($p in Get-TwBgPackages) {
           $k = "$BGA\$($p.PackageFamilyName)"
           if (Test-TwBgAllowed $p) { Set-TwRegValue $k 'Disabled' $D; Set-TwRegValue $k 'DisabledByUser' $D }
           else { Set-TwRegValue $k 'Disabled' 1; Set-TwRegValue $k 'DisabledByUser' 1 }
       }
   }
   Revert = {
       Set-TwRegValue $BGA 'GlobalUserDisabled' $D
       foreach ($p in Get-TwBgPackages) { $k = "$BGA\$($p.PackageFamilyName)"; Set-TwRegValue $k 'Disabled' $D; Set-TwRegValue $k 'DisabledByUser' $D }
   } }

@{ Id = 'perf.bgall'; Cat = 'performance'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'perf.bgall.why'); Tags = @('appx', 'background')
   Name = (Get-TwText 'perf.bgall.name')
   Desc = (Get-TwText 'perf.bgall.desc')
   Reg = @(New-TwRegistrySpec $BGA 'GlobalUserDisabled' 1 $D) }

@{ Id = 'perf.autoend'; Cat = 'performance'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Logoff'
   Why = (Get-TwText 'perf.autoend.why'); Tags = @('logoff', 'apps')
   Name = (Get-TwText 'perf.autoend.name')
   Desc = (Get-TwText 'perf.autoend.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Control Panel\Desktop' 'AutoEndTasks' '1' $D 'String') }

# ---------------------------------------------------------------- Игры
@{ Id = 'game.dvr'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'FPS'; Reboot = 'None'
   Why = (Get-TwText 'game.dvr.why'); Tags = @('capture', 'gamebar')
   Name = (Get-TwText 'game.dvr.name')
   Desc = (Get-TwText 'game.dvr.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 1),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 $D)) }

@{ Id = 'game.mode'; Cat = 'games'; Rec = $true; NoRevertAll = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'FPS'; Reboot = 'None'
   Why = (Get-TwText 'game.mode.why'); Tags = @('gaming', 'scheduling')
   Name = (Get-TwText 'game.mode.name')
   Desc = (Get-TwText 'game.mode.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 0) }

@{ Id = 'game.hags'; Cat = 'games'; Rec = $false; NoRevertAll = $true; Risk = 'Reboot'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Latency'; Reboot = 'Reboot'
   Why = (Get-TwText 'game.hags.why'); Tags = @('gpu', 'scheduling')
   # Do not infer hardware scheduling support from a vendor name alone.
   Available = { (Test-TwGraphics) -and (Get-TwRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode') -in 1, 2 }
   Name = (Get-TwText 'game.hags.name')
   Desc = (Get-TwText 'game.hags.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 1) }

@{ Id = 'game.windowed'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Latency'; Reboot = 'None'
   Why = (Get-TwText 'game.windowed.why'); Tags = @('directx', 'windowed')
   Name = (Get-TwText 'game.windowed.name')
   Desc = (Get-TwText 'game.windowed.desc')
   Test = { (Get-TwDxSettings)['SwapEffectUpgradeEnable'] -eq '1' }
   Apply = { Set-TwDxSetting 'SwapEffectUpgradeEnable' 1 }
   Revert = { Set-TwDxSetting 'SwapEffectUpgradeEnable' $null } }

@{ Id = 'game.cs2gpu'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'FPS'; Reboot = 'None'
   Why = (Get-TwText 'game.cs2gpu.why'); Tags = @('gpu', 'cs2')
   Name = (Get-TwText 'game.cs2gpu.name')
   Desc = (Get-TwText 'game.cs2gpu.desc')
   Available = {
       $script:Cs2Exe = Find-TwSteamGame 'Counter-Strike Global Offensive\game\bin\win64\cs2.exe'
       $script:Cs2Exe -and (Test-TwGraphics)
   }
   Test = { (Get-TwRegValue $GPU $script:Cs2Exe) -eq 'GpuPreference=2;' }
   Apply = { Set-TwRegValue $GPU $script:Cs2Exe 'GpuPreference=2;' 'String' }
   Revert = { Set-TwRegValue $GPU $script:Cs2Exe $D } }

@{ Id = 'game.mouse'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Latency'; Reboot = 'None'
   Why = (Get-TwText 'game.mouse.why'); Tags = @('mouse', 'input')
   Name = (Get-TwText 'game.mouse.name')
   Desc = (Get-TwText 'game.mouse.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' '1' 'String'),
           (New-TwRegistrySpec 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' '6' 'String'),
           (New-TwRegistrySpec 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' '10' 'String'))
   Apply = { Set-TwMouseAccel $false }; Revert = { Set-TwMouseAccel $true } }

@{ Id = 'game.sticky'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'game.sticky.why'); Tags = @('keyboard', 'input')
   Name = (Get-TwText 'game.sticky.name')
   Desc = (Get-TwText 'game.sticky.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' '510' 'String'),
           (New-TwRegistrySpec 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '122' '126' 'String'),
           (New-TwRegistrySpec 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '58' '62' 'String')) }

@{ Id = 'game.nexus'; Cat = 'games'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'game.nexus.why'); Tags = @('gamebar', 'controller')
   Name = (Get-TwText 'game.nexus.name')
   Desc = (Get-TwText 'game.nexus.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0 1) }

@{ Id = 'game.fso'; Cat = 'games'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Latency'; Reboot = 'None'
   Why = (Get-TwText 'game.fso.why'); Tags = @('fullscreen', 'compatibility')
   Name = (Get-TwText 'game.fso.name')
   Desc = (Get-TwText 'game.fso.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\System\GameConfigStore' 'GameDVR_FSEBehaviorMode' 2 0) }

# ---------------------------------------------------------- Приватность
@{ Id = 'priv.telemetry'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.telemetry.why'); Tags = @('diagnostics', 'policy')
   Name = (Get-TwText 'priv.telemetry.name')
   Desc = (Get-TwText 'priv.telemetry.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0 $D) }

@{ Id = 'priv.adid'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.adid.why'); Tags = @('advertising', 'personalization')
   Name = (Get-TwText 'priv.adid.name')
   Desc = (Get-TwText 'priv.adid.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0 1)) }

@{ Id = 'priv.ads'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'priv.ads.why'); Tags = @('suggestions', 'start')
   Name = (Get-TwText 'priv.ads.name')
   Desc = (Get-TwText 'priv.ads.desc')
   Reg = @((New-TwRegistrySpec $CDM 'SilentInstalledAppsEnabled' 0 1), (New-TwRegistrySpec $CDM 'SystemPaneSuggestionsEnabled' 0 1),
           (New-TwRegistrySpec $CDM 'SubscribedContent-338388Enabled' 0 1), (New-TwRegistrySpec $CDM 'SubscribedContent-338389Enabled' 0 1),
           (New-TwRegistrySpec $CDM 'SubscribedContent-338393Enabled' 0 1), (New-TwRegistrySpec $CDM 'SubscribedContent-353694Enabled' 0 1),
           (New-TwRegistrySpec $CDM 'SubscribedContent-353696Enabled' 0 1), (New-TwRegistrySpec $CDM 'SubscribedContent-310093Enabled' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0 $D)) }

@{ Id = 'priv.feedback'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'priv.feedback.why'); Tags = @('feedback', 'prompts')
   Name = (Get-TwText 'priv.feedback.name')
   Desc = (Get-TwText 'priv.feedback.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0 $D) }

@{ Id = 'priv.activity'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.activity.why'); Tags = @('activity', 'timeline')
   Name = (Get-TwText 'priv.activity.name')
   Desc = (Get-TwText 'priv.activity.desc')
   Reg = @((New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0 $D)) }

@{ Id = 'priv.copilot'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.copilot.why'); Tags = @('copilot', 'policy')
   Name = (Get-TwText 'priv.copilot.name')
   Desc = (Get-TwText 'priv.copilot.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 $D),
           (New-TwRegistrySpec $ADV 'ShowCopilotButton' 0 $D)) }

@{ Id = 'priv.recall'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 26100; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.recall.why'); Tags = @('recall', 'snapshots')
   Name = (Get-TwText 'priv.recall.name')
   Desc = (Get-TwText 'priv.recall.desc')
   Reg = @((New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'AllowRecallEnablement' 0 $D),
           (New-TwRegistrySpec 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 $D),
           (New-TwRegistrySpec 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1 $D)) }

@{ Id = 'priv.websearch'; Cat = 'privacy'; Rec = $true; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'Explorer'
   Why = (Get-TwText 'priv.websearch.why'); Tags = @('search', 'bing')
   Name = (Get-TwText 'priv.websearch.name')
   Desc = (Get-TwText 'priv.websearch.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1 $D),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0 $D),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' 'IsDynamicSearchBoxEnabled' 0 1)) }

@{ Id = 'priv.wer'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.wer.why'); Tags = @('diagnostics', 'crashes')
   Name = (Get-TwText 'priv.wer.name')
   Desc = (Get-TwText 'priv.wer.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1 $D) }

@{ Id = 'priv.lang'; Cat = 'privacy'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'priv.lang.why'); Tags = @('language', 'web')
   Name = (Get-TwText 'priv.lang.name')
   Desc = (Get-TwText 'priv.lang.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Control Panel\International\User Profile' 'HttpAcceptLanguageOptOut' 1 $D) }

# ------------------------------------------------------------ Интерфейс
@{ Id = 'ui.classicmenu'; Cat = 'interface'; Rec = $true; Risk = 'Explorer'
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.classicmenu.why'); Tags = @('explorer', 'menu')
   Name = (Get-TwText 'ui.classicmenu.name')
   Desc = (Get-TwText 'ui.classicmenu.desc')
   Test = { Test-TwRegKey "$CLS\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32" }
   Apply = { Set-TwRegValue "$CLS\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32" '' '' 'String' }
   Revert = { Remove-TwRegKey "$CLS\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}" } }

@{ Id = 'ui.endtask'; Cat = 'interface'; Rec = $true; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'ui.endtask.why'); Tags = @('taskbar', 'processes')
   Name = (Get-TwText 'ui.endtask.name')
   Desc = (Get-TwText 'ui.endtask.desc')
   Reg = @(New-TwRegistrySpec "$ADV\TaskbarDeveloperSettings" 'TaskbarEndTask' 1 $D) }

@{ Id = 'ui.taskview'; Cat = 'interface'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.taskview.why'); Tags = @('taskbar', 'desktops')
   Name = (Get-TwText 'ui.taskview.name')
   Desc = (Get-TwText 'ui.taskview.desc')
   Reg = @(New-TwRegistrySpec $ADV 'ShowTaskViewButton' 0 1) }

@{ Id = 'ui.widgets'; Cat = 'interface'; Rec = $true; Risk = 'Explorer'
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.widgets.why'); Tags = @('widgets', 'news')
   Name = (Get-TwText 'ui.widgets.name')
   Desc = (Get-TwText 'ui.widgets.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0 $D) }

@{ Id = 'ui.recommended'; Cat = 'interface'; Rec = $true; Risk = 'Explorer'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.recommended.why'); Tags = @('start', 'policy')
   Name = (Get-TwText 'ui.recommended.name')
   Desc = (Get-TwText 'ui.recommended.desc')
   Reg = @((New-TwRegistrySpec 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'HideRecommendedSection' 1 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start' 'HideRecommendedSection' 1 $D),
           (New-TwRegistrySpec 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Education' 'IsEducationEnvironment' 1 $D)) }

@{ Id = 'ui.startrecs'; Cat = 'interface'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'ui.startrecs.why'); Tags = @('start', 'history')
   Name = if ($script:TwWin10) { Get-TwText 'ui.startrecs.title10' } else { Get-TwText 'ui.startrecs.name' }
   Desc = if ($script:TwWin10) { Get-TwText 'ui.startrecs.win10' } else { Get-TwText 'ui.startrecs.desc' }
   Reg = if ($script:TwWin10) {
       @((New-TwRegistrySpec $ADV 'Start_TrackDocs' 0 1), (New-TwRegistrySpec $ADV 'Start_TrackProgs' 0 1))
   } else {
       @((New-TwRegistrySpec $ADV 'Start_TrackDocs' 0 1), (New-TwRegistrySpec $ADV 'Start_TrackProgs' 0 1), (New-TwRegistrySpec $ADV 'Start_IrisRecommendations' 0 1), (New-TwRegistrySpec $ADV 'Start_AccountNotifications' 0 1))
   } }

@{ Id = 'ui.lockscreen'; Cat = 'interface'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'ui.lockscreen.why'); Tags = @('lockscreen', 'tips')
   Name = (Get-TwText 'ui.lockscreen.name')
   Desc = (Get-TwText 'ui.lockscreen.desc')
   Reg = @((New-TwRegistrySpec $CDM 'RotatingLockScreenOverlayEnabled' 0 1), (New-TwRegistrySpec $CDM 'SubscribedContent-338387Enabled' 0 1)) }

@{ Id = 'ui.left'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.left.why'); Tags = @('taskbar', 'start')
   Name = (Get-TwText 'ui.left.name')
   Desc = (Get-TwText 'ui.left.desc')
   Reg = @(New-TwRegistrySpec $ADV 'TaskbarAl' 0 1) }

@{ Id = 'ui.searchicon'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.searchicon.why'); Tags = @('taskbar', 'search')
   Name = (Get-TwText 'ui.searchicon.name')
   Desc = (Get-TwText 'ui.searchicon.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'SearchboxTaskbarMode' 1 2) }

@{ Id = 'ui.seconds'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.seconds.why'); Tags = @('taskbar', 'clock')
   Available = { $script:TwWin10 -or (Get-TwSystemInfo -PlatformOnly).Build -ge 22621 }
   Name = (Get-TwText 'ui.seconds.name')
   Desc = (Get-TwText 'ui.seconds.desc')
   Reg = @(New-TwRegistrySpec $ADV 'ShowSecondsInSystemClock' 1 $D) }

@{ Id = 'ui.dark'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'ui.dark.why'); Tags = @('theme', 'desktop')
   Name = (Get-TwText 'ui.dark.name')
   Desc = (Get-TwText 'ui.dark.desc')
   Reg = @((New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' 0 1)) }

@{ Id = 'ui.snapflyout'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'ui.snapflyout.why'); Tags = @('snap', 'windows')
   Name = (Get-TwText 'ui.snapflyout.name')
   Desc = (Get-TwText 'ui.snapflyout.desc')
   Reg = @(New-TwRegistrySpec $ADV 'EnableSnapAssistFlyout' 0 $D) }

@{ Id = 'ui.shake'; Cat = 'interface'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'ui.shake.why'); Tags = @('windows', 'desktop')
   Name = (Get-TwText 'ui.shake.name')
   Desc = (Get-TwText 'ui.shake.desc')
   Reg = if ($script:TwWin10) {
       ,@(New-TwRegistrySpec 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'NoWindowMinimizingShortcuts' 1 $D)
   } else {
       ,@(New-TwRegistrySpec $ADV 'DisallowShaking' 1 $D)
   } }

# ------------------------------------------------------------- Проводник
@{ Id = 'exp.thispc'; Cat = 'explorer'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.thispc.why'); Tags = @('explorer', 'drives')
   Name = (Get-TwText 'exp.thispc.name')
   Desc = (Get-TwText 'exp.thispc.desc')
   Reg = @(New-TwRegistrySpec $ADV 'LaunchTo' 1 2) }

@{ Id = 'exp.home'; Cat = 'explorer'; Rec = $true; Risk = 'Explorer'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.home.why'); Tags = @('explorer', 'sidebar')
   Name = (Get-TwText 'exp.home.name')
   Desc = (Get-TwText 'exp.home.desc')
   Reg = @(New-TwRegistrySpec "$CLS\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}" 'System.IsPinnedToNameSpaceTree' 0 $D) }

@{ Id = 'exp.network'; Cat = 'explorer'; Rec = $true; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.network.why'); Tags = @('explorer', 'network')
   Name = (Get-TwText 'exp.network.name')
   Desc = (Get-TwText 'exp.network.desc')
   Reg = @(New-TwRegistrySpec "$CLS\{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}" 'System.IsPinnedToNameSpaceTree' 0 $D) }

@{ Id = 'exp.onedrive'; Cat = 'explorer'; Rec = $true; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.onedrive.why'); Tags = @('explorer', 'onedrive')
   Available = { [bool]$script:TwOneDrive }
   Name = (Get-TwText 'exp.onedrive.name')
   Desc = (Get-TwText 'exp.onedrive.desc')
   Reg = @(New-TwRegistrySpec "$CLS\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" 'System.IsPinnedToNameSpaceTree' 0 $D) }

@{ Id = 'exp.gallery'; Cat = 'explorer'; Rec = $false; Risk = 'Explorer'
   Os = 'Win11'; MinBuild = 22621; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.gallery.why'); Tags = @('explorer', 'photos')
   Name = (Get-TwText 'exp.gallery.name')
   Desc = (Get-TwText 'exp.gallery.desc')
   Reg = @(New-TwRegistrySpec "$CLS\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}" 'System.IsPinnedToNameSpaceTree' 0 $D) }

@{ Id = 'exp.recyclenav'; Cat = 'explorer'; Rec = $false; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.recyclenav.why'); Tags = @('explorer', 'recycle')
   Name = (Get-TwText 'exp.recyclenav.name')
   Desc = (Get-TwText 'exp.recyclenav.desc')
   Reg = @(New-TwRegistrySpec "$CLS\{645FF040-5081-101B-9F08-00AA002F954E}" 'System.IsPinnedToNameSpaceTree' 1 $D) }

@{ Id = 'exp.deskrecycle'; Cat = 'explorer'; Rec = $false; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.deskrecycle.why'); Tags = @('desktop', 'recycle')
   Name = (Get-TwText 'exp.deskrecycle.name')
   Desc = (Get-TwText 'exp.deskrecycle.desc')
   Reg = @(New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' '{645FF040-5081-101B-9F08-00AA002F954E}' 1 $D) }

@{ Id = 'exp.compact'; Cat = 'explorer'; Rec = $false; Risk = 'Safe'
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.compact.why'); Tags = @('explorer', 'layout')
   Name = (Get-TwText 'exp.compact.name')
   Desc = (Get-TwText 'exp.compact.desc')
   Reg = @(New-TwRegistrySpec $ADV 'UseCompactMode' 1 0) }

@{ Id = 'exp.recent'; Cat = 'explorer'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.recent.why'); Tags = @('explorer', 'history')
   Name = (Get-TwText 'exp.recent.name')
   Desc = (Get-TwText 'exp.recent.desc')
   Reg = if ($script:TwWin10) {
       @((New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent' 0 1),
             (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowFrequent' 0 1))
   } else {
       @((New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowRecent' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowFrequent' 0 1),
           (New-TwRegistrySpec 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' 'ShowCloudFilesInQuickAccess' 0 1))
   } }

@{ Id = 'exp.hidden'; Cat = 'explorer'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'exp.hidden.why'); Tags = @('explorer', 'files')
   Name = (Get-TwText 'exp.hidden.name')
   Desc = (Get-TwText 'exp.hidden.desc')
   Reg = @(New-TwRegistrySpec $ADV 'Hidden' 1 2) }

@{ Id = 'exp.longpaths'; Cat = 'explorer'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Reboot'
   Why = (Get-TwText 'exp.longpaths.why'); Tags = @('filesystem', 'paths')
   Name = (Get-TwText 'exp.longpaths.name')
   Desc = (Get-TwText 'exp.longpaths.desc')
   Reg = @(New-TwRegistrySpec 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 0) }

# --------------------------------------------------------------- Службы
@{ Id = 'svc.diagtrack'; Cat = 'services'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'svc.diagtrack.why'); Tags = @('services', 'diagnostics')
   Name = (Get-TwText 'svc.diagtrack.name')
   Desc = (Get-TwText 'svc.diagtrack.desc')
   Svc = @((New-TwServiceSpec 'DiagTrack' 'Disabled' 'Automatic'), (New-TwServiceSpec 'dmwappushservice' 'Disabled' 'Manual')) }

@{ Id = 'svc.maps'; Cat = 'services'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'svc.maps.why'); Tags = @('services', 'maps')
   Name = (Get-TwText 'svc.maps.name')
   Desc = (Get-TwText 'svc.maps.desc')
   Svc = @(New-TwServiceSpec 'MapsBroker' 'Disabled' 'Automatic') }

@{ Id = 'svc.demo'; Cat = 'services'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'svc.demo.why'); Tags = @('services', 'media')
   Name = (Get-TwText 'svc.demo.name')
   Desc = (Get-TwText 'svc.demo.desc')
   Svc = @((New-TwServiceSpec 'RetailDemo' 'Disabled' 'Manual'), (New-TwServiceSpec 'WMPNetworkSvc' 'Disabled' 'Manual')) }

@{ Id = 'svc.trkwks'; Cat = 'services'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'svc.trkwks.why'); Tags = @('services', 'links')
   Name = (Get-TwText 'svc.trkwks.name')
   Desc = (Get-TwText 'svc.trkwks.desc')
   Svc = @(New-TwServiceSpec 'TrkWks' 'Manual' 'Automatic') }

@{ Id = 'svc.wer'; Cat = 'services'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'svc.wer.why'); Tags = @('services', 'crashes')
   Name = (Get-TwText 'svc.wer.name')
   Desc = (Get-TwText 'svc.wer.desc')
   Svc = @(New-TwServiceSpec 'WerSvc' 'Disabled' 'Manual') }

@{ Id = 'svc.edgeupdate'; Cat = 'services'; Rec = $false; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'svc.edgeupdate.why'); Tags = @('services', 'edge')
   Name = (Get-TwText 'svc.edgeupdate.name')
   Desc = (Get-TwText 'svc.edgeupdate.desc')
   Svc = @(New-TwServiceSpec 'edgeupdate' 'Manual' 'Automatic') }

@{ Id = 'svc.sysmain'; Cat = 'services'; Rec = $false; Risk = 'Caution'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'svc.sysmain.why'); Tags = @('services', 'prefetch')
   Name = (Get-TwText 'svc.sysmain.name')
   Desc = (Get-TwText 'svc.sysmain.desc')
   Svc = @(New-TwServiceSpec 'SysMain' 'Disabled' 'Automatic') }

@{ Id = 'svc.wsearch'; Cat = 'services'; Rec = $false; Risk = 'Caution'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'None'
   Why = (Get-TwText 'svc.wsearch.why'); Tags = @('services', 'indexing')
   Name = (Get-TwText 'svc.wsearch.name')
   Desc = (Get-TwText 'svc.wsearch.desc')
   Svc = @(New-TwServiceSpec 'WSearch' 'Disabled' 'AutoDelayed') }

@{ Id = 'svc.spooler'; Cat = 'services'; Rec = $false; Risk = 'Caution'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'svc.spooler.why'); Tags = @('services', 'printing')
   Name = (Get-TwText 'svc.spooler.name')
   Desc = (Get-TwText 'svc.spooler.desc')
   Svc = @(New-TwServiceSpec 'Spooler' 'Disabled' 'Automatic') }

# --------------------------------------------------------------- Задачи
@{ Id = 'task.compat'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'task.compat.why'); Tags = @('tasks', 'compatibility')
   Name = (Get-TwText 'task.compat.name')
   Desc = (Get-TwText 'task.compat.desc')
   Task = @('\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser Exp',
            '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
            '\Microsoft\Windows\Application Experience\MareBackup',
            '\Microsoft\Windows\Application Experience\ProgramDataUpdater') }

@{ Id = 'task.ceip'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'task.ceip.why'); Tags = @('tasks', 'diagnostics')
   Name = (Get-TwText 'task.ceip.name')
   Desc = (Get-TwText 'task.ceip.desc')
   Task = @('\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
            '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
            '\Microsoft\Windows\Autochk\Proxy') }

@{ Id = 'task.disk'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'task.disk.why'); Tags = @('tasks', 'disk')
   Name = (Get-TwText 'task.disk.name')
   Desc = (Get-TwText 'task.disk.desc')
   Task = @('\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector') }

@{ Id = 'task.feedback'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'None'
   Why = (Get-TwText 'task.feedback.why'); Tags = @('tasks', 'feedback')
   Name = (Get-TwText 'task.feedback.name')
   Desc = (Get-TwText 'task.feedback.desc')
   Task = @('\Microsoft\Windows\Feedback\Siuf\DmClient', '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload') }

@{ Id = 'task.wer'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'task.wer.why'); Tags = @('tasks', 'crashes')
   Name = (Get-TwText 'task.wer.name')
   Desc = (Get-TwText 'task.wer.desc')
   Task = @('\Microsoft\Windows\Windows Error Reporting\QueueReporting') }

@{ Id = 'task.maps'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'task.maps.why'); Tags = @('tasks', 'maps')
   Name = (Get-TwText 'task.maps.name')
   Desc = (Get-TwText 'task.maps.desc')
   Task = @('\Microsoft\Windows\Maps\MapsToastTask', '\Microsoft\Windows\Maps\MapsUpdateTask') }

@{ Id = 'task.device'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Privacy'; Reboot = 'None'
   Why = (Get-TwText 'task.device.why'); Tags = @('tasks', 'inventory')
   Name = (Get-TwText 'task.device.name')
   Desc = (Get-TwText 'task.device.desc')
   Task = @('\Microsoft\Windows\Device Information\Device', '\Microsoft\Windows\Device Information\Device User') }

@{ Id = 'task.power'; Cat = 'tasks'; Rec = $true; Risk = 'Safe'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Battery'; Reboot = 'None'
   Why = (Get-TwText 'task.power.why'); Tags = @('tasks', 'energy')
   Name = (Get-TwText 'task.power.name')
   Desc = (Get-TwText 'task.power.desc')
   Task = @('\Microsoft\Windows\Power Efficiency Diagnostics\AnalyzeSystem') }

# ----------------------------------------------------------- Приложения
@{ Id = 'app.junk'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = (-not $script:TwWin10); ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.junk.why'); Tags = @('appx', 'bundled')
   Name = (Get-TwText 'app.junk.name')
   Desc = if ($script:TwWin10) { Get-TwText 'app.junk.win10' } else { Get-TwText 'app.junk.desc' }
   Appx = if ($script:TwWin10) {
       @('Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.MicrosoftSolitaireCollection',
         'Microsoft.Microsoft3DViewer', 'Microsoft.MixedReality.Portal', 'Microsoft.SkypeApp',
         'Microsoft.Getstarted', 'Microsoft.People', 'Microsoft.WindowsMaps', 'Microsoft.ZuneVideo',
         'Microsoft.WindowsFeedbackHub', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.WindowsSoundRecorder',
         'Microsoft.MicrosoftStickyNotes')
   } else {
       @('Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingSearch', 'Microsoft.MicrosoftSolitaireCollection',
            'Clipchamp.Clipchamp', 'MSTeams', 'MicrosoftTeams', 'Microsoft.OutlookForWindows', 'Microsoft.Todos',
            'Microsoft.PowerAutomateDesktop', 'MicrosoftCorporationII.QuickAssist', 'Microsoft.WindowsSoundRecorder',
            'Microsoft.MicrosoftStickyNotes', 'Microsoft.WindowsFeedbackHub', 'Microsoft.Windows.DevHome', 'Microsoft.Copilot',
            'Microsoft.MicrosoftOfficeHub', 'MicrosoftWindows.Client.WebExperience', 'Microsoft.Getstarted', 'Microsoft.People',
            'Microsoft.ZuneVideo', 'Microsoft.WindowsMaps', 'MicrosoftCorporationII.MicrosoftFamily', 'Microsoft.SkypeApp',
            'Microsoft.MixedReality.Portal', 'Microsoft.MicrosoftJournal')
   } }

@{ Id = 'app.gethelp'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = $true; ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.gethelp.why'); Tags = @('appx', 'support')
   Name = (Get-TwText 'app.gethelp.name')
   Desc = (Get-TwText 'app.gethelp.desc')
   Appx = @('Microsoft.GetHelp') }

@{ Id = 'app.gameassist'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = $true; ConfirmOnly = $true
   Os = 'Win11'; MinBuild = 22000; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.gameassist.why'); Tags = @('appx', 'gamebar')
   Name = (Get-TwText 'app.gameassist.name')
   Desc = (Get-TwText 'app.gameassist.desc')
   Appx = @('Microsoft.Edge.GameAssist') }

@{ Id = 'app.onedrive'; Cat = 'apps'; Rec = $false; NoRevertAll = $true; Risk = 'Caution'; ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Responsiveness'; Reboot = 'Logoff'
   Why = (Get-TwText 'app.onedrive.why'); Tags = @('startup', 'onedrive')
   Name = (Get-TwText 'app.onedrive.name')
   Desc = (Get-TwText 'app.onedrive.desc')
   Available = { $script:TwOneDrive -and (Get-TwRegValue (@(Get-TwRunKeys)[0].Key) 'OneDrive') -ne $script:D }
   Test = { -not (Test-TwApprovedEnabled (@(Get-TwRunKeys)[0].Approved) 'OneDrive') }
   Apply = { Set-TwStartupItem @{ Kind = 'Run'; Approved = (@(Get-TwRunKeys)[0].Approved); Name = 'OneDrive' } $false }
   Revert = { Set-TwStartupItem @{ Kind = 'Run'; Approved = (@(Get-TwRunKeys)[0].Approved); Name = 'OneDrive' } $true } }

@{ Id = 'app.phonelink'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = (-not $script:TwWin10); ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.phonelink.why'); Tags = @('appx', 'phone')
   Name = if ($script:TwWin10) { Get-TwText 'app.phonelink.win10' } else { Get-TwText 'app.phonelink.name' }
   Desc = (Get-TwText 'app.phonelink.desc')
   Appx = if ($script:TwWin10) { ,@('Microsoft.YourPhone') } else { @('Microsoft.YourPhone', 'MicrosoftWindows.CrossDevice') } }

@{ Id = 'app.camera'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = $true; ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.camera.why'); Tags = @('appx', 'camera')
   Name = (Get-TwText 'app.camera.name')
   Desc = (Get-TwText 'app.camera.desc')
   Appx = @('Microsoft.WindowsCamera') }

@{ Id = 'app.alarms'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = $true; ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.alarms.why'); Tags = @('appx', 'clock')
   Name = (Get-TwText 'app.alarms.name')
   Desc = (Get-TwText 'app.alarms.desc')
   Appx = @('Microsoft.WindowsAlarms') }

@{ Id = 'app.xbox'; Cat = 'apps'; Rec = $false; Risk = 'Caution'; NoRevertAll = $true; ConfirmOnly = $true
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Cleanliness'; Reboot = 'None'
   Why = (Get-TwText 'app.xbox.why'); Tags = @('appx', 'xbox')
   Name = (Get-TwText 'app.xbox.name')
   Desc = (Get-TwText 'app.xbox.desc')
   Appx = @('Microsoft.GamingApp') }
)
