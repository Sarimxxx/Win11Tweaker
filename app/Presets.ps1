#requires -Version 5.1
# =====================================================================
#  Win11 Tweaker — режимы (пресеты), комбинирование и автоподбор
# =====================================================================

$script:TwPresets = @(
    @{
        Id = 'safe'
        Name = 'preset.safe.name'
        Desc = 'preset.safe.desc'
        Icon = [string][char]0xE83D
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'priv.telemetry', 'priv.adid', 'priv.ads', 'priv.feedback', 'priv.activity',
            'ui.endtask', 'ui.taskview', 'ui.startrecs', 'ui.lockscreen',
            'exp.thispc', 'exp.longpaths',
            'perf.menudelay', 'perf.wallpaper'
        )
    }
    @{
        Id = 'universal'
        Name = 'preset.universal.name'
        Desc = 'preset.universal.desc'
        Icon = [string][char]0xE770
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'sec.fileext',
            'perf.faststartup', 'perf.menudelay', 'perf.wallpaper', 'perf.transparency', 'perf.edge', 'perf.bgsmart',
            'game.dvr', 'game.mode', 'game.sticky',
            'priv.telemetry', 'priv.adid', 'priv.ads', 'priv.feedback', 'priv.activity', 'priv.copilot', 'priv.recall', 'priv.websearch', 'priv.wer',
            'ui.classicmenu', 'ui.endtask', 'ui.taskview', 'ui.widgets', 'ui.recommended', 'ui.startrecs', 'ui.lockscreen',
            'exp.thispc', 'exp.home', 'exp.longpaths',
            'svc.diagtrack', 'svc.maps', 'svc.demo',
            'task.compat', 'task.ceip', 'task.feedback', 'task.wer', 'task.maps', 'task.power'
        )
    }
    @{
        Id = 'gaming'
        Name = 'preset.gaming.name'
        Desc = 'preset.gaming.desc'
        Icon = [string][char]0xE7FC
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @('esports')
        Tweaks = @(
            'game.dvr', 'game.mode', 'game.hags', 'game.windowed', 'game.cs2gpu', 'game.mouse', 'game.sticky', 'game.nexus', 'game.fso',
            'perf.bgsmart', 'perf.edge', 'perf.menudelay', 'perf.transparency', 'perf.faststartup',
            'svc.diagtrack', 'task.compat', 'task.ceip', 'task.disk'
        )
    }
    @{
        Id = 'esports'
        Name = 'preset.esports.name'
        Desc = 'preset.esports.desc'
        Icon = [string][char]0xE945
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $true
        Conflicts = @('laptop', 'gaming')
        Tweaks = @(
            'game.dvr', 'game.mode', 'game.hags', 'game.windowed', 'game.cs2gpu', 'game.mouse', 'game.sticky', 'game.nexus', 'game.fso',
            'perf.power', 'perf.animations', 'perf.bgall', 'perf.edge', 'perf.menudelay', 'perf.transparency', 'perf.startupdelay', 'perf.faststartup',
            'svc.diagtrack', 'svc.trkwks', 'task.compat', 'task.ceip', 'task.disk'
        )
    }
    @{
        Id = 'responsive'
        Name = 'preset.responsive.name'
        Desc = 'preset.responsive.desc'
        Icon = [string][char]0xE950
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'perf.menudelay', 'perf.animations', 'perf.startupdelay', 'perf.transparency', 'perf.autoend',
            'exp.thispc', 'exp.home', 'exp.network', 'exp.onedrive', 'exp.gallery', 'exp.compact', 'exp.longpaths',
            'ui.classicmenu', 'ui.endtask'
        )
    }
    @{
        Id = 'privacy'
        Name = 'preset.privacy.name'
        Desc = 'preset.privacy.desc'
        Icon = [string][char]0xE72E
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'priv.telemetry', 'priv.adid', 'priv.ads', 'priv.feedback', 'priv.activity', 'priv.copilot', 'priv.recall', 'priv.websearch', 'priv.wer', 'priv.lang',
            'svc.diagtrack', 'svc.wer',
            'task.compat', 'task.ceip', 'task.disk', 'task.feedback', 'task.wer', 'task.device',
            'ui.startrecs', 'ui.lockscreen', 'exp.recent'
        )
    }
    @{
        Id = 'laptop'
        Name = 'preset.laptop.name'
        Desc = 'preset.laptop.desc'
        Icon = [string][char]0xE850
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @('esports')
        Tweaks = @(
            'perf.hibernate', 'perf.faststartup', 'perf.bgsmart', 'perf.edge', 'perf.transparency', 'perf.menudelay',
            'priv.telemetry', 'priv.adid', 'priv.ads', 'priv.feedback', 'priv.copilot', 'priv.recall',
            'ui.widgets', 'ui.lockscreen', 'ui.startrecs', 'ui.taskview',
            'svc.diagtrack', 'svc.maps', 'svc.demo',
            'task.maps', 'task.power', 'task.ceip', 'task.feedback'
        )
    }
    @{
        Id = 'lowend'
        Name = 'preset.lowend.name'
        Desc = 'preset.lowend.desc'
        Icon = [string][char]0xE7F4
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'perf.animations', 'perf.transparency', 'perf.bgsmart', 'perf.edge', 'perf.startupdelay', 'perf.menudelay', 'perf.faststartup', 'perf.autoend',
            'game.dvr',
            'priv.telemetry', 'priv.ads', 'priv.copilot', 'priv.recall', 'priv.websearch',
            'ui.widgets', 'ui.taskview', 'ui.lockscreen', 'ui.startrecs',
            'svc.diagtrack', 'svc.maps', 'svc.demo', 'svc.trkwks', 'svc.edgeupdate',
            'task.compat', 'task.ceip', 'task.disk', 'task.feedback', 'task.wer', 'task.maps', 'task.device', 'task.power'
        )
    }
    @{
        Id = 'work'
        Name = 'preset.work.name'
        Desc = 'preset.work.desc'
        Icon = [string][char]0xE821
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'sec.fileext',
            'perf.faststartup', 'perf.menudelay', 'perf.wallpaper', 'perf.bgsmart', 'perf.edge',
            'priv.telemetry', 'priv.adid', 'priv.ads', 'priv.feedback', 'priv.activity', 'priv.recall',
            'ui.classicmenu', 'ui.endtask', 'ui.widgets', 'ui.recommended', 'ui.lockscreen', 'ui.startrecs',
            'exp.thispc', 'exp.longpaths',
            'svc.diagtrack', 'svc.demo',
            'task.ceip', 'task.feedback', 'task.wer'
        )
    }
    @{
        Id = 'simple'
        Name = 'preset.simple.name'
        Desc = 'preset.simple.desc'
        Icon = [string][char]0xE77B
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @(
            'priv.adid', 'priv.ads', 'priv.feedback', 'priv.tailoredpolicy', 'priv.notifysuggest', 'priv.settingssuggest',
            'ui.lockscreen', 'ui.finishsetup', 'ui.recentapps', 'ui.searchhighlights', 'ui.meetnow', 'ui.textscale'
        )
    }
    @{
        Id = 'custom'
        Name = 'preset.custom.name'
        Desc = 'preset.custom.desc'
        Icon = [string][char]0xE70F
        Os = 'Any'
        MinBuild = 19041
        NotOnBattery = $false
        Conflicts = @()
        Tweaks = @()
    }
)

