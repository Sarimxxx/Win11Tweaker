#requires -Version 5.1
# =====================================================================
#  Win11 Tweaker — движок (реестр, службы, задачи, Appx, бэкап, лог)
# =====================================================================
Set-StrictMode -Off

$script:TwRoot     = [IO.Path]::GetDirectoryName($PSScriptRoot)
$script:TwLogFile  = $null
$script:TwLogQueue = $null
$script:TwCache    = @{}
$script:D          = '<del>'
. "$PSScriptRoot\Lang.ps1"
. "$PSScriptRoot\Settings.ps1"
. "$PSScriptRoot\System.ps1"
$script:TwOosuConfig = "$script:TwRoot\config\ooshutup10-claude.cfg"
$script:TwOosuSite = 'https://www.oo-software.com/shutup10'

# ---------------------------------------------------------------- лог
function Set-TwLog {
    param([string]$File, $Queue)
    if ($File) {
        $dir = Split-Path -Parent $File
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $script:TwLogFile = $File
    }
    if ($Queue) { $script:TwLogQueue = $Queue }
}

function Write-TwLog {
    param([Parameter(Position = 0)][string]$Message,
          [Parameter(Position = 1)][ValidateSet('INFO', 'OK', 'WARN', 'ERR', 'STEP')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f ([datetime]::Now.ToString('HH:mm:ss')), $Level, $Message
    if ($script:TwLogFile) { try { Add-Content -LiteralPath $script:TwLogFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch {} }
    if ($script:TwLogQueue) { $script:TwLogQueue.Enqueue($line) }
    else {
        $color = switch ($Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERR' { 'Red' } 'STEP' { 'Cyan' } default { 'Gray' } }
        Write-Host $line -ForegroundColor $color
    }
}

function Send-TwProgress([int]$Percent, [string]$Text) {
    if ($script:TwLogQueue) { $script:TwLogQueue.Enqueue("##PROGRESS|$Percent|$Text") }
}

function Test-TwAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ------------------------------------------------------- нативные вызовы
function Initialize-TwNative {
    if ('TwNative' -as [type]) { return }
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TwNative {
    [DllImport("powrprof.dll")] public static extern uint PowerSetActiveOverlayScheme(Guid overlay);
    [DllImport("powrprof.dll")] public static extern uint PowerGetActualOverlayScheme(out Guid overlay);
    [DllImport("powrprof.dll")] public static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr activePolicyGuid);
    [DllImport("powrprof.dll")] public static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid subgroup, ref Guid setting, out uint acValueIndex);
    [DllImport("powrprof.dll")] public static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid subgroup, ref Guid setting, uint acValueIndex);
    [DllImport("powrprof.dll")] public static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
    [DllImport("kernel32.dll")] public static extern IntPtr LocalFree(IntPtr hMem);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SystemParametersInfo(uint action, uint uiParam, int[] pvParam, uint winIni);
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfo", SetLastError = true)] public static extern bool SystemParametersInfoPtr(uint action, uint uiParam, IntPtr pvParam, uint winIni);
}
'@
}

# ----------------------------------------------------------- реестр
function Split-TwRegPath([string]$Path) {
    if ($Path -notmatch '^(HKCU|HKLM|HKCR|HKU):\\(.+)$') { throw ((Get-TwText 'reg.invalid') -f $Path) }
    $hive = switch ($Matches[1]) {
        'HKCU' { [Microsoft.Win32.Registry]::CurrentUser }
        'HKLM' { [Microsoft.Win32.Registry]::LocalMachine }
        'HKCR' { [Microsoft.Win32.Registry]::ClassesRoot }
        'HKU'  { [Microsoft.Win32.Registry]::Users }
    }
    return @($hive, $Matches[2])
}

function Test-TwRegKey([string]$Path) {
    $h, $sub = Split-TwRegPath $Path
    try { $k = $h.OpenSubKey($sub, $false) } catch { return $false }
    if ($k) { $k.Close(); return $true }
    return $false
}

function Get-TwRegValue([string]$Path, [string]$Name) {
    $h, $sub = Split-TwRegPath $Path
    try { $k = $h.OpenSubKey($sub, $false) } catch { return $script:D }
    if (-not $k) { return $script:D }
    try {
        if ($k.GetValueNames() -notcontains $Name) { return $script:D }
        return $k.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    } finally { $k.Close() }
}


function Set-TwRegValue([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') {
    if (Test-TwProtectedValue $Path $Name) { throw "GUARD: $Path\$Name" }
    $h, $sub = Split-TwRegPath $Path
    if ($Value -is [string] -and $Value -eq $script:D) {
        $k = $h.OpenSubKey($sub, $true)
        if ($k) { try { $k.DeleteValue($Name, $false) } finally { $k.Close() } }
        return
    }
    $k = $h.CreateSubKey($sub)
    try {
        $kind = [Microsoft.Win32.RegistryValueKind]$Type
        switch ($kind) {
            'DWord'        { $Value = [int]$Value }
            'QWord'        { $Value = [long]$Value }
            'String'       { $Value = [string]$Value }
            'ExpandString' { $Value = [string]$Value }
            'Binary'       { $Value = [byte[]]$Value }
        }
        $k.SetValue($Name, $Value, $kind)
    } finally { $k.Close() }
}

function Remove-TwRegKey([string]$Path) {
    if (Test-TwProtectedValue $Path '') { throw "GUARD: $Path" }
    $h, $sub = Split-TwRegPath $Path
    try { $h.DeleteSubKeyTree($sub, $false) } catch {}
}

function Test-TwRegMatch($Spec, $Expected) {
    $cur = Get-TwRegValue $Spec.P $Spec.N
    $curDel = ($cur -is [string] -and $cur -eq $script:D)
    if ($Expected -is [string] -and $Expected -eq $script:D) { return $curDel }
    if ($curDel) { return $false }
    if ($Spec.T -in 'String', 'ExpandString') { return ([string]$cur -eq [string]$Expected) }
    try { return ([int64]$cur -eq [int64]$Expected) } catch { return $false }
}

# ----------------------------------------------------------- службы
function Get-TwServiceSnapshot([string[]]$Names) {
    $map = @{}
    foreach ($svc in Get-Service -Name $Names -ErrorAction SilentlyContinue) {
        $mode = [string]$svc.StartType
        if ($mode -eq 'Automatic' -and (Get-TwRegValue "HKLM:\SYSTEM\CurrentControlSet\Services\$($svc.Name)" 'DelayedAutostart') -eq 1) {
            $mode = 'AutoDelayed'
        }
        if ($mode) { $map[$svc.Name] = $mode }
    }
    # Older .NET versions may omit StartType. Fall back to the same read used by backup.
    foreach ($name in $Names) {
        if (-not $map.ContainsKey($name)) { $map[$name] = Get-TwSvcStart $name }
    }
    return $map
}

function Initialize-TwStateCache {
    $script:TwCache = @{}
    $names = @('FACEIT') + @(foreach ($item in $script:TwCatalog) {
        foreach ($entry in $item.Svc) { $entry.N }
    })
    $script:TwCache.Services = Get-TwServiceSnapshot $names
}

function Get-TwSvcStart([string]$Name) {
    if ($script:TwCache.Services -and $script:TwCache.Services.ContainsKey($Name)) { return $script:TwCache.Services[$Name] }
    $p = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    $s = Get-TwRegValue $p 'Start'
    if ($s -is [string]) { return 'Absent' }
    switch ([int]$s) {
        0 { 'Boot' } 1 { 'System' }
        2 { if ((Get-TwRegValue $p 'DelayedAutostart') -eq 1) { 'AutoDelayed' } else { 'Automatic' } }
        3 { 'Manual' } 4 { 'Disabled' } default { "$s" }
    }
}

function Set-TwSvcStart([string]$Name, [string]$Mode) {
    if ($script:TwGuardServices -contains $Name) { throw "GUARD: $Name" }
    if ((Get-TwSvcStart $Name) -eq 'Absent') { Write-TwLog ((Get-TwText 'svc.absent') -f $Name); return }
    $arg = @{ Automatic = 'auto'; AutoDelayed = 'delayed-auto'; Manual = 'demand'; Disabled = 'disabled' }[$Mode]
    $out = & sc.exe config $Name start= $arg 2>&1
    if ($LASTEXITCODE -ne 0) {
        $num = @{ Automatic = 2; AutoDelayed = 2; Manual = 3; Disabled = 4 }[$Mode]
        try { Set-TwRegValue "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'Start' $num }
        catch { throw "sc config ${Name}: $out" }
    }
    if ($Mode -eq 'Disabled') { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
}

# ----------------------------------------------------------- задачи
function Get-TwTaskMap {
    if ($null -eq $script:TwCache.Tasks) {
        $m = @{}
        $root = New-Object System.Collections.Generic.List[object]
        if ($script:TwCache.ContainsKey('TaskInventory')) {
            $inventory = $script:TwCache.TaskInventory
            $script:TwCache.Remove('TaskInventory')
        } else { $inventory = @(Get-ScheduledTask -ErrorAction SilentlyContinue) }
        foreach ($task in $inventory) {
            $m[$task.TaskPath + $task.TaskName] = [string]$task.State
            if ($task.TaskPath -eq '\') { $root.Add($task) }
        }
        $script:TwCache.RootTasks = $root
        $script:TwCache.Tasks = $m
    }
    return $script:TwCache.Tasks
}

function Get-TwTaskState([string]$Full) {
    $m = Get-TwTaskMap
    if ($m.ContainsKey($Full)) { return $m[$Full] }
    return 'Absent'
}

function Set-TwTaskState([string]$Full, [bool]$Enable) {
    if ($Full -match $script:TwGuardTask) { throw "GUARD: $Full" }
    $i = $Full.LastIndexOf('\')
    $path = $Full.Substring(0, $i + 1); $name = $Full.Substring($i + 1)
    $t = Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue
    if (-not $t) { return }
    try {
        if ($Enable) { $t | Enable-ScheduledTask -ErrorAction Stop | Out-Null }
        else { $t | Disable-ScheduledTask -ErrorAction Stop | Out-Null }
    } catch {
        $flag = if ($Enable) { '/Enable' } else { '/Disable' }
        $null = & schtasks.exe /Change /TN $Full $flag 2>&1
        if ($LASTEXITCODE -ne 0) { throw ((Get-TwText 'task.failed') -f $Full) }
    }
    $script:TwCache.Tasks = $null
}

# ----------------------------------------------------------- Appx
function Get-TwAppxPackages {
    if (-not $script:TwCache.ContainsKey('Packages')) {
        $script:TwCache.Packages = @(Get-AppxPackage -ErrorAction SilentlyContinue)
    }
    $script:TwCache.Packages
}

function Get-TwAppxNames {
    if ($null -eq $script:TwCache.Appx) {
        $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $pk = Get-TwAppxPackages
        foreach ($p in $pk) { [void]$set.Add($p.Name) }
        $script:TwCache.Appx = $set
    }
    return $script:TwCache.Appx
}

function Test-TwAppxPresent([string]$Name) {
    if ($null -eq $script:TwCache.Appx) { $null = Get-TwAppxNames }
    return $script:TwCache.Appx.Contains($Name)
}

# Keep provisioned packages and other accounts intact. Only unregister a package
# if a local, provisioned copy is available for registration on rollback.
function Get-TwAppManifest([string]$Name) {
    if (-not $script:TwCache.ContainsKey('Provisioned')) {
        $script:TwCache.Provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
    }
    $pkg = $script:TwCache.Provisioned | Where-Object DisplayName -eq $Name | Select-Object -First 1
    if (-not $pkg) { return }
    $root = Join-Path $env:ProgramFiles 'WindowsApps'
    $dir = Get-ChildItem -LiteralPath $root -Filter ($Name + '_' + $pkg.Version + '_*') -Directory -ErrorAction Stop |
        Where-Object { $_.Name -match '_(x64|arm64|x86|neutral)__[a-z0-9]+$' -and
            -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Select-Object -First 1
    if ($dir) {
        $path = Join-Path $dir.FullName 'AppxManifest.xml'
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
}

function Set-TwAppRegistration($Item, [bool]$Remove) {
    $record = Join-Path $script:TwBackupDir ($Item.Id + '.json')
    $saved = @()
    if (Test-Path -LiteralPath $record) {
        $saved = @(Get-Content -LiteralPath $record -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
    }
    foreach ($name in $Item.Appx) {
        $pkg = Get-AppxPackage -Name $name -ErrorAction Stop | Select-Object -First 1
        if ($Remove -and $pkg) {
            $manifest = Get-TwAppManifest $name
            if (-not $manifest -or $pkg.NonRemovable -or $pkg.IsFramework -or
                (Split-Path -Parent $manifest) -ne $pkg.InstallLocation) {
                Write-TwLog ((Get-TwText 'app.skipped') -f $name) 'WARN'
                continue
            }
            if ($saved -notcontains $name) { $saved += $name }
            Write-TwJson $record $saved
            Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
        } elseif (-not $Remove -and $saved -contains $name) {
            if (-not $pkg) {
                $manifest = Get-TwAppManifest $name
                if (-not $manifest) { throw ((Get-TwText 'app.store') -f $name) }
                Add-AppxPackage -Register $manifest -DisableDevelopmentMode -ErrorAction Stop
            }
            $saved = @($saved | Where-Object { $_ -ne $name })
            Write-TwJson $record $saved
        } else { continue }
        $script:TwCache.Appx = $null
        $script:TwCache.Remove('Packages')
        Write-TwLog $name 'OK'
    }
}

function Test-TwAvailable($Item) {
    try {
        if ($Item.Os) {
            $system = Get-TwSystemInfo -PlatformOnly
            if ($system.Os -notin 'Win10', 'Win11' -or ($Item.Os -ne 'Any' -and $Item.Os -ne $system.Os) -or
                $system.Build -lt $Item.MinBuild -or $system.Build -gt $Item.MaxBuild) { return $false }
        }
        if ($Item.Available -and -not (& $Item.Available)) { return $false }
        if ($Item.Appx) {
            foreach ($name in $Item.Appx) { if (Test-TwAppxPresent $name) { return $true } }
            $record = Join-Path $script:TwBackupDir ($Item.Id + '.json')
            if (Test-Path -LiteralPath $record) {
                $saved = Get-Content -LiteralPath $record -Encoding UTF8 -Raw | ConvertFrom-Json -ErrorAction Stop
                return [bool]$saved
            }
            return $false
        }
        return $true
    } catch { return $false }
}

# ----------------------------------------------------- движок твиков
function Get-TwTweakState($t) {
    if (-not (Test-TwAvailable $t)) { return 'NA' }
    $res = [Collections.Generic.List[bool]]::new()
    foreach ($r in @($t.Reg))  { if ($r) { $res.Add((Test-TwRegMatch $r $r.On)) } }
    foreach ($s in @($t.Svc))  { if ($s) { $st = Get-TwSvcStart $s.N; if ($st -ne 'Absent') { $res.Add($st -eq $s.On) } } }
    foreach ($k in @($t.Task)) { if ($k) { $st = Get-TwTaskState $k; if ($st -ne 'Absent') { $res.Add($st -eq 'Disabled') } } }
    if ($t.Appx) {
        $record = Join-Path $script:TwBackupDir ($t.Id + '.json')
        if (Test-Path -LiteralPath $record) {
            $saved = Get-Content -LiteralPath $record -Raw -Encoding UTF8 | ConvertFrom-Json
            $tracked = @($t.Appx | Where-Object { $saved -contains $_ })
            if ($tracked.Count) {
                $back = @($tracked | Where-Object { Test-TwAppxPresent $_ }).Count
                if (-not $back) { return 'On' }
                if ($back -lt $tracked.Count) { return 'Partial' }
            }
        }
        return 'Off'
    }
    if ($t.Test) { try { $res.Add([bool](& $t.Test)) } catch { return 'NA' } }
    if ($res.Count -eq 0) { return 'NA' }
    $on = 0; foreach ($matchesState in $res) { if ($matchesState) { $on++ } }
    if ($on -eq $res.Count) { return 'On' }
    if ($on -eq 0) { return 'Off' }
    return 'Partial'
}

function Invoke-TwTweak($t, [bool]$Enable) {
    $verb = if ($Enable) { Get-TwText 'action.apply' } else { Get-TwText 'action.revert' }
    Write-TwLog "$verb - $($t.Name)" 'STEP'
    try {
        $issues = @(Test-TwCatalog @($t))
        if ($issues.Count) { throw ($issues -join ', ') }
        if (-not $Enable -and $t.EnableOnly) { throw (Get-TwText 'guard.enableOnly') }
        if (-not (Test-TwAvailable $t)) { Write-TwLog (Get-TwText 'state.na') 'WARN'; return $null }
        foreach ($r in @($t.Reg)) {
            if (-not $r) { continue }
            $v = if ($Enable) { $r.On } else { $r.Off }
            if ($null -ne $v) { $type = if ($r.T) { $r.T } else { 'DWord' }; Set-TwRegValue $r.P $r.N $v $type }
        }
        foreach ($s in @($t.Svc)) { if ($s) { Set-TwSvcStart $s.N $(if ($Enable) { $s.On } else { $s.Off }) } }
        foreach ($k in @($t.Task)) { if ($k) { Set-TwTaskState $k (-not $Enable) } }
        if ($t.Appx) {
            Set-TwAppRegistration $t $Enable
            if ($Enable -and (Get-TwTweakState $t) -notin 'On','Partial') { return $null }
        }
        $sb = if ($Enable) { $t.Apply } else { $t.Revert }
        if ($t.Id -eq 'perf.power' -and $t.PowerTarget) {
            Set-TwPowerState $t.PowerTarget.Scheme $t.PowerTarget.Overlay
        } elseif ($t.Id -eq 'perf.pcieaspm' -and $null -ne $t.AcTarget) {
            Set-TwPowerAcIndex $script:TwPcieSubgroup $script:TwPcieAspm $t.AcTarget
        } elseif ($t.Id -eq 'game.usbsuspend' -and $null -ne $t.AcTarget) {
            Set-TwPowerAcIndex $script:TwUsbSubgroup $script:TwUsbSuspend $t.AcTarget
        } elseif ($sb) { & $sb }
        Write-TwLog ((Get-TwText 'action.done') -f $t.Name) 'OK'
        return $true
    } catch {
        Write-TwLog ((Get-TwText 'action.error') -f $t.Name, $_.Exception.Message) 'ERR'
        return $false
    }
}

function Merge-TwRestartNeed([string[]]$Needs) {
    $rank = @{ None = 0; Explorer = 1; Logoff = 2; Reboot = 3 }
    $best = 'None'; $bestRank = 0
    foreach ($n in $Needs) {
        if ($n -and $rank.ContainsKey($n) -and $rank[$n] -gt $bestRank) {
            $best = $n; $bestRank = $rank[$n]
        }
    }
    return $best
}

function Restart-TwExplorer {
    Write-TwLog (Get-TwText 'explorer.restart')
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 3
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}

function Invoke-TwTweakList([object[]]$Tweaks, [bool]$Enable) {
    $completed = [Collections.Generic.List[string]]::new()
    $failedIds = [Collections.Generic.List[string]]::new()
    $failedNames = [Collections.Generic.List[string]]::new()
    $needs = [Collections.Generic.List[string]]::new()
    $fail = 0; $i = 0
    foreach ($t in $Tweaks) {
        $i++; Send-TwProgress ([int](100 * $i / [math]::Max(1, $Tweaks.Count))) $t.Name
        $result = Invoke-TwTweak $t $Enable
        if ($null -eq $result) { continue }
        if ($result) {
            $completed.Add($t.Id)
            if ($t.Reboot -in 'Reboot', 'Logoff', 'Explorer') { $needs.Add([string]$t.Reboot) }
        } else {
            $fail++
            $failedIds.Add([string]$t.Id)
            $failedNames.Add($(if ($t.Name) { [string]$t.Name } else { [string]$t.Id }))
        }
    }
    $script:TwCache = @{}
    if ($completed.Count) {
        try { Update-TwApplied $completed.ToArray() $Enable }
        catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
    }
    $restartNeed = Merge-TwRestartNeed $needs.ToArray()
    switch ($restartNeed) {
        'Reboot'   { Write-TwLog (Get-TwText 'reboot.required') 'WARN' }
        'Logoff'   { Write-TwLog (Get-TwText 'logoff.required') 'WARN' }
        'Explorer' { Write-TwLog (Get-TwText 'explorer.required') 'WARN' }
    }
    Write-TwLog ((Get-TwText 'action.result') -f $Tweaks.Count, $fail) $(if ($fail) { 'WARN' } else { 'OK' })
    return [pscustomobject]@{
        Count = $Tweaks.Count; Completed = $completed.Count; Failed = $fail
        FailedIds = $failedIds.ToArray(); FailedNames = $failedNames.ToArray()
        Reboot = ($restartNeed -eq 'Reboot'); RestartNeed = $restartNeed
    }
}

function Get-TwLastBootTime {
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property LastBootUpTime -ErrorAction Stop
        if ($os -and $os.LastBootUpTime) { return $os.LastBootUpTime.ToUniversalTime().ToString('o') }
    } catch {}
    return ''
}

function Clear-TwPendingRestart {
    if ($script:TwPendingRestartFile -and [IO.File]::Exists($script:TwPendingRestartFile)) {
        try { [IO.File]::Delete($script:TwPendingRestartFile) } catch {}
    }
}

function Save-TwPendingRestart([ValidateSet('Reboot', 'Logoff')][string]$Mode = 'Reboot') {
    if (-not $script:TwPendingRestartFile) { return }
    $finalMode = $Mode
    $existing = Get-TwPendingRestart
    if ($existing -and $existing.Mode) {
        $merged = Merge-TwRestartNeed @([string]$existing.Mode, $Mode)
        if ($merged -in 'Reboot', 'Logoff') { $finalMode = $merged }
    }
    $boot = Get-TwLastBootTime
    [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
    Write-TwJson $script:TwPendingRestartFile @{ Mode = $finalMode; BootTime = $boot }
}

function Get-TwPendingRestart {
    if (-not $script:TwPendingRestartFile -or -not [IO.File]::Exists($script:TwPendingRestartFile)) { return $null }
    try {
        $raw = [IO.File]::ReadAllText($script:TwPendingRestartFile)
        if ($raw -notmatch '^\s*\{') { throw 'JSON' }
        $data = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($data.Mode -isnot [string] -or $data.Mode -notin 'Reboot', 'Logoff') { throw 'Mode' }
        $savedBoot = if ($data.BootTime -is [string]) { $data.BootTime } else { '' }
        $curBoot = Get-TwLastBootTime
        if ($curBoot -and $savedBoot -and $curBoot -cne $savedBoot) {
            Clear-TwPendingRestart
            return $null
        }
        return [pscustomobject]@{ Mode = [string]$data.Mode; BootTime = $savedBoot }
    } catch {
        Clear-TwPendingRestart
        return $null
    }
}

function Invoke-TwRestart([ValidateSet('Reboot', 'Logoff')][string]$Mode = 'Reboot') {
    if ($Mode -eq 'Logoff') {
        Clear-TwPendingRestart
        & shutdown.exe /l
        return
    }
    $msg = Get-TwText 'restart.shutdownMsg'
    & shutdown.exe /r /t 10 /c $msg
}

function Format-TwPlanValue([string]$Value, [switch]$After) {
    if ($Value -ceq $script:D) {
        if ($After) { return Get-TwText 'plan.del' }
        return Get-TwText 'plan.absent'
    }
    if ($Value -eq '') { return Get-TwText 'plan.blank' }
    return $Value
}

function Get-TwAppliedIds {
    if (-not [IO.File]::Exists($script:TwAppliedFile)) { return }
    try {
        $raw = [IO.File]::ReadAllText($script:TwAppliedFile)
        if ($raw -notmatch '^\s*\{') { throw 'JSON' }
        $data = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($data.Ids -isnot [array]) { throw 'Ids' }
        # Validate the whole list before emitting anything to the pipeline.
        foreach ($id in $data.Ids) {
            if ($id -isnot [string] -or $id -notmatch '\A[a-z0-9._-]+\z') { throw 'Id' }
        }
        return $data.Ids
    } catch {
        Write-TwLog ((Get-TwText 'drift.invalid') -f 'applied.json') 'WARN'
    }
}

function Update-TwApplied([string[]]$Ids, [bool]$Enable) {
    $kept = @(Get-TwAppliedIds | Where-Object { $_ -notin $Ids })
    if ($Enable) { $kept += $Ids }
    [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
    Write-TwJson $script:TwAppliedFile @{ Ids = @($kept | Sort-Object -Unique) }
}

function Get-TwDrift([hashtable]$States) {
    try {
        $ids = @(Get-TwAppliedIds)
        foreach ($item in $script:TwCatalog) {
            if ($item.Id -in $ids -and $States[$item.Id] -in 'Off','Partial') { $item.Id }
        }
    } catch { Write-TwLog ((Get-TwText 'drift.invalid') -f $_.Exception.Message) 'WARN' }
}

function Test-TwRecentUpdate {
    if (-not [IO.File]::Exists($script:TwAppliedFile)) { return $false }
    try {
        $filter = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'
                     Id = 19; StartTime = [IO.File]::GetLastWriteTime($script:TwAppliedFile) }
        return [bool](Get-WinEvent -FilterHashtable $filter -MaxEvents 1 -ErrorAction Stop)
    } catch { return $false }
}

function Invoke-TwRecommended([object[]]$Catalog) {
    $todo = @($Catalog | Where-Object { $_.Rec -and ((Get-TwTweakState $_) -in 'Off', 'Partial') })
    Write-TwLog ((Get-TwText 'rec.todo') -f $todo.Count) 'STEP'
    if (-not $todo.Count) { Write-TwLog (Get-TwText 'rec.done') 'OK'; return }
    Invoke-TwTweakList $todo $true
}

function Invoke-TwRevertAll([object[]]$Catalog) {
    $todo = @($Catalog | Where-Object { -not $_.NoRevertAll -and ((Get-TwTweakState $_) -in 'On', 'Partial') })
    Write-TwLog ((Get-TwText 'revert.count') -f $todo.Count) 'STEP'
    Invoke-TwTweakList $todo $false
}

# ------------------------------------------------------- guard / FACEIT
$script:TwGuardServices = 'wuauserv', 'BITS', 'DoSvc', 'AppXSvc', 'ClipSVC', 'InstallService', 'CryptSvc', 'Winmgmt',
    'BFE', 'mpssvc', 'WinDefend', 'SecurityHealthService', 'wscsvc', 'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc',
    'XboxGipSvc', 'GamingServices', 'GamingServicesNet', 'FACEIT', 'FACEITService', 'EasyAntiCheat', 'EasyAntiCheat_EOS',
    'BEService', 'SafeExamBrowser', 'vgc', 'vgk', 'iphlpsvc', 'TokenBroker', 'wlidsvc'
$script:TwGuardRegex = 'DeviceGuard|SecureBoot|HypervisorEnforcedCodeIntegrity|FeatureSettingsOverride|Memory Management|\\Control\\CI\\|kernel\\.*Mitigation|Hyper-V|VirtualizationBasedSecurity|HVCI|MemoryIntegrity|IOMMU|\\TPM|\\VBS|\\DEP|DataExecutionPrevention|NoExecute|SmartScreen|EnableLUA|ConsentPromptBehavior|PromptOnSecureDesktop|Windows[ ]?Update|NoAutoUpdate|DoNotConnectToWindowsUpdateInternetLocations|DeferQualityUpdates|Windows[ ]?Firewall|FirewallPolicy|Windows Defender|DisableAntiSpyware|DisableAntiVirus|DisableRealtimeMonitoring|SpynetReporting|ExploitGuard|CodeIntegrity|EnableVirtualization|\\UAC'
$script:TwGuardTask = 'Windows Defender|WindowsUpdate|Windows Update|UpdateOrchestrator|MsMpEng|SecurityHealthSystray|SmartScreen|SecurityHealth|SecureBoot|BitLocker|DeviceGuard|Defender|FACEIT|EasyAntiCheat|BattlEye'

# Keep the only permitted Defender operations separate from the declarative catalog.
function Enable-TwDefender {
    Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -DisableScriptScanning $false -ErrorAction Stop
    $st = Get-MpComputerStatus -ErrorAction Stop
    if (-not ($st.RealTimeProtectionEnabled -and $st.BehaviorMonitorEnabled)) { throw (Get-TwText 'defender.policy') }
}

function Enable-TwCloudProtection {
    Set-MpPreference -MAPSReporting Advanced -ErrorAction Stop
    if ((Get-MpPreference -ErrorAction Stop).MAPSReporting -eq 0) { throw (Get-TwText 'defender.policy') }
}

$script:TwAllowedWuPolicies = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\ExcludeWUDriversInQualityUpdate',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\DeferFeatureUpdates',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\DeferFeatureUpdatesPeriodInDays',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\RestartNotificationsAllowed2',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU\NoAutoRebootWithLoggedOnUsers'
)

# Strict allowlist of foreign-optimizer disabling policies/services that RestoreDefaults may undo.
# RestoreDefaults can ONLY delete these disabling policy values or restore a Disabled guarded service to its Windows default.
$script:TwRestoreDefaultServices = [ordered]@{
    wuauserv              = @{ Group = 'wu'; Default = 'Manual' }
    BITS                  = @{ Group = 'wu'; Default = 'Manual' }
    DoSvc                 = @{ Group = 'wu'; Default = 'AutoDelayed' }
    WinDefend             = @{ Group = 'defender'; Default = 'Automatic' }
    SecurityHealthService = @{ Group = 'defender'; Default = 'Manual' }
    wscsvc                = @{ Group = 'defender'; Default = 'AutoDelayed' }
    mpssvc                = @{ Group = 'firewall'; Default = 'Automatic' }
    BFE                   = @{ Group = 'firewall'; Default = 'Automatic' }
    AppXSvc               = @{ Group = 'store'; Default = 'Manual' }
    ClipSVC               = @{ Group = 'store'; Default = 'Manual' }
    InstallService        = @{ Group = 'store'; Default = 'Manual' }
}

$script:TwRestoreDefaultPolicies = @(
    @{ Group = 'wu';          Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';                  Name = 'NoAutoUpdate';                                 BadValues = @(1) },
    @{ Group = 'wu';          Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate';                     Name = 'DoNotConnectToWindowsUpdateInternetLocations'; BadValues = @(1) },
    @{ Group = 'defender';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender';                          Name = 'DisableAntiSpyware';                           BadValues = @(1) },
    @{ Group = 'defender';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender';                          Name = 'DisableAntiVirus';                             BadValues = @(1) },
    @{ Group = 'defender';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection';     Name = 'DisableRealtimeMonitoring';                    BadValues = @(1) },
    @{ Group = 'defender';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection';     Name = 'DisableBehaviorMonitoring';                    BadValues = @(1) },
    @{ Group = 'defender';    Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection';     Name = 'DisableIOAVProtection';                        BadValues = @(1) },
    @{ Group = 'smartscreen'; Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';                            Name = 'EnableSmartScreen';                            BadValues = @(0) },
    @{ Group = 'smartscreen'; Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';                            Name = 'ShellSmartScreenLevel';                        BadValues = @('Off') }
)

function Test-TwProtectedValue([string]$Path, [string]$Name) {
    $qualified = "$Path\$Name"
    if ($script:TwAllowedWuPolicies -contains $qualified) { return $false }
    if ($qualified -match $script:TwGuardRegex) { return $true }
    if ($qualified -match '\\Services\\([^\\]+)\\' -and $script:TwGuardServices -contains $Matches[1]) { return $true }
    return $false
}

function Test-TwCatalog([object[]]$Catalog) {
    $errors = @(); $ids = @{}
    foreach ($t in $Catalog) {
        if (-not $t.Id -or -not $t.Name -or -not $t.Cat) { $errors += (Get-TwText 'item.invalid') -f $t.Id; continue }
        if ($t.MinBuild -isnot [int] -or $t.MaxBuild -isnot [int] -or $t.MinBuild -lt 1 -or $t.MaxBuild -lt $t.MinBuild -or
            $t.Os -isnot [string] -or $t.Impact -isnot [string] -or $t.Reboot -isnot [string] -or
            $t.Os -cnotin 'Any', 'Win10', 'Win11' -or $t.Reboot -cnotin 'None', 'Explorer', 'Logoff', 'Reboot' -or
            $t.Impact -cnotin 'FPS', 'Latency', 'Responsiveness', 'Privacy', 'Cleanliness', 'Battery', 'Comfort' -or
            $t.Why -isnot [string] -or [string]::IsNullOrWhiteSpace($t.Why) -or $t.Why -match '[\r\n]' -or
            $t.Tags -isnot [array] -or -not $t.Tags.Count -or
            @($t.Tags | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count) {
            $errors += (Get-TwText 'item.invalid') -f $t.Id
        }
        if ($ids.ContainsKey($t.Id)) { $errors += (Get-TwText 'item.duplicate') -f $t.Id }
        $ids[$t.Id] = 1
        foreach ($r in @($t.Reg)) {
            if ($r -and (Test-TwProtectedValue $r.P $r.N)) { $errors += "GUARD: $($t.Id) $($r.P)\$($r.N)" }
        }
        foreach ($s in @($t.Svc)) {
            if ($s -and $script:TwGuardServices -contains $s.N) { $errors += "GUARD: $($t.Id) $($s.N)" }
        }
        foreach ($task in @($t.Task)) {
            if ($task -match $script:TwGuardTask) { $errors += "GUARD: $($t.Id) $task" }
        }
        if ($t.Level -isnot [string] -or $t.Level -cnotin 'Basic', 'Advanced') { $errors += (Get-TwText 'item.invalid') -f $t.Id }
        if ($t.Level -eq 'Basic' -and ($t.Risk -cne 'Safe' -or $t.Appx -or $t.ConfirmOnly -or $t.NoPreset)) { $errors += "GUARD: $($t.Id) Level" }
        if ($t.What -isnot [string] -or [string]::IsNullOrWhiteSpace($t.What) -or $t.What -match '[\r\n\{]' -or $t.What.Length -gt 160 -or
            $t.Affects -isnot [string] -or [string]::IsNullOrWhiteSpace($t.Affects) -or $t.Affects -match '[\r\n\{]' -or $t.Affects.Length -gt 160) {
            $errors += (Get-TwText 'item.invalid') -f $t.Id
        }
        if ($t.Apply -and -not $t.Revert) { $errors += (Get-TwText 'item.noRevert') -f $t.Id }
        if ($t.Rec -and ($t.NoPreset -or $t.ConfirmOnly -or $t.Appx -or $t.Risk -in 'Caution', 'Security')) { $errors += "GUARD: $($t.Id) Rec" }
        if ($t.EnableOnly -and (-not $t.NoRevertAll -or [string]$t.Revert -notmatch '^\s*throw ')) { $errors += "GUARD: $($t.Id)" }
        foreach ($block in @($t.Apply, $t.Revert)) {
            if (-not $block) { continue }
            $body = [string]$block
            if ($body -match $script:TwGuardRegex -or
                $body -match 'Disable\w+\s+\$true|MAPSReporting\s+(Disabled|0)|bcdedit|Disable-WindowsOptionalFeature' -or
                ($body -match '(Set|Remove|Add)-MpPreference|Set-MpComputerStatus') -or
                ($body -match 'Enable-Tw(Defender|CloudProtection)' -and (-not $t.EnableOnly -or $block -eq $t.Revert))) {
                $errors += "GUARD: $($t.Id)"
            }
        }
    }
    return $errors
}

function Protect-TwBatch([object[]]$Catalog, [switch]$RestoreDone, [switch]$BackupDone) {
    if (-not $RestoreDone -and -not (New-TwRestorePoint)) { throw (Get-TwText 'batch.cancel') }
    if (-not $BackupDone -and -not (New-TwBackup $Catalog)) { throw (Get-TwText 'batch.cancel') }
}

function Get-TwDefenderStatus {
    if (-not $script:TwCache.ContainsKey('Defender')) {
        $script:TwCache.Defender = Get-MpComputerStatus -ErrorAction Stop
    }
    return $script:TwCache.Defender
}

function Get-TwGuardStatus {
    $list = New-Object System.Collections.Generic.List[object]
    $add = { param($n, $ok, $d) $list.Add([pscustomobject]@{ Name = $n; Ok = $ok; Detail = $d }) }
    $sb = Get-TwRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
    & $add 'Secure Boot' ($sb -eq 1) $(if ($sb -eq 1) { Get-TwText 'enabled' } else { Get-TwText 'disabled' })
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
    $vbs = ($dg -and $dg.VirtualizationBasedSecurityStatus -eq 2)
    & $add 'VBS' $vbs $(if ($vbs) { Get-TwText 'running' } else { Get-TwText 'stopped' })
    $hvci = ($dg -and (@($dg.SecurityServicesRunning) -contains 2))
    & $add 'Memory Integrity (HVCI)' $hvci $(if ($hvci) { Get-TwText 'running' } else { Get-TwText 'stopped' })
    $tpmOk = $null; $tpmText = Get-TwText 'admin.required'
    if (Test-TwAdmin) { try { $tpm = Get-Tpm -ErrorAction Stop; $tpmOk = [bool]($tpm.TpmPresent -and $tpm.TpmReady); $tpmText = if ($tpmOk) { Get-TwText 'ready' } else { Get-TwText 'unready' } } catch {} }
    & $add 'TPM 2.0' $tpmOk $tpmText
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $dep = $os.DataExecutionPrevention_SupportPolicy
    $depOk = ($dep -in 1, 2, 3)
    & $add 'DEP' $depOk $(switch ($dep) { 0 { 'AlwaysOff' } 1 { 'AlwaysOn' } 2 { 'OptIn' } 3 { 'OptOut' } default { '?' } })
    $rtp = $null; try { $rtp = (Get-TwDefenderStatus).RealTimeProtectionEnabled } catch {}
    & $add (Get-TwText 'guard.defender') $rtp $(if ($null -eq $rtp) { 'N/A' } elseif ($rtp) { Get-TwText 'enabled' } else { Get-TwText 'disabled' })
    $fa = Get-TwSvcStart 'FACEIT'
    & $add 'FACEIT Anti-Cheat' ($fa -ne 'Absent') $(if ($fa -ne 'Absent') { Get-TwText 'installed' } else { Get-TwText 'missing' })
    return $list
}

# ------------------------------------------------- бэкап и точка восст.
function New-TwRestorePoint([string]$Description = 'Win11 Tweaker') {
    Write-TwLog (Get-TwText 'restore.creating') 'STEP'
    try { Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop } catch { Write-TwLog $_.Exception.Message 'WARN' }
    $p = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $old = Get-TwRegValue $p 'SystemRestorePointCreationFrequency'
    $ok = $false
    try {
        Set-TwRegValue $p 'SystemRestorePointCreationFrequency' 0
        Checkpoint-Computer -Description $Description -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-TwLog (Get-TwText 'restore.created') 'OK'; $ok = $true
    } catch { Write-TwLog ((Get-TwText 'restore.failed') -f $_.Exception.Message) 'ERR' }
    finally { Set-TwRegValue $p 'SystemRestorePointCreationFrequency' $old }
    return $ok
}

function New-TwBackup([object[]]$Catalog) {
    $ErrorActionPreference = 'Stop'
    $dir = Join-Path $script:TwBackupDir (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss-fff')
    New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
    Write-TwLog ((Get-TwText 'backup.path') -f $dir) 'STEP'
    $keys = @($Catalog | ForEach-Object { @($_.Reg) } | Where-Object { $_ } | ForEach-Object { $_.P }) +
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved' | Sort-Object -Unique
    $i = 0
    foreach ($k in $keys) {
        if (-not (Test-TwRegKey $k)) { continue }
        $i++
        $native = $k -replace '^HKCU:', 'HKCU' -replace '^HKLM:', 'HKLM'
        $null = & reg.exe export $native (Join-Path $dir ('{0:D3}.reg' -f $i)) /y 2>&1
        if ($LASTEXITCODE -ne 0) { throw ((Get-TwText 'backup.failed') -f $k) }
    }
    $svc = @{}; foreach ($t in $Catalog) { foreach ($s in @($t.Svc)) { if ($s) { $svc[$s.N] = Get-TwSvcStart $s.N } } }
    Write-TwJson (Join-Path $dir 'services.json') $svc
    $tasks = @{}; foreach ($t in $Catalog) { foreach ($k in @($t.Task)) { if ($k) { $tasks[$k] = Get-TwTaskState $k } } }
    Write-TwJson (Join-Path $dir 'tasks.json') $tasks
    $states = [ordered]@{}; foreach ($t in $Catalog) { $states[$t.Id] = Get-TwTweakState $t }
    Write-TwJson (Join-Path $dir 'tweaks.json') $states
    (Get-TwAppxNames) | Sort-Object | Set-Content -LiteralPath (Join-Path $dir 'appx.txt') -Encoding UTF8
    & powercfg.exe /getactivescheme | Set-Content -LiteralPath (Join-Path $dir 'power.txt') -Encoding UTF8
    . (Join-Path $PSScriptRoot 'History.ps1')
    Write-TwSnapshot $dir $Catalog $states
    if ($script:TwSettings.retentionDays -and -not $TwRequest.Snapshot) {
        Remove-TwExpiredBackups $script:TwSettings.retentionDays
    }
    Write-TwLog ((Get-TwText 'backup.ready') -f $i) 'OK'
    return $dir
}

# -------------------------------------------------------- автозагрузка
function Get-TwRunKeys {
    return @(
        @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = (Get-TwText 'scope.user') },
        @{ Key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Scope = (Get-TwText 'scope.all') },
        @{ Key = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; Scope = (Get-TwText 'scope.x86') }
    )
}

function Test-TwApprovedEnabled([string]$ApprovedKey, [string]$Name) {
    $v = Get-TwRegValue $ApprovedKey $Name
    if ($v -is [string]) { return $true }
    return (([byte[]]$v)[0] -band 1) -eq 0
}

function Get-TwStartupItems {
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($rk in (Get-TwRunKeys)) {
        $h, $sub = Split-TwRegPath $rk.Key
        $k = $h.OpenSubKey($sub, $false); if (-not $k) { continue }
        try {
            foreach ($n in $k.GetValueNames()) {
                if (-not $n) { continue }
                $items.Add([pscustomobject]@{ Kind = 'Run'; Name = $n; Command = [string]$k.GetValue($n); Scope = $rk.Scope
                    Approved = $rk.Approved; Enabled = (Test-TwApprovedEnabled $rk.Approved $n) })
            }
        } finally { $k.Close() }
    }
    $folders = @(
        @{ Dir = [Environment]::GetFolderPath('Startup'); Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = (Get-TwText 'scope.user') },
        @{ Dir = [Environment]::GetFolderPath('CommonStartup'); Approved = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Scope = (Get-TwText 'scope.all') }
    )
    foreach ($f in $folders) {
        Get-ChildItem -LiteralPath $f.Dir -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object {
            $items.Add([pscustomobject]@{ Kind = 'Folder'; Name = $_.Name; Command = $_.FullName; Scope = $f.Scope
                Approved = $f.Approved; Enabled = (Test-TwApprovedEnabled $f.Approved $_.Name) })
        }
    }
    $null = Get-TwTaskMap
    $script:TwCache.RootTasks | Where-Object {
        @($_.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' }).Count -gt 0
    } | ForEach-Object {
        $exe = (@($_.Actions) | Select-Object -First 1).Execute
        $items.Add([pscustomobject]@{ Kind = 'Task'; Name = $_.TaskName; Command = $exe; Scope = (Get-TwText 'scope.logon')
            Approved = $null; Enabled = ([string]$_.State -ne 'Disabled') })
    }
    return $items
}

function Test-TwStartupProtected($Item) {
    return ("$($Item.Name) $($Item.Command)" -match $script:TwGuardTask)
}

function Set-TwStartupItem($Item, [bool]$Enable) {
    if (Test-TwStartupProtected $Item) { throw "GUARD: $($Item.Name)" }
    if ($Item.Kind -eq 'Task') { Set-TwTaskState ('\' + $Item.Name) $Enable }
    else {
        $bytes = New-Object byte[] 12
        $bytes[0] = if ($Enable) { 2 } else { 3 }
        if (-not $Enable) { [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()).CopyTo($bytes, 4) }
        Set-TwRegValue $Item.Approved $Item.Name $bytes 'Binary'
    }
    Write-TwLog ((Get-TwText 'startup.changed') -f $Item.Name, $(if ($Enable) { Get-TwText 'enabled' } else { Get-TwText 'disabled' })) 'OK'
}

# ------------------------------------------------------------ O&O
function Get-TwOosuExe {
    foreach ($p in "$env:ProgramFiles\O&O ShutUp\O&O ShutUp10.exe", "$env:ProgramFiles\O&O ShutUp\OOSU10.exe", (Join-Path $script:TwRoot 'tools\OOSU10.exe')) {
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return $null
}

function Test-TwOosuProfile {
    if (-not (Test-Path -LiteralPath $script:TwOosuConfig -PathType Leaf)) { return $false }
    $allowed = 'P001 P002 P003 P004 P005 P006 P008 P026 P027 P028 P064 P065 P066 P067 P070 P069 P015 P068 P016 A001 A002 A003 A005 P025 P033 P023 P060 P061 E101 E201 E115 E215 E118 E218 E111 E211 E112 E212 E121 E221 E123 E223 E124 E224 E128 E228 E130 E230 E119 E219 E120 E220 E122 E222 E001 E002 E003 E008 E007 E010 E011 E012 E009 E005 E013 E014 F002 F014 F015 F016 F003 F004 F005 F007 F008 F009 F017 C012 C002 C013 C007 C008 C009 C011 C014 C015 C101 C201 C204 C102 C103 C203 U001 U004 U005 U006 M006 M011 M010 M025 M003 M015 M017 M018 M019 M021 M022 M001 M004 M005 M024 M014 M028' -split ' '
    $count = 0
    foreach ($line in (Get-Content -LiteralPath $script:TwOosuConfig -Encoding UTF8 -ErrorAction Stop)) {
        if ($line -match '^\s*(#|$)') { continue }
        if ($line -notmatch '^([A-Z][0-9]{3})\s+\+\s*(#.*)?$' -or $allowed -notcontains $Matches[1]) { return $false }
        $count++
    }
    return $count -gt 0
}

function Invoke-TwOosu {
    $exe = Get-TwOosuExe
    if (-not $exe) { Write-TwLog ((Get-TwText 'oosu.missing') -f $script:TwOosuSite) 'WARN'; return $false }
    if (-not (Test-TwOosuProfile)) { Write-TwLog (Get-TwText 'oosu.invalid') 'ERR'; return $false }
    # Interactive review in the vendor UI. Never run a silent import.
    Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $script:TwOosuConfig) -ErrorAction Stop
    return $true
}

# --------------------------------------------------------- утилиты ФС
function Get-TwDirBytes([string]$Path, [string[]]$ExcludeDirs = @(), [int]$MinAgeDays = 0) {
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    $a = @($Path, "$env:TEMP\__tw_null__", '/L', '/S', '/NJH', '/BYTES', '/NFL', '/NDL', '/NC', '/XJ', '/R:0', '/W:0')
    if ($MinAgeDays -gt 0) { $a += "/MINAGE:$MinAgeDays" }
    if ($ExcludeDirs.Count) { $a += '/XD'; $a += $ExcludeDirs }
    $out = & robocopy.exe @a 2>$null
    $line = $out | Select-String '^\s*(Bytes|Байт)\s*:' | Select-Object -First 1
    if (-not $line) { return [int64]0 }
    return [int64](($line.ToString() -split ':', 2)[1].Trim() -split '\s+')[0]
}

function Format-TwSize([int64]$Bytes) {
    if ($Bytes -ge 1GB) { return (Get-TwText 'size.gb') -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return (Get-TwText 'size.mb') -f ($Bytes / 1MB) }
    return (Get-TwText 'size.kb') -f ($Bytes / 1KB)
}

function Get-TwFreeSpace([string]$Drive = $env:SystemDrive) {
    $Drive = $Drive.TrimEnd(':')
    $v = Get-Volume -DriveLetter $Drive -ErrorAction SilentlyContinue
    if ($v) { return [int64]$v.SizeRemaining }
    return [int64]0
}
