#requires -Version 5.1
# Plans contain data only. No Apply/Revert block is ever invoked to discover its effects.
function New-TwChangeRow($Item, [string]$Kind, [string]$Path, $Before, $After) {
    if ($null -eq $After -or [string]$Before -ceq [string]$After) { return }
    [pscustomobject]@{
        Id = $Item.Id; Type = $Kind; Path = $Path
        Before = [string]$Before; After = [string]$After; Reboot = $Item.Reboot
    }
}

function Get-TwExtraChanges($Item, [bool]$Enable) {
    switch ($Item.Id) {
        'perf.bgsmart' {
            foreach ($r in Get-TwBackgroundSpecs) {
                $next = if ($Enable) { $r.On } else { $r.Off }
                New-TwChangeRow $Item Reg "$($r.P)\$($r.N)" (Get-TwRegValue $r.P $r.N) $next
            }
        }
        'perf.power' {
            $old = Get-TwPowerState
            if ($Item.PowerTarget) { $new = $Item.PowerTarget }
            elseif ($Enable) { $new = @{ Scheme = $script:TwBalanced; Overlay = $script:TwOverlay } }
            else {
                $new = Get-Content -LiteralPath $script:TwPowerFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            }
            foreach ($k in 'Scheme','Overlay') { New-TwChangeRow $Item Power $k $old.$k ([guid]$new.$k) }
        }
        'perf.hibernate' {
            $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
            New-TwChangeRow $Item Reg "$key\HibernateEnabled" (Get-TwRegValue $key 'HibernateEnabled') ([int]$Enable)
        }
        { $_ -in 'perf.pcieaspm', 'game.usbsuspend' } {
            if ($Item.Id -eq 'perf.pcieaspm') {
                $group = $script:TwPcieSubgroup; $setting = $script:TwPcieAspm; $file = 'pcie-ac-before.json'
            } else {
                $group = $script:TwUsbSubgroup; $setting = $script:TwUsbSuspend; $file = 'usb-ac-before.json'
            }
            $next = if ($null -ne $Item.AcTarget) { $Item.AcTarget } elseif ($Enable) { 0 } else { Get-TwPowerAcBackup $file 1 }
            New-TwChangeRow $Item Power "AC\$group\$setting" (Get-TwPowerAcIndex $group $setting) $next
        }
        { $_ -in 'game.windowed','game.vrropt' } {
            $name = if ($Item.Id -eq 'game.windowed') { 'SwapEffectUpgradeEnable' } else { 'VRROptimizeEnable' }
            $map = Get-TwDxSettings
            $old = if ($map.Contains($name)) { $map[$name] } else { $script:D }
            $next = if ($Enable) { 1 } else { $script:D }
            New-TwChangeRow $Item Reg "$GPU\DirectXUserGlobalSettings\$name" $old $next
        }
        'game.cs2gpu' {
            $next = if ($Enable) { 'GpuPreference=2;' } else { $script:D }
            New-TwChangeRow $Item Reg "$GPU\$script:Cs2Exe" (Get-TwRegValue $GPU $script:Cs2Exe) $next
        }
        'game.powerthrottle' {
            $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
            $exe = $script:TwSettings.powerThrottleExe
            if (-not $exe) { return }
            $next = if ($Enable) { 0 } else { $script:D }
            New-TwChangeRow $Item Reg "$key\$exe" (Get-TwRegValue $key $exe) $next
        }
        'ui.classicmenu' {
            $path = "$CLS\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}"
            if ($Enable) { New-TwChangeRow $Item Reg "$path\InprocServer32\@" (Get-TwRegValue "$path\InprocServer32" '') '' }
            elseif (Test-TwRegKey $path) { New-TwChangeRow $Item Reg $path (Get-TwText 'plan.tree') $script:D }
        }
        'exp.downloadsgroup' {
            if ($Enable) {
                foreach ($r in Get-TwDownloadsSpecs) { New-TwChangeRow $Item Reg "$($r.P)\$($r.N)" (Get-TwRegValue $r.P $r.N) $r.On }
            } elseif (Test-TwRegKey $script:TwDownloadsType) {
                New-TwChangeRow $Item Reg $script:TwDownloadsType (Get-TwText 'plan.tree') $script:D
            }
        }
        'app.onedrive' {
            $path = @(Get-TwRunKeys)[0].Approved
            New-TwChangeRow $Item Reg "$path\OneDrive" (Test-TwApprovedEnabled $path 'OneDrive') (-not $Enable)
        }
        'sec.defender' {
            $status = Get-MpPreference -ErrorAction Stop
            foreach ($k in 'DisableRealtimeMonitoring','DisableBehaviorMonitoring','DisableIOAVProtection','DisableScriptScanning') {
                New-TwChangeRow $Item Defender $k $status.$k $false
            }
        }
        'sec.cloud' { New-TwChangeRow $Item Defender 'MAPSReporting' (Get-MpPreference -ErrorAction Stop).MAPSReporting 2 }
    }
}