function Get-TwPreset([string]$Id) {
    if (-not $Id) { return $null }
    foreach ($p in $script:TwPresets) {
        if ($p.Id -ieq $Id) { return $p }
    }
    return $null
}

function Get-TwPresetTweaks($Preset) {
    if (-not $Preset) { return @() }
    if ($Preset.Id -eq 'custom') {
        if ($script:TwSettings -and $script:TwSettings.customTweaks) {
            return @($script:TwSettings.customTweaks | Where-Object { $_ -is [string] -and $_ } | Select-Object -Unique)
        }
        return @()
    }
    return @($Preset.Tweaks | Where-Object { $_ -is [string] -and $_ } | Select-Object -Unique)
}

function Test-TwPresetAvailable($Preset) {
    if (-not $Preset) { return $false }
    $sys = Get-TwSystemInfo -PlatformOnly
    if ($sys.Os -notin 'Win10', 'Win11') { return $false }
    if ($Preset.Os -ne 'Any' -and $Preset.Os -ne $sys.Os) { return $false }
    if ($Preset.MinBuild -and $sys.Build -lt $Preset.MinBuild) { return $false }
    return $true
}

function Test-TwPresets([object[]]$Presets, [object[]]$Catalog) {
    $errors = @()
    $presetIds = @{}
    $catById = @{}
    foreach ($t in $Catalog) { if ($t.Id) { $catById[$t.Id] = $t } }
    foreach ($p in $Presets) {
        if (-not $p.Id -or -not $p.Name -or -not $p.Desc -or -not $p.Icon) {
            $errors += "PRESET: invalid metadata $($p.Id)"
            continue
        }
        if ($presetIds.ContainsKey($p.Id)) { $errors += "PRESET: duplicate $($p.Id)" }
        $presetIds[$p.Id] = $p
        if ($p.Os -cnotin 'Any', 'Win10', 'Win11' -or $p.MinBuild -isnot [int] -or $p.MinBuild -lt 1 -or
            $p.NotOnBattery -isnot [bool] -or $p.Conflicts -isnot [array] -or $p.Tweaks -isnot [array]) {
            $errors += "PRESET: invalid schema $($p.Id)"
        }
        try { $null = Get-TwText $p.Name } catch { $errors += "PRESET: missing lang $($p.Name)" }
        try { $null = Get-TwText $p.Desc } catch { $errors += "PRESET: missing lang $($p.Desc)" }
    }
    $referenced = @{}
    foreach ($p in $Presets) {
        foreach ($cid in @($p.Conflicts)) {
            if (-not $presetIds.ContainsKey($cid) -or $cid -eq $p.Id) {
                $errors += "PRESET: invalid conflict $($p.Id) -> $cid"
            }
        }
        $seen = @{}
        $tweakList = if ($p.Id -eq 'custom') { @(Get-TwPresetTweaks $p) } else { @($p.Tweaks) }
        foreach ($tid in $tweakList) {
            if ($seen.ContainsKey($tid)) { $errors += "PRESET: duplicate tweak $($p.Id) $tid"; continue }
            $seen[$tid] = $true
            if (-not $catById.ContainsKey($tid)) {
                $errors += "PRESET: unknown tweak $($p.Id) $tid"
                continue
            }
            $t = $catById[$tid]
            if ($t.Risk -eq 'Security' -or $t.EnableOnly) {
                $errors += "PRESET: security tweak $($p.Id) $tid"
            }
            if ($t.NoPreset -or $t.ConfirmOnly -or $t.Appx) {
                $errors += "PRESET: manual/appx tweak $($p.Id) $tid"
            }
            if ($p.Id -eq 'safe' -and $t.Risk -ne 'Safe') {
                $errors += "PRESET: non-safe tweak in safe $tid"
            }
            if ($p.Id -eq 'simple' -and ($t.Risk -ne 'Safe' -or $t.Level -ne 'Basic')) {
                $errors += "PRESET: non-basic or non-safe tweak in simple $tid"
            }
            if ($p.Id -eq 'laptop' -and $tid -eq 'perf.power') {
                $errors += 'PRESET: perf.power in laptop'
            }
            if ($p.Id -eq 'work' -and $tid -in 'svc.spooler', 'svc.wsearch', 'app.onedrive', 'app.phonelink') {
                $errors += "PRESET: forbidden work tweak $tid"
            }
            $referenced[$tid] = $t
        }
    }
    if ($referenced.Count) {
        foreach ($ge in Test-TwCatalog @($referenced.Values)) { $errors += "PRESET: $ge" }
    }
    return $errors
}

