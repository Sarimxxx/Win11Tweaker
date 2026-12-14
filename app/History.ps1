#requires -Version 5.1
# Snapshot inputs never supply executable code, registry targets or service/task names.
function Get-TwSnapshotSpecs($Item) {
    switch ($Item.Id) {
        'perf.bgsmart' { Get-TwBackgroundSpecs }
        'exp.downloadsgroup' { Get-TwDownloadsSpecs }
        default { foreach ($r in $Item.Reg) { $r } }
    }
}

function Write-TwSnapshot([string]$Directory, [object[]]$Catalog, $States) {
    $reg = [ordered]@{}
    $removed = @{}
    $ac = @{}
    $power = $null
    foreach ($t in $Catalog) {
        if ($States[$t.Id] -eq 'NA' -or $t.EnableOnly) { continue }
        foreach ($r in Get-TwSnapshotSpecs $t) {
            $reg["$($t.Id)|$($r.P)|$($r.N)"] = Get-TwRegValue $r.P $r.N
        }
        if ($t.Appx) {
            $file = Join-Path $script:TwBackupDir ($t.Id + '.json')
            if ([IO.File]::Exists($file)) {
                $saved = [IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop
                $removed[$t.Id] = @($t.Appx | Where-Object { $_ -in $saved -and -not (Test-TwAppxPresent $_) })
            }
        }
        switch ($t.Id) {
            'perf.power' { $power = Get-TwPowerState }
            'perf.pcieaspm' { $ac[$t.Id] = Get-TwPowerAcIndex $script:TwPcieSubgroup $script:TwPcieAspm }
            'game.usbsuspend' { $ac[$t.Id] = Get-TwPowerAcIndex $script:TwUsbSubgroup $script:TwUsbSuspend }
        }
    }
    $modes = @($script:TwSettings.activePreset) + @($script:TwSettings.addonPresets)
    $snapshot = [ordered]@{
        Schema = 1; Modes = @($modes | Where-Object { $_ }); Applied = @(Get-TwAppliedIds)
        Registry = $reg; Removed = $removed; Power = $power; AC = $ac; Custom = @($script:TwSettings.customTweaks)
    }
    Write-TwJson (Join-Path $Directory 'snapshot.json') $snapshot
}

function Read-TwSnapshotFile([string]$Directory, [string]$Name) {
    $file = [IO.FileInfo]::new((Join-Path $Directory $Name))
    if (-not $file.Exists -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -gt 4MB) {
        throw (Get-TwText 'history.invalid')
    }
    [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json -ErrorAction Stop
}

function Get-TwBackupHistory {
    if (-not (Test-TwPlainFolder $script:TwBackupDir)) { return }
    foreach ($dir in Get-ChildItem -LiteralPath $script:TwBackupDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending) {
        if ($dir.Name -notmatch '\A\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d-\d{3}\z' -or
            $dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        try {
            $date = [datetime]::ParseExact($dir.Name, 'yyyy-MM-dd_HH-mm-ss-fff', [Globalization.CultureInfo]::InvariantCulture)
            $states = Read-TwSnapshotFile $dir.FullName 'tweaks.json'
            if (-not @($states.PSObject.Properties).Count) { continue }
            $modes = @()
            $legacy = -not [IO.File]::Exists((Join-Path $dir.FullName 'snapshot.json'))
            if (-not $legacy) {
                $info = Read-TwSnapshotFile $dir.FullName 'snapshot.json'
                if ($info.Schema -ne 1) { continue }
                $modes = @($info.Modes | Where-Object { $_ -is [string] -and $_ -cin $script:TwPresets.Id } | Select-Object -Unique)
            }
            [pscustomobject]@{ Name = $dir.Name; Date = $date; Modes = $modes; Legacy = $legacy; Directory = $dir.FullName }
        } catch { continue }
    }
}

function Remove-TwExpiredBackups([int]$Days) {
    if ($Days -lt 1 -or $Days -gt 3650) { return }
    $cutoff = [datetime]::Now.AddDays(-$Days)
    $rootPath = [IO.Path]::GetFullPath($script:TwBackupDir)
    if ($rootPath -ne [IO.Path]::GetFullPath((Join-Path $script:TwDataRoot 'backups'))) { return }
    foreach ($entry in Get-TwBackupHistory | Select-Object -Skip 1) {
        if ($entry.Date -ge $cutoff) { continue }
        try {
            $path = [IO.Path]::GetFullPath($entry.Directory)
            if ([IO.Path]::GetDirectoryName($path) -ne $rootPath -or -not (Test-TwPlainFolder $path)) { continue }
            # Legacy snapshots have no manifest. Require both original inventory files.
            if ($entry.Legacy -and (-not [IO.File]::Exists((Join-Path $path 'appx.txt')) -or
                -not [IO.File]::Exists((Join-Path $path 'power.txt')))) { continue }
            # Leave incomplete backups, links, subdirectories and unrelated files alone.
            if (-not [IO.File]::Exists((Join-Path $path 'services.json')) -or
                -not [IO.File]::Exists((Join-Path $path 'tasks.json'))) { continue }
            $items = [IO.DirectoryInfo]::new($path).GetFileSystemInfos()
            if ($items | Where-Object {
                $_.Attributes -band [IO.FileAttributes]::ReparsePoint -or $_ -is [IO.DirectoryInfo] -or
                $_.Name -notmatch '\A(?:\d{3}\.reg|(?:services|tasks|tweaks|snapshot)\.json|(?:power|appx)\.txt)\z'
            }) { continue }
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
            Write-TwLog ((Get-TwText 'history.deleted') -f $entry.Name)
        } catch { Write-TwLog $_.Exception.Message 'WARN' }
    }
}

function Get-TwSavedRegSpec($Spec, $Value) {
    if ($Value -is [string] -and $Value -ceq $script:D) { $target = $script:D }
    elseif ($Spec.T -eq 'String' -and $Value -is [string] -and $Value.Length -le 8192 -and $Value -notmatch '[\x00-\x1F]') { $target = $Value }
    elseif ($Spec.T -eq 'DWord' -and ($Value -is [long] -or $Value -is [int])) { $target = [int]$Value }
    else { throw (Get-TwText 'history.invalid') }
    New-TwRegistrySpec $Spec.P $Spec.N $target $target $Spec.T
}

function Get-TwRestoreOperations([string]$Name) {
    $entry = Get-TwBackupHistory | Where-Object { $_.Name -ceq $Name } | Select-Object -First 1
    if (-not $entry) { throw (Get-TwText 'history.invalid') }
    $states = Read-TwSnapshotFile $entry.Directory 'tweaks.json'
    $services = Read-TwSnapshotFile $entry.Directory 'services.json'
    $tasks = Read-TwSnapshotFile $entry.Directory 'tasks.json'
    $info = if (-not $entry.Legacy) { Read-TwSnapshotFile $entry.Directory 'snapshot.json' }
    $on = [Collections.Generic.List[object]]::new()
    $off = [Collections.Generic.List[object]]::new()
    foreach ($item in $script:TwCatalog) {
        $id = $item.Id
        $state = $states.$id
        if ($item.EnableOnly -or $state -isnot [string] -or $state -notin 'On','Off','Partial' -or -not (Test-TwAvailable $item)) { continue }
        $t = $item.Clone()
        if ($info -and ($t.Reg -or $id -in 'perf.bgsmart','exp.downloadsgroup')) {
            $t.Reg = @(foreach ($r in Get-TwSnapshotSpecs $t) {
                $key = "$id|$($r.P)|$($r.N)"
                if ($info.Registry.PSObject.Properties[$key]) { Get-TwSavedRegSpec $r $info.Registry.$key }
            })
            if (-not $t.Reg.Count) { continue }
            # Restore literal values without overwriting them with a scripted default.
            if ($t.Apply) { $t.Remove('Apply'); $t.Remove('Revert'); $t.Reboot = 'Logoff' }
        } elseif ($t.Svc) {
            $t.Svc = @(foreach ($s in $item.Svc) {
                $mode = $services.($s.N)
                if ($mode -is [string] -and $mode -in 'Disabled','Automatic','AutoDelayed','Manual') {
                    New-TwServiceSpec $s.N $mode $mode
                }
            })
            if (-not $t.Svc.Count) { continue }
        } elseif ($t.Task) {
            foreach ($enabled in $false,$true) {
                $part = $item.Clone()
                $part.Task = @(foreach ($k in $item.Task) {
                    if ($tasks.$k -in 'Ready','Running','Queued','Disabled' -and ($tasks.$k -ne 'Disabled') -eq $enabled) { $k }
                })
                if ($part.Task.Count) { if ($enabled) { $off.Add($part) } else { $on.Add($part) } }
            }
            continue
        } elseif ($t.Appx) {
            # Only restore registrations with a local removal record. Never infer removal from absence alone.
            $prior = @($info.Removed.$id)
            $restore = $t.Clone(); $restore.Appx = @($t.Appx | Where-Object { $_ -notin $prior })
            if ($restore.Appx.Count -and ($info -or $state -eq 'Off')) { $off.Add($restore) }
            $t.Appx = @($t.Appx | Where-Object { $_ -in $prior })
            if ($t.Appx.Count) { $on.Add($t) }
            continue
        } elseif ($info -and $id -eq 'perf.power' -and $info.Power) {
            $t.PowerTarget = @{ Scheme = [guid]$info.Power.Scheme; Overlay = [guid]$info.Power.Overlay }
        } elseif ($info -and $id -in 'perf.pcieaspm','game.usbsuspend' -and $null -ne $info.AC.$id) {
            $value = [int]$info.AC.$id
            if ($value -lt 0 -or $value -gt 2) { throw (Get-TwText 'history.invalid') }
            $t.AcTarget = $value
        } else {
            if ($state -eq 'Partial' -or (Get-TwTweakState $item) -eq $state) { continue }
            if ($id -eq 'perf.power' -and $state -eq 'Off' -and -not [IO.File]::Exists($script:TwPowerFile)) { continue }
        }
        if ($state -eq 'On') { $on.Add($t) } else { $off.Add($t) }
    }
    foreach ($enabled in $false,$true) {
        $list = if ($enabled) { $on.ToArray() } else { $off.ToArray() }
        if (-not $list) { continue }
        $op = New-TwOperation @($list) $enabled
        if ($info) {
            $meta = @{ Applied = @($info.Applied); Modes = $entry.Modes; Custom = @($info.Custom) }
            $op | Add-Member NoteProperty Metadata $meta
        }
        $op
    }
}