function Get-TwChangePlan([object[]]$Tweaks, [bool]$Enable) {
    $issues = @(Test-TwCatalog $Tweaks)
    if ($issues.Count) { throw ($issues -join ', ') }
    foreach ($t in $Tweaks) {
        if (-not $Enable -and $t.EnableOnly) { throw (Get-TwText 'guard.enableOnly') }
        if (-not (Test-TwAvailable $t)) { continue }
        foreach ($r in $t.Reg) {
            $next = if ($Enable) { $r.On } else { $r.Off }
            New-TwChangeRow $t Reg "$($r.P)\$($r.N)" (Get-TwRegValue $r.P $r.N) $next
        }
        foreach ($s in $t.Svc) {
            $old = Get-TwSvcStart $s.N
            if ($old -ne 'Absent') { New-TwChangeRow $t Svc $s.N $old $(if ($Enable) { $s.On } else { $s.Off }) }
        }
        foreach ($k in $t.Task) {
            $old = Get-TwTaskState $k
            if ($old -eq 'Absent') { continue }
            $next = if ($Enable) { 'Disabled' } else { 'Enabled' }
            if (($old -eq 'Disabled') -ne $Enable) { New-TwChangeRow $t Task $k $old $next }
        }
        if ($t.Appx) {
            $record = Join-Path $script:TwBackupDir ($t.Id + '.json')
            $saved = @()
            if (-not $Enable -and (Test-Path -LiteralPath $record)) {
                $saved = Get-Content -LiteralPath $record -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            }
            foreach ($name in $t.Appx) {
                $present = Test-TwAppxPresent $name
                if ($Enable -and $present) { New-TwChangeRow $t Appx $name (Get-TwText 'installed') (Get-TwText 'plan.unregister') }
                if (-not $Enable -and -not $present -and $saved -contains $name) {
                    New-TwChangeRow $t Appx $name (Get-TwText 'missing') (Get-TwText 'installed')
                }
            }
        }
        if ($t.Apply -and -not $t.Reg) { Get-TwExtraChanges $t $Enable }
    }
}

function New-TwOperation([object[]]$Tweaks, [bool]$Enable) {
    $rows = @(Get-TwChangePlan $Tweaks $Enable)
    $todo = @(foreach ($t in $Tweaks) { if ($rows.Id -contains $t.Id) { $t } })
    [pscustomobject]@{ Rows = $rows; Tweaks = $todo; Enable = $Enable }
}