function Get-TwPresetConflicts([string[]]$PresetIds) {
    $selected = @()
    $seen = @{}
    foreach ($id in @($PresetIds)) {
        if (-not $id) { continue }
        $p = Get-TwPreset $id
        if ($p -and -not $seen.ContainsKey($p.Id)) {
            $seen[$p.Id] = $true
            $selected += $p
        }
    }
    $conflicts = @()
    $pairs = @{}
    for ($i = 0; $i -lt $selected.Count; $i++) {
        for ($j = $i + 1; $j -lt $selected.Count; $j++) {
            $a = $selected[$i]
            $b = $selected[$j]
            if ((@($a.Conflicts) -contains $b.Id) -or (@($b.Conflicts) -contains $a.Id)) {
                $pairKey = (@($a.Id, $b.Id) | Sort-Object) -join '|'
                if (-not $pairs.ContainsKey($pairKey)) {
                    $pairs[$pairKey] = $true
                    $aName = Get-TwText $a.Name
                    $bName = Get-TwText $b.Name
                    $conflicts += [pscustomobject]@{
                        Left = $a.Id
                        Right = $b.Id
                        LeftName = $aName
                        RightName = $bName
                        Message = (Get-TwText 'preset.conflict.pair') -f $aName, $bName
                    }
                }
            }
        }
    }
    return $conflicts
}

