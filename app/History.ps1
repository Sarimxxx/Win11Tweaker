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

function Format-TwPsLiteral([string]$Text) {
    return "'" + $Text.Replace("'", "''") + "'"
}

function New-TwEmergencyUndoScript {
    param(
        [string]$SnapshotDir = '',
        [object[]]$Catalog = $script:TwCatalog
    )
    if (-not $SnapshotDir) {
        $latest = Get-TwBackupHistory | Where-Object { -not $_.Legacy } | Select-Object -First 1
        if (-not $latest) { throw (Get-TwText 'backup.undoEmpty') }
        $SnapshotDir = $latest.Directory
    }
    $info = Read-TwSnapshotFile $SnapshotDir 'snapshot.json'
    if ($info.Schema -ne 1) { throw (Get-TwText 'history.invalid') }
    if (-not $Catalog -or -not $Catalog.Count) { throw (Get-TwText 'history.invalid') }
    $guardIssues = @(Test-TwCatalog $Catalog)
    if ($guardIssues.Count) { throw ($guardIssues -join '; ') }

    $allowedReg = @{}
    $allowedSvc = @{}
    foreach ($t in $Catalog) {
        if ($t.EnableOnly) { continue }
        foreach ($r in Get-TwSnapshotSpecs $t) {
            if (-not $r -or -not $r.P -or -not $r.N) { continue }
            if (Test-TwProtectedValue $r.P $r.N) { continue }
            $allowedReg["$($t.Id)|$($r.P)|$($r.N)"] = $r
        }
        foreach ($s in @($t.Svc)) {
            if (-not $s -or -not $s.N) { continue }
            if ($script:TwGuardServices -contains $s.N) { continue }
            if ($s.N -cnotmatch '\A[A-Za-z0-9._-]+\z') { continue }
            $allowedSvc[$s.N] = $true
        }
    }

    $lines = [Collections.Generic.List[string]]::new()
    $snapName = Split-Path -Leaf $SnapshotDir
    $lines.Add('#requires -Version 5.1')
    $lines.Add("# Win11 Tweaker Emergency Undo Script (Snapshot: $snapName)")
    $lines.Add('$ErrorActionPreference = ''Continue''')
    $lines.Add('$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)')
    $lines.Add('if (-not $isAdmin) { Write-Host ''Run this script as Administrator.'' -ForegroundColor Red; exit 1 }')
    $lines.Add('$answer = Read-Host ''Restore Windows settings from Win11 Tweaker snapshot? Type YES to continue''')
    $lines.Add('if ($answer -cne ''YES'') { Write-Host ''Cancelled.'' -ForegroundColor Yellow; exit 0 }')
    $lines.Add('')

    $regCount = 0
    if ($info.Registry) {
        foreach ($prop in $info.Registry.PSObject.Properties) {
            $key = $prop.Name
            if (-not $allowedReg.ContainsKey($key)) { continue }
            $spec = $allowedReg[$key]
            if (Test-TwProtectedValue $spec.P $spec.N) { continue }
            if ($spec.P -match '[\x00-\x1F]' -or $spec.N -match '[\x00-\x1F]') { continue }
            $null = Split-TwRegPath $spec.P
            $val = $prop.Value
            $pLit = Format-TwPsLiteral $spec.P
            $nLit = Format-TwPsLiteral $spec.N
            # Set-ItemProperty cannot create a key that was deleted after the snapshot.
            $ensureKey = "if (-not (Test-Path -LiteralPath $pLit)) { `$null = New-Item -Path $pLit -Force -ErrorAction SilentlyContinue }"
            if ($val -is [string] -and $val -ceq $script:D) {
                $lines.Add("Remove-ItemProperty -LiteralPath $pLit -Name $nLit -ErrorAction SilentlyContinue")
                $regCount++
            } elseif ($spec.T -eq 'DWord' -and ($val -is [int] -or $val -is [long])) {
                $lines.Add($ensureKey)
                $lines.Add("Set-ItemProperty -LiteralPath $pLit -Name $nLit -Value $([int]$val) -Type DWord -ErrorAction SilentlyContinue")
                $regCount++
            } elseif ($spec.T -in 'String', 'ExpandString' -and $val -is [string] -and $val.Length -le 8192 -and $val -notmatch '[\x00-\x1F]') {
                $vLit = Format-TwPsLiteral $val
                $lines.Add($ensureKey)
                $lines.Add("Set-ItemProperty -LiteralPath $pLit -Name $nLit -Value $vLit -Type $($spec.T) -ErrorAction SilentlyContinue")
                $regCount++
            }
        }
    }

    $svcCount = 0
    $svcPath = Join-Path $SnapshotDir 'services.json'
    if ([IO.File]::Exists($svcPath)) {
        $services = Read-TwSnapshotFile $SnapshotDir 'services.json'
        foreach ($svcName in @($allowedSvc.Keys | Sort-Object)) {
            if ($script:TwGuardServices -contains $svcName) { continue }
            if (-not $services.PSObject.Properties[$svcName]) { continue }
            $rawMode = $services.$svcName
            if ($rawMode -isnot [string]) { continue }
            $mapped = switch ($rawMode) {
                'Disabled'    { 'Disabled' }
                'Manual'      { 'Manual' }
                'Automatic'   { 'Automatic' }
                'AutoDelayed' { 'Automatic' }
                default       { $null }
            }
            if (-not $mapped) { continue }
            $lines.Add("Set-Service -Name $(Format-TwPsLiteral $svcName) -StartupType $(Format-TwPsLiteral $mapped) -ErrorAction SilentlyContinue")
            $svcCount++
        }
    }

    $lines.Add('')
    $lines.Add('Write-Host ''Done. Please restart Windows to finish restoring settings.'' -ForegroundColor Green')
    return [pscustomobject]@{
        Content       = ($lines -join "`r`n") + "`r`n"
        RegistryCount = $regCount
        ServiceCount  = $svcCount
        Snapshot      = $snapName
    }
}

function Save-TwEmergencyUndo {
    param(
        [string]$Destination = '',
        [string]$SnapshotDir = '',
        [object[]]$Catalog = $script:TwCatalog
    )
    if (-not $Destination) {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if (-not $desktop) { throw (Get-TwText 'history.invalid') }
        $Destination = Join-Path $desktop 'Win11Tweaker-Undo.ps1'
    }
    $res = New-TwEmergencyUndoScript -SnapshotDir $SnapshotDir -Catalog $Catalog
    [IO.File]::WriteAllText($Destination, $res.Content, [Text.UTF8Encoding]::new($true))
    return [pscustomobject]@{
        Path          = $Destination
        RegistryCount = $res.RegistryCount
        ServiceCount  = $res.ServiceCount
        Snapshot      = $res.Snapshot
    }
}