function Get-TwOperations($Request) {
    $ErrorActionPreference = 'Stop'
    if ($Request.Kind -eq 'Snapshot') { Get-TwRestoreOperations $Request.Snapshot; return }
    $basicOnly = ($Request.Experience -eq 'basic')
    $items = @(foreach ($t in $script:TwCatalog) {
        if ($Request.Kind -eq 'RevertAll') {
            if (-not $t.NoRevertAll -and -not $t.EnableOnly -and (Get-TwTweakState $t) -in 'On','Partial') { $t }
            continue
        }
        if ($t.Id -notin $Request.Ids) { continue }
        if ($basicOnly -and $Request.Kind -in 'Preset','Recommended' -and $t.Level -ne 'Basic') { continue }
        if ($Request.Kind -eq 'Preset' -and ($t.NoPreset -or $t.EnableOnly -or $t.ConfirmOnly -or $t.Appx -or $t.Risk -eq 'Security')) {
            throw ((Get-TwText 'cli.manual') -f $t.Id)
        }
        if ($Request.Kind -in 'Recommended','Preset','Drift' -and (Get-TwTweakState $t) -notin 'Off','Partial') { continue }
        if ($Request.Kind -eq 'Drift' -and $t.Appx) {
            $record = Join-Path $script:TwBackupDir ($t.Id + '.json')
            if (-not [IO.File]::Exists($record)) { continue }
            $prior = [IO.File]::ReadAllText($record) | ConvertFrom-Json -ErrorAction Stop
            $subset = $t.Clone()
            $subset.Appx = @($t.Appx | Where-Object { $_ -in $prior })
            if ($subset.Appx.Count) { $subset }
        } elseif ($Request.Kind -ne 'Recommended' -or $t.Rec) { $t }
    })
    New-TwOperation $items ($Request.Kind -notin 'Revert','RevertAll')
}

function Get-TwPlanRows([object[]]$Operations) {
    foreach ($op in $Operations) { foreach ($row in $op.Rows) { $row } }
}