function Resolve-TwPresetSelection {
    param(
        [string[]]$PresetIds,
        [object[]]$Catalog,
        [hashtable]$StateMap = $null,
        [switch]$IncludeUnavailable,
        [string]$Experience = 'advanced'
    )
    $selected = @()
    $seenPresets = @{}
    foreach ($rawId in @($PresetIds)) {
        if (-not $rawId) { continue }
        $p = Get-TwPreset $rawId
        if (-not $p) { throw ((Get-TwText 'cli.unknown') -f $rawId) }
        if (-not $seenPresets.ContainsKey($p.Id)) {
            $seenPresets[$p.Id] = $true
            $selected += $p
        }
    }
    $uniquePresetIds = @(foreach ($sp in $selected) { $sp.Id })
    $conflicts = @(Get-TwPresetConflicts $uniquePresetIds)
    $catById = @{}
    foreach ($t in $Catalog) { if ($t.Id) { $catById[$t.Id] = $t } }

    $basicOnly = ($Experience -eq 'basic')
    $seenTweaks = @{}
    $allValid = New-Object System.Collections.Generic.List[object]
    $available = New-Object System.Collections.Generic.List[object]
    $skippedAdvanced = New-Object System.Collections.Generic.List[object]
    $notOnBattery = $false
    foreach ($p in $selected) {
        if ($p.NotOnBattery) { $notOnBattery = $true }
        foreach ($tid in @(Get-TwPresetTweaks $p)) {
            if ($seenTweaks.ContainsKey($tid)) { continue }
            $seenTweaks[$tid] = $true
            if (-not $catById.ContainsKey($tid)) { continue }
            $t = $catById[$tid]
            if ($t.Risk -eq 'Security' -or $t.EnableOnly -or $t.NoPreset -or $t.ConfirmOnly -or $t.Appx) { continue }
            $allValid.Add($t)
            $isAvailable = $true
            if (-not $IncludeUnavailable) {
                if ($null -ne $StateMap) {
                    $isAvailable = $StateMap.ContainsKey($tid) -and $StateMap[$tid] -ne 'NA'
                } else {
                    $isAvailable = Test-TwAvailable $t
                }
            }
            if ($isAvailable) {
                if ($basicOnly -and $t.Level -ne 'Basic') { $skippedAdvanced.Add($t) }
                else { $available.Add($t) }
            }
        }
    }
    $applied = 0
    $availArr = $available.ToArray()
    $tweakIds = @(foreach ($item in $availArr) { $item.Id })
    if ($null -ne $StateMap) {
        foreach ($t in $availArr) {
            if ($StateMap[$t.Id] -eq 'On') { $applied++ }
        }
    }
    $pct = if ($availArr.Count -gt 0) { [int][math]::Round(100 * $applied / $availArr.Count) } else { 0 }
    return [pscustomobject]@{
        PresetIds = $uniquePresetIds
        Presets = $selected
        Conflicts = $conflicts
        TweakIds = $tweakIds
        Tweaks = $availArr
        SkippedAdvanced = $skippedAdvanced.ToArray()
        TotalCount = $allValid.Count
        AvailableCount = $availArr.Count
        AppliedCount = $applied
        Percent = $pct
        NotOnBattery = $notOnBattery
    }
}