function Invoke-TwConfirmedPlan($Request, [object[]]$Approved) {
    $ErrorActionPreference = 'Stop'
    $operations = @(Get-TwOperations $Request)
    $rows = @(Get-TwPlanRows $operations)
    if (-not $rows.Count -or (ConvertTo-Json -InputObject $rows -Compress) -cne (ConvertTo-Json -InputObject $Approved -Compress)) {
        throw (Get-TwText 'plan.stale')
    }
    if ($Request.Batch -or $Request.Ids.Count -gt 1 -or $rows.Type -contains 'Appx' -or $Request.Kind -in 'Snapshot','Preset','Drift','Recommended','RevertAll') {
        Protect-TwBatch $script:TwCatalog
    }
    $failed = 0; $applied = 0
    $needs = [Collections.Generic.List[string]]::new()
    foreach ($op in $operations) {
        if (-not $op.Tweaks.Count) { continue }
        $result = Invoke-TwTweakList $op.Tweaks $op.Enable
        $failed += $result.Failed
        if ($op.Enable) { $applied += $result.Completed }
        if ($result.PSObject.Properties['RestartNeed'] -and $result.RestartNeed) { $needs.Add([string]$result.RestartNeed) }
        elseif ($result.Reboot) { $needs.Add('Reboot') }
    }
    if (-not $failed -and $Request.Kind -eq 'Snapshot' -and $operations.Count -and $operations[0].Metadata) {
        $meta = $operations[0].Metadata
        $Request.Modes = $meta.Modes
        if ($meta.Modes -contains 'custom') { $Request.Custom = $meta.Custom }
        $tracked = @($script:TwCatalog | Where-Object { $_.Id -in $meta.Applied } | ForEach-Object { $_.Id })
        [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
        Write-TwJson $script:TwAppliedFile @{ Ids = $tracked }
    }
    [pscustomobject]@{ Success = ($failed -eq 0); Applied = $applied; Request = $Request; RestartNeed = (Merge-TwRestartNeed $needs.ToArray()) }
}

function Invoke-TwPendingPlan([string[]]$EnableIds = @(), [string[]]$DisableIds = @(), [string]$PendingExe = '') {
    $ErrorActionPreference = 'Stop'
    $oldExe = if ($script:TwSettings) { $script:TwSettings.powerThrottleExe } else { '' }
    if ($PendingExe -and $script:TwSettings) { $script:TwSettings.powerThrottleExe = $PendingExe }
    try {
        $byId = @{}
        foreach ($item in $script:TwCatalog) { $byId[$item.Id] = $item }
        $enList = [Collections.Generic.List[object]]::new()
        $seenEn = @{}
        foreach ($id in @($EnableIds)) {
            if ($id -and $byId.ContainsKey($id) -and -not $seenEn.ContainsKey($id)) {
                $seenEn[$id] = $true; $enList.Add($byId[$id])
            }
        }
        $disList = [Collections.Generic.List[object]]::new()
        $seenDis = @{}
        foreach ($id in @($DisableIds)) {
            if ($id -and $byId.ContainsKey($id) -and -not $seenDis.ContainsKey($id) -and -not $seenEn.ContainsKey($id)) {
                $seenDis[$id] = $true; $disList.Add($byId[$id])
            }
        }
        $enOp = if ($enList.Count) { New-TwOperation $enList.ToArray() $true } else { [pscustomobject]@{ Rows = @(); Tweaks = @(); Enable = $true } }
        $disOp = if ($disList.Count) { New-TwOperation $disList.ToArray() $false } else { [pscustomobject]@{ Rows = @(); Tweaks = @(); Enable = $false } }
        $total = $enOp.Tweaks.Count + $disOp.Tweaks.Count
        if ($total -eq 0) {
            return [pscustomobject]@{
                Success = $true; Total = 0; Applied = 0; EnabledApplied = 0
                Failed = 0; FailedNames = @(); RestartNeed = 'None'
            }
        }
        $hasAppx = ($enOp.Rows.Type -contains 'Appx') -or ($disOp.Rows.Type -contains 'Appx') -or
                   (@($enOp.Tweaks + $disOp.Tweaks | Where-Object { $_.Appx }).Count -gt 0)
        if ($total -gt 1 -or $hasAppx) {
            Protect-TwBatch $script:TwCatalog
        }
        $applied = 0; $enabledApplied = 0; $failed = 0
        $failedNames = [Collections.Generic.List[string]]::new()
        $needs = [Collections.Generic.List[string]]::new()
        if ($enOp.Tweaks.Count) {
            $rEn = Invoke-TwTweakList $enOp.Tweaks $true
            $applied += [int]$rEn.Completed
            $enabledApplied += [int]$rEn.Completed
            $failed += [int]$rEn.Failed
            if ($rEn.PSObject.Properties['FailedNames']) { foreach ($fn in @($rEn.FailedNames)) { $failedNames.Add([string]$fn) } }
            if ($rEn.PSObject.Properties['RestartNeed'] -and $rEn.RestartNeed) { $needs.Add([string]$rEn.RestartNeed) }
            elseif ($rEn.Reboot) { $needs.Add('Reboot') }
        }
        if ($disOp.Tweaks.Count) {
            $rDis = Invoke-TwTweakList $disOp.Tweaks $false
            $applied += [int]$rDis.Completed
            $failed += [int]$rDis.Failed
            if ($rDis.PSObject.Properties['FailedNames']) { foreach ($fn in @($rDis.FailedNames)) { $failedNames.Add([string]$fn) } }
            if ($rDis.PSObject.Properties['RestartNeed'] -and $rDis.RestartNeed) { $needs.Add([string]$rDis.RestartNeed) }
            elseif ($rDis.Reboot) { $needs.Add('Reboot') }
        }
        return [pscustomobject]@{
            Success = ($failed -eq 0); Total = $total; Applied = $applied; EnabledApplied = $enabledApplied
            Failed = $failed; FailedNames = $failedNames.ToArray(); RestartNeed = (Merge-TwRestartNeed $needs.ToArray())
        }
    } finally {
        if ($PendingExe -and $script:TwSettings) { $script:TwSettings.powerThrottleExe = $oldExe }
    }
}