function Get-TwGamingSignals {
    $found = New-Object System.Collections.Generic.List[string]
    $steam = Get-TwRegValue 'HKCU:\Software\Valve\Steam' 'SteamPath'
    if ($steam -eq $script:D -or -not $steam) { $steam = Get-TwRegValue 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' 'InstallPath' }
    if ($steam -and $steam -ne $script:D) { $found.Add('Steam') }

    $pf86 = [Environment]::GetFolderPath('ProgramFilesX86')
    if ((Test-TwRegKey 'HKLM:\SYSTEM\CurrentControlSet\Services\FACEIT') -or
        (Test-TwRegKey 'HKLM:\SYSTEM\CurrentControlSet\Services\FACEITService') -or
        (Test-Path -LiteralPath "$env:ProgramFiles\FACEIT AC" -ErrorAction SilentlyContinue) -or
        (Test-Path -LiteralPath "$env:LOCALAPPDATA\FACEIT" -ErrorAction SilentlyContinue)) {
        $found.Add('FACEIT')
    }
    if ((Test-TwRegKey 'HKLM:\SYSTEM\CurrentControlSet\Services\vgc') -or
        (Test-TwRegKey 'HKLM:\SYSTEM\CurrentControlSet\Services\vgk') -or
        (Test-Path -LiteralPath "$env:ProgramFiles\Riot Vanguard" -ErrorAction SilentlyContinue)) {
        $found.Add('Riot Vanguard')
    }
    $epic = Get-TwRegValue 'HKLM:\SOFTWARE\WOW6432Node\Epic Games\EpicGamesLauncher' 'AppDataPath'
    if (($epic -and $epic -ne $script:D) -or
        ($pf86 -and (Test-Path -LiteralPath "$pf86\Epic Games\Launcher" -ErrorAction SilentlyContinue)) -or
        (Test-Path -LiteralPath "$env:ProgramFiles\Epic Games\Launcher" -ErrorAction SilentlyContinue)) {
        $found.Add('Epic Games')
    }
    return @($found)
}

function Test-TwDiscreteGamingGpu($SystemInfo) {
    if (-not $SystemInfo) { return $false }
    $vendors = @($SystemInfo.GpuVendors | Where-Object { $_ })
    $gpuName = [string]$SystemInfo.Gpu
    if ('NVIDIA' -in $vendors) { return $true }
    if ('AMD' -in $vendors) {
        if ($SystemInfo.HybridGpu -eq $true) { return $true }
        if ($gpuName -match 'Radeon.*(RX |Pro W|R[79]\s)') { return $true }
        if ($vendors.Count -eq 1 -and $gpuName -and $gpuName -notmatch 'Vega.*Graphics|\d{3,4}M\b|Radeon(\(TM\))? Graphics') { return $true }
    }
    return $false
}

function Get-TwPresetSuggestion {
    param(
        $SystemInfo = $null,
        [string[]]$GamingApps = $null
    )
    if ($null -eq $SystemInfo) { $SystemInfo = Get-TwSystemInfo }
    $apps = @()
    if ($PSBoundParameters.ContainsKey('GamingApps')) {
        $apps = @($GamingApps | Where-Object { $_ })
    } elseif ($SystemInfo -is [hashtable] -and $SystemInfo.ContainsKey('GamingApps')) {
        $apps = @($SystemInfo['GamingApps'] | Where-Object { $_ })
    } elseif ($SystemInfo.PSObject -and $SystemInfo.PSObject.Properties['GamingApps']) {
        $apps = @($SystemInfo.GamingApps | Where-Object { $_ })
    } else {
        $apps = @(Get-TwGamingSignals)
    }

    $ram = $SystemInfo.RamGB
    $lowRam = ($null -ne $ram -and [double]$ram -gt 0 -and [double]$ram -le 8)
    $isHdd = ($SystemInfo.SystemDisk -eq 'HDD')
    if ($lowRam -or $isHdd) {
        $reason = if ($lowRam -and $isHdd) {
            (Get-TwText 'preset.suggest.lowendBoth') -f $ram
        } elseif ($lowRam) {
            (Get-TwText 'preset.suggest.lowendRam') -f $ram
        } else {
            Get-TwText 'preset.suggest.lowendHdd'
        }
        return [pscustomobject]@{ PresetId = 'lowend'; Reason = $reason; Warning = ''; GamingApps = $apps }
    }
    if ($SystemInfo.DeviceType -eq 'Laptop') {
        if (Test-TwDiscreteGamingGpu $SystemInfo) {
            return [pscustomobject]@{
                PresetId = 'gaming'
                Reason = Get-TwText 'preset.suggest.laptopGaming'
                Warning = Get-TwText 'preset.suggest.acOnly'
                GamingApps = $apps
            }
        }
        return [pscustomobject]@{
            PresetId = 'laptop'
            Reason = Get-TwText 'preset.suggest.laptop'
            Warning = ''
            GamingApps = $apps
        }
    }
    if ($apps.Count -gt 0) {
        return [pscustomobject]@{
            PresetId = 'gaming'
            Reason = (Get-TwText 'preset.suggest.gaming') -f ($apps -join ', ')
            Warning = ''
            GamingApps = $apps
        }
    }
    return [pscustomobject]@{
        PresetId = 'universal'
        Reason = Get-TwText 'preset.suggest.universal'
        Warning = ''
        GamingApps = $apps
    }
}
