#requires -Version 5.1
# Read-only PC diagnostics. Never writes registry, services, tasks, packages, or settings.

$script:TwHealthCacheMinutes = 10

# Disk health thresholds (documented constants; only applied when the drive reports the metric).
$script:TwDiskWearWarn = 80       # SSD wear >= 80%: suggest planning a replacement.
$script:TwDiskWearCrit = 90       # SSD wear >= 90%: critical wear warning.
$script:TwDiskTempWarn = 60       # Drive temperature >= 60 C: elevated temperature notice.
$script:TwDiskFreeWarnPct = 10    # System drive free space < 10%: suggest Cleanup.

# Boot degradation scoring thresholds (milliseconds from Diagnostics-Performance EventData).
$script:TwBootSlowTotalMs = 45000
$script:TwBootVerySlowTotalMs = 60000
$script:TwBootItemWarnMs = 1000
$script:TwBootItemHighMs = 3000

# Official documentation links (HTTPS only; opened exclusively on user click via New-TwLinkButton).
$script:TwHealthLinks = [ordered]@{
    Faceit         = 'https://support.faceit.com/hc/en-us/articles/360014237259-Anti-Cheat-requirements'
    Vanguard       = 'https://support-valorant.riotgames.com/hc/en-us/articles/16941220890899-Addressing-VAN9001-or-VAN9003-Error-Codes-on-Windows-11'
    EasyAntiCheat  = 'https://www.easy.ac/en-us/support/'
    MicrosoftStore = 'https://support.microsoft.com/windows/microsoft-store-doesn-t-open-126a875d-8b72-def1-0af6-d325276a058b'
    NvidiaDrivers  = 'https://www.nvidia.com/Download/index.aspx'
    AmdDrivers     = 'https://www.amd.com/en/support/download/drivers.html'
    IntelDrivers   = 'https://www.intel.com/content/www/us/en/download-center/home.html'
}

function Test-TwHealthCacheFresh($Report, [datetime]$Now = [datetime]::UtcNow, [int]$TtlMinutes = $script:TwHealthCacheMinutes) {
    if (-not $Report -or -not $Report.PSObject.Properties['CapturedUtc'] -or -not $Report.CapturedUtc) { return $false }
    $captured = [datetime]::MinValue
    if ($Report.CapturedUtc -is [datetime]) {
        $captured = $Report.CapturedUtc.ToUniversalTime()
    } else {
        if (-not [datetime]::TryParseExact([string]$Report.CapturedUtc, 'o', [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::RoundtripKind, [ref]$captured)) { return $false }
        $captured = $captured.ToUniversalTime()
    }
    $age = ($Now.ToUniversalTime() - $captured).TotalMinutes
    return ($age -ge 0 -and $age -lt $TtlMinutes)
}

function Get-TwHealthScore([object[]]$Modules) {
    $earned = 0
    $possible = 0
    $issues = 0
    $breakdown = [Collections.Generic.List[object]]::new()
    foreach ($m in @($Modules)) {
        if (-not $m) { continue }
        $maxPts = [int]$m.MaxPoints
        $hasData = [bool]$m.HasData
        $modIssues = [int]$m.IssuesCount
        if ($hasData) {
            $pts = [math]::Max(0, [math]::Min($maxPts, [int]$m.EarnedPoints))
            $earned += $pts
            $possible += $maxPts
            $issues += $modIssues
            $ptsText = "$pts / $maxPts"
            $note = if ($modIssues -eq 0) { Get-TwText 'health.formula.ok' } else { (Get-TwText 'health.formula.issues') -f $modIssues }
        } else {
            $pts = $null
            $ptsText = Get-TwText 'state.na'
            $note = Get-TwText 'health.formula.noData'
        }
        $breakdown.Add([pscustomobject]@{
            Id        = [string]$m.Id
            Name      = [string]$m.Title
            HasData   = $hasData
            Earned    = $pts
            MaxPoints = $maxPts
            Points    = $ptsText
            Note      = $note
        })
    }

    if ($possible -le 0) {
        return [pscustomobject]@{
            Score       = $null
            Earned      = 0
            Possible    = 0
            IssuesCount = 0
            VerdictKey  = 'health.verdict.nodata'
            VerdictText = Get-TwText 'health.verdict.nodata'
            Breakdown   = $breakdown.ToArray()
        }
    }

    $score = [int][math]::Round((100.0 * $earned) / $possible)
    if ($score -lt 0) { $score = 0 }
    if ($score -gt 100) { $score = 100 }

    if ($score -ge 90 -and $issues -eq 0) {
        $verdictKey = 'health.verdict.excellent'
        $verdictText = Get-TwText $verdictKey
    } elseif ($score -ge 75) {
        $verdictKey = 'health.verdict.good'
        $verdictText = (Get-TwText $verdictKey) -f $issues
    } elseif ($score -ge 50) {
        $verdictKey = 'health.verdict.fair'
        $verdictText = (Get-TwText $verdictKey) -f $issues
    } else {
        $verdictKey = 'health.verdict.poor'
        $verdictText = (Get-TwText $verdictKey) -f $issues
    }

    return [pscustomobject]@{
        Score       = $score
        Earned      = $earned
        Possible    = $possible
        IssuesCount = $issues
        VerdictKey  = $verdictKey
        VerdictText = $verdictText
        Breakdown   = $breakdown.ToArray()
    }
}

function New-TwHealthModule {
    param(
        [string]$Id,
        [string]$Title,
        [int]$MaxPoints,
        [int]$EarnedPoints,
        [bool]$HasData,
        [string]$Summary = '',
        [string]$Note = '',
        [object[]]$Findings = @(),
        [object[]]$Rows = @(),
        [object[]]$Links = @(),
        [object[]]$RestoreItems = @()
    )
    $earned = if ($HasData) { [math]::Max(0, [math]::Min($MaxPoints, $EarnedPoints)) } else { 0 }
    [pscustomobject]@{
        Id           = $Id
        Title        = $Title
        MaxPoints    = $MaxPoints
        EarnedPoints = $earned
        HasData      = $HasData
        IssuesCount  = @($Findings).Count
        Summary      = $Summary
        Note         = $Note
        Findings     = @($Findings)
        Rows         = @($Rows)
        Links        = @($Links)
        RestoreItems = @($RestoreItems)
    }
}

function ConvertFrom-TwBootEventXml([string]$XmlText) {
    if ([string]::IsNullOrWhiteSpace($XmlText)) { return $null }
    try { $xml = [xml]$XmlText } catch { return $null }
    if (-not $xml.Event -or -not $xml.Event.System) { return $null }
    $idNode = $xml.Event.System.EventID
    $idText = if ($idNode -is [System.Xml.XmlElement]) { [string]$idNode.InnerText } else { [string]$idNode }
    if ($idText -notmatch '^\d+$') { return $null }
    $eventId = [int]$idText
    if ($eventId -lt 100 -or $eventId -gt 110) { return $null }

    $data = @{}
    if ($xml.Event.EventData -and $xml.Event.EventData.Data) {
        foreach ($node in @($xml.Event.EventData.Data)) {
            if ($node -and $node.Name) {
                $data[[string]$node.Name] = [string]$node.InnerText
            }
        }
    }

    if ($eventId -eq 100) {
        if ($data.ContainsKey('BootTime') -and $data['BootTime'] -match '^\d+$') {
            return [pscustomobject]@{ EventId = 100; Kind = 'Boot'; BootMs = [long]$data['BootTime'] }
        }
        return $null
    }

    $degMs = [long]0
    if ($data.ContainsKey('DegradationTime') -and $data['DegradationTime'] -match '^\d+$') {
        $degMs = [long]$data['DegradationTime']
    }
    if ($degMs -le 0) { return $null }

    $name = ''
    foreach ($field in 'FriendlyName', 'Name', 'FileName', 'AppName', 'DriverName', 'ServiceName') {
        if ($data.ContainsKey($field) -and -not [string]::IsNullOrWhiteSpace($data[$field])) {
            $name = $data[$field].Trim()
            break
        }
    }
    if (-not $name) { return $null }

    $fileName = if ($data.ContainsKey('FileName') -and -not [string]::IsNullOrWhiteSpace($data['FileName'])) {
        $data['FileName'].Trim()
    } else { '' }

    $kind = switch ($eventId) {
        101 { 'App' }
        102 { 'Driver' }
        103 { 'Service' }
        109 { 'Driver' }
        default { 'Other' }
    }

    return [pscustomobject]@{
        EventId       = $eventId
        Kind          = $kind
        Name          = $name
        FileName      = $fileName
        DegradationMs = $degMs
    }
}

function Get-TwBootEventLogData([int]$Days = 30) {
    $windowMs = [int64]$Days * 86400000L
    $xpath = "*[System[(EventID>=100 and EventID<=110) and TimeCreated[timediff(@SystemTime) <= $windowMs]]]"
    try {
        $events = @(Get-WinEvent -LogName 'Microsoft-Windows-Diagnostics-Performance/Operational' -FilterXPath $xpath -ErrorAction Stop)
        $xmls = [Collections.Generic.List[string]]::new()
        foreach ($ev in $events) {
            try { $xmls.Add($ev.ToXml()) } catch {}
        }
        return [pscustomobject]@{ AccessDenied = $false; Xmls = $xmls.ToArray(); Error = $null }
    } catch {
        $fqid = [string]$_.FullyQualifiedErrorId
        $msg = [string]$_.Exception.Message
        if ($fqid -like '*NoMatchingEventsFound*' -or $msg -match 'No events were found|События не найдены') {
            return [pscustomobject]@{ AccessDenied = $false; Xmls = @(); Error = $null }
        }
        if ($_.Exception -is [System.UnauthorizedAccessException] -or
            $msg -match 'Unauthorized|Access is denied|отказано в доступе|привилеги|недостаточно прав' -or
            -not (Test-TwAdmin)) {
            return [pscustomobject]@{ AccessDenied = $true; Xmls = @(); Error = $msg }
        }
        return [pscustomobject]@{ AccessDenied = $false; Xmls = @(); Error = $msg }
    }
}

function Find-TwMatchingStartupItem([string]$Name, [string]$FileName, [object[]]$StartupItems) {
    if (-not $StartupItems -or -not @($StartupItems).Count) { return $null }
    $tokens = [Collections.Generic.List[string]]::new()
    foreach ($raw in @($Name, $FileName)) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $clean = [IO.Path]::GetFileName($raw.Trim().Trim('"'))
        if ($clean) {
            $tokens.Add($clean.ToLowerInvariant())
            $noExt = [IO.Path]::GetFileNameWithoutExtension($clean)
            if ($noExt) { $tokens.Add($noExt.ToLowerInvariant()) }
        }
        $t = $raw.Trim().ToLowerInvariant()
        if ($t -and -not $tokens.Contains($t)) { $tokens.Add($t) }
    }
    foreach ($it in @($StartupItems)) {
        if (-not $it -or -not $it.Enabled) { continue }
        $itName = ([string]$it.Name).Trim().ToLowerInvariant()
        $itNameNoExt = [IO.Path]::GetFileNameWithoutExtension($itName)
        $cmdExe = ''
        $cmd = ([string]$it.Command).Trim()
        if ($cmd -match '^"([^"]+)"') { $cmdExe = $Matches[1] }
        elseif ($cmd -match '^(\S+)') { $cmdExe = $Matches[1] }
        $cmdBase = if ($cmdExe) { [IO.Path]::GetFileName($cmdExe).ToLowerInvariant() } else { '' }
        $cmdNoExt = if ($cmdBase) { [IO.Path]::GetFileNameWithoutExtension($cmdBase).ToLowerInvariant() } else { '' }
        foreach ($tok in $tokens) {
            if (-not $tok) { continue }
            if ($tok -eq $itName -or ($itNameNoExt -and $tok -eq $itNameNoExt) -or
                ($cmdBase -and $tok -eq $cmdBase) -or ($cmdNoExt -and $tok -eq $cmdNoExt)) {
                return $it
            }
        }
    }
    return $null
}

function Get-TwBootDiagnosis {
    param(
        [string[]]$EventXmls,
        [switch]$AccessDenied,
        [object[]]$StartupItems,
        [Nullable[long]]$BootMs = $null,
        [hashtable]$TweakStates = $null
    )
    $title = Get-TwText 'health.mod.boot'
    $denied = [bool]$AccessDenied
    $xmlList = @()
    if ($PSBoundParameters.ContainsKey('EventXmls') -or $AccessDenied) {
        $xmlList = @($EventXmls)
    } else {
        $logData = Get-TwBootEventLogData 30
        $denied = [bool]$logData.AccessDenied
        if (-not $denied -and $logData.Error) {
            return (New-TwHealthModule -Id 'boot' -Title $title -MaxPoints 25 -EarnedPoints 0 -HasData $false -Summary (Get-TwText 'health.boot.noAccess'))
        }
        $xmlList = @($logData.Xmls)
    }

    if ($denied) {
        return (New-TwHealthModule -Id 'boot' -Title $title -MaxPoints 25 -EarnedPoints 0 -HasData $false -Summary (Get-TwText 'health.boot.noAccess'))
    }

    $startup = if ($PSBoundParameters.ContainsKey('StartupItems')) { @($StartupItems) } else {
        try { @(Get-TwStartupItems) } catch { @() }
    }

    $latestBootMs = $BootMs
    $degradations = [Collections.Generic.List[object]]::new()
    foreach ($x in $xmlList) {
        $parsed = ConvertFrom-TwBootEventXml $x
        if (-not $parsed) { continue }
        if ($parsed.EventId -eq 100) {
            if ($null -eq $latestBootMs) { $latestBootMs = [long]$parsed.BootMs }
        } else {
            $degradations.Add($parsed)
        }
    }
    if ($null -eq $latestBootMs -and -not $PSBoundParameters.ContainsKey('EventXmls') -and (Get-Command Get-TwBootMs -ErrorAction SilentlyContinue)) {
        $latestBootMs = Get-TwBootMs
    }

    $groups = @{}
    foreach ($d in $degradations) {
        $key = $d.Name.ToLowerInvariant()
        if (-not $groups.ContainsKey($key)) {
            $groups[$key] = [pscustomobject]@{
                Name     = $d.Name
                Kind     = $d.Kind
                FileName = $d.FileName
                Count    = 0
                TotalMs  = [long]0
            }
        }
        $g = $groups[$key]
        $g.Count++
        $g.TotalMs += [long]$d.DegradationMs
        if (-not $g.FileName -and $d.FileName) { $g.FileName = $d.FileName }
        if ($g.Kind -eq 'Other' -and $d.Kind -ne 'Other') { $g.Kind = $d.Kind }
    }

    $top5 = @($groups.Values | ForEach-Object {
        [pscustomobject]@{
            Name     = $_.Name
            Kind     = $_.Kind
            FileName = $_.FileName
            Count    = $_.Count
            AvgMs    = [long][math]::Round($_.TotalMs / [double]$_.Count)
            TotalMs  = $_.TotalMs
        }
    } | Sort-Object -Property @{ Expression = { $_.AvgMs }; Descending = $true }, @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false } | Select-Object -First 5)

    $earned = 25
    $itemPenalty = 0
    $findings = [Collections.Generic.List[object]]::new()
    foreach ($item in $top5) {
        if ($item.AvgMs -ge $script:TwBootItemHighMs) { $itemPenalty += 4 }
        elseif ($item.AvgMs -ge $script:TwBootItemWarnMs) { $itemPenalty += 2 }
        else { $itemPenalty += 1 }

        $what = (Get-TwText 'health.boot.item') -f $item.Name, ($item.AvgMs / 1000.0), $item.Count
        $sev = if ($item.AvgMs -ge $script:TwBootItemHighMs) { 'Warn' } else { 'Info' }
        $why = ''
        $actKind = ''
        $actData = $null

        if ($item.Kind -eq 'Driver') {
            $why = Get-TwText 'health.boot.whyDriver'
        } elseif ($item.Kind -eq 'Service') {
            $why = Get-TwText 'health.boot.whyService'
        } else {
            $matched = Find-TwMatchingStartupItem $item.Name $item.FileName $startup
            if ($matched) {
                if (Test-TwStartupProtected $matched) {
                    $why = Get-TwText 'health.boot.whyProtected'
                } else {
                    $why = Get-TwText 'health.boot.whyStartup'
                    $actKind = 'DisableStartup'
                    $actData = $matched
                }
            } else {
                $why = Get-TwText 'health.boot.whyApp'
                $actKind = 'OpenStartup'
            }
        }

        $findings.Add([pscustomobject]@{
            What        = $what
            Why         = $why
            Severity    = $sev
            ActionKind  = $actKind
            ActionData  = $actData
            ActionLabel = ''
            Kind        = $item.Kind
            AvgMs       = $item.AvgMs
            Count       = $item.Count
        })
    }
    if ($itemPenalty -gt 15) { $itemPenalty = 15 }
    $earned -= $itemPenalty

    if ($null -ne $latestBootMs) {
        if ($latestBootMs -gt $script:TwBootVerySlowTotalMs) { $earned -= 10 }
        elseif ($latestBootMs -gt $script:TwBootSlowTotalMs) { $earned -= 5 }
    }

    if (($top5.Count -gt 0 -or ($null -ne $latestBootMs -and $latestBootMs -gt $script:TwBootSlowTotalMs)) -and
        $TweakStates -and $TweakStates.ContainsKey('perf.startupdelay') -and $TweakStates['perf.startupdelay'] -eq 'Off') {
        $findings.Add([pscustomobject]@{
            What        = Get-TwText 'health.boot.startupDelayWhat'
            Why         = Get-TwText 'health.boot.startupDelayWhy'
            Severity    = 'Info'
            ActionKind  = 'StageTweaks'
            ActionData  = @('perf.startupdelay')
            ActionLabel = ''
        })
    }

    $summary = if ($top5.Count -eq 0 -and $null -eq $latestBootMs) {
        Get-TwText 'health.boot.empty'
    } elseif ($top5.Count -eq 0) {
        (Get-TwText 'health.boot.okWithTime') -f ($latestBootMs / 1000.0)
    } elseif ($null -ne $latestBootMs) {
        (Get-TwText 'health.boot.slowWithTime') -f ($latestBootMs / 1000.0), $top5.Count
    } else {
        (Get-TwText 'health.boot.slowNoTime') -f $top5.Count
    }

    return (New-TwHealthModule -Id 'boot' -Title $title -MaxPoints 25 -EarnedPoints $earned -HasData $true -Summary $summary -Findings $findings.ToArray())
}

function Get-TwDiskRawData {
    $diskEntries = [Collections.Generic.List[object]]::new()
    try {
        $physical = @(Get-PhysicalDisk -ErrorAction Stop)
        foreach ($d in $physical) {
            $counter = $null
            try { $counter = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
            $diskEntries.Add([pscustomobject]@{
                FriendlyName     = [string]$d.FriendlyName
                MediaType        = [string]$d.MediaType
                HealthStatus     = [string]$d.HealthStatus
                Wear             = if ($counter) { $counter.Wear } else { $null }
                Temperature      = if ($counter) { $counter.Temperature } else { $null }
                ReadErrorsTotal  = if ($counter) { $counter.ReadErrorsTotal } else { $null }
                WriteErrorsTotal = if ($counter) { $counter.WriteErrorsTotal } else { $null }
                PowerOnHours     = if ($counter) { $counter.PowerOnHours } else { $null }
                HasCounter       = ($null -ne $counter)
            })
        }
    } catch {}

    $sysDrive = @{ Drive = $env:SystemDrive; FreeBytes = [int64]0; TotalBytes = [int64]0 }
    try {
        $vol = [IO.DriveInfo]::new($env:SystemDrive)
        $sysDrive.FreeBytes = [int64]$vol.AvailableFreeSpace
        $sysDrive.TotalBytes = [int64]$vol.TotalSize
    } catch {}

    return [pscustomobject]@{
        Disks       = $diskEntries.ToArray()
        SystemDrive = $sysDrive
    }
}

function Get-TwDiskDiagnosis {
    param(
        [object[]]$Disks,
        [hashtable]$SystemDrive,
        [hashtable]$CleanupSizes = $null,
        [object]$CleanupSummary = $null
    )
    $title = Get-TwText 'health.mod.disk'
    $diskList = @()
    $sysVol = $null
    if ($PSBoundParameters.ContainsKey('Disks') -or $PSBoundParameters.ContainsKey('SystemDrive')) {
        $diskList = @($Disks)
        $sysVol = $SystemDrive
    } else {
        $raw = Get-TwDiskRawData
        $diskList = @($raw.Disks)
        $sysVol = $raw.SystemDrive
    }

    $hasSysVol = ($null -ne $sysVol -and [int64]$sysVol.TotalBytes -gt 0)
    if (-not $diskList.Count -and -not $hasSysVol) {
        return (New-TwHealthModule -Id 'disk' -Title $title -MaxPoints 25 -EarnedPoints 0 -HasData $false -Summary (Get-TwText 'health.disk.noDetails'))
    }

    $earned = 25
    $rows = [Collections.Generic.List[object]]::new()
    $findings = [Collections.Generic.List[object]]::new()

    foreach ($d in $diskList) {
        if (-not $d) { continue }
        $name = if ($d.FriendlyName) { [string]$d.FriendlyName } else { 'Disk' }
        $mType = if ($d.MediaType -and $d.MediaType -notin 'Unspecified', 'Unknown') { [string]$d.MediaType } else { '' }
        $label = if ($mType) { "$name ($mType)" } else { $name }
        $health = if ($d.HealthStatus) { [string]$d.HealthStatus } else { '' }

        $metrics = [Collections.Generic.List[string]]::new()
        $wear = if ($d.PSObject.Properties['Wear'] -and $null -ne $d.Wear) { [int]$d.Wear } else { $null }
        $temp = if ($d.PSObject.Properties['Temperature'] -and $null -ne $d.Temperature) { [int]$d.Temperature } else { $null }
        $rErr = if ($d.PSObject.Properties['ReadErrorsTotal'] -and $null -ne $d.ReadErrorsTotal) { [int64]$d.ReadErrorsTotal } else { $null }
        $wErr = if ($d.PSObject.Properties['WriteErrorsTotal'] -and $null -ne $d.WriteErrorsTotal) { [int64]$d.WriteErrorsTotal } else { $null }
        $hours = if ($d.PSObject.Properties['PowerOnHours'] -and $null -ne $d.PowerOnHours) { [int64]$d.PowerOnHours } else { $null }

        if ($null -ne $wear -and $wear -ge 0 -and $wear -le 100) { $metrics.Add(((Get-TwText 'health.disk.metricWear') -f $wear)) }
        if ($null -ne $temp -and $temp -gt 0) { $metrics.Add(((Get-TwText 'health.disk.metricTemp') -f $temp)) }
        if ($null -ne $hours -and $hours -gt 0) { $metrics.Add(((Get-TwText 'health.disk.metricHours') -f $hours)) }
        if ($null -ne $rErr -and $rErr -gt 0) { $metrics.Add(((Get-TwText 'health.disk.metricReadErr') -f $rErr)) }
        if ($null -ne $wErr -and $wErr -gt 0) { $metrics.Add(((Get-TwText 'health.disk.metricWriteErr') -f $wErr)) }

        $hasCounter = if ($d.PSObject.Properties['HasCounter']) { [bool]$d.HasCounter } else { ($metrics.Count -gt 0) }
        $stateText = if ($health) { $health } else { Get-TwText 'state.na' }
        $verdict = ''
        $sev = ''

        if ($health -and $health -notin 'Healthy', 'OK', 'Unknown') {
            $verdict = Get-TwText 'health.disk.verdictUnhealthy'
            $sev = 'Danger'
            $earned -= 20
        } elseif ($null -ne $rErr -and $rErr -gt 0) {
            $verdict = Get-TwText 'health.disk.verdictErrors'
            $sev = 'Danger'
            $earned -= 20
        } elseif ($null -ne $wErr -and $wErr -gt 0) {
            $verdict = Get-TwText 'health.disk.verdictWriteErrors'
            $sev = 'Danger'
            $earned -= 20
        } elseif ($null -ne $wear -and $wear -ge $script:TwDiskWearCrit) {
            $verdict = (Get-TwText 'health.disk.verdictWear') -f $wear
            $sev = 'Danger'
            $earned -= 15
        } elseif ($null -ne $wear -and $wear -ge $script:TwDiskWearWarn) {
            $verdict = (Get-TwText 'health.disk.verdictWear') -f $wear
            $sev = 'Warn'
            $earned -= 8
        } elseif ($null -ne $temp -and $temp -ge $script:TwDiskTempWarn) {
            $verdict = (Get-TwText 'health.disk.verdictTemp') -f $temp
            $sev = 'Warn'
            $earned -= 5
        } elseif (-not $hasCounter -and $metrics.Count -eq 0) {
            $verdict = Get-TwText 'health.disk.noDetails'
        } else {
            $verdict = Get-TwText 'health.disk.verdictOk'
        }

        $meaningText = if ($metrics.Count -gt 0) { "$verdict ($($metrics -join ', '))" } else { $verdict }
        $rows.Add([pscustomobject]@{
            Component = $label
            State     = $stateText
            Meaning   = $meaningText
        })

        if ($sev) {
            $findings.Add([pscustomobject]@{
                What        = ((Get-TwText 'health.disk.errorWhat') -f $label, $verdict)
                Why         = $meaningText
                Severity    = $sev
                ActionKind  = ''
                ActionData  = $null
                ActionLabel = ''
            })
        }
    }

    if ($hasSysVol) {
        $drv = if ($sysVol.Drive) { [string]$sysVol.Drive } else { $env:SystemDrive }
        $freeB = [int64]$sysVol.FreeBytes
        $totalB = [int64]$sysVol.TotalBytes
        $freePct = [math]::Round((100.0 * $freeB) / [double]$totalB, 1)
        $isLow = ($freePct -lt $script:TwDiskFreeWarnPct)

        $rows.Add([pscustomobject]@{
            Component = ((Get-TwText 'health.disk.sysDrive') -f $drv)
            State     = ((Get-TwText 'health.disk.freeRow') -f (Format-TwSize $freeB), (Format-TwSize $totalB), $freePct)
            Meaning   = if ($isLow) { Get-TwText 'health.disk.freeLow' } else { Get-TwText 'health.disk.freeOk' }
        })

        if ($isLow) {
            $earned -= if ($freePct -lt 5) { 15 } else { 10 }
            $summaryObj = $CleanupSummary
            if (-not $summaryObj -and $script:TwCleanup -and (Get-Command Get-TwCleanupSummary -ErrorAction SilentlyContinue)) {
                $sel = @{}
                foreach ($c in $script:TwCleanup) {
                    if ($c.Rec -and -not $c.Danger) { $sel[$c.Id] = $true }
                }
                $sizes = $CleanupSizes
                if (-not $sizes -or -not $sizes.Count) {
                    $sizes = @{}
                    foreach ($c in $script:TwCleanup) {
                        if (-not $sel[$c.Id]) { continue }
                        if (-not (Test-TwAvailable $c)) { continue }
                        try { $sizes[$c.Id] = [int64](@(& $c.Size) | Select-Object -Last 1) } catch { $sizes[$c.Id] = [int64]0 }
                    }
                }
                $summaryObj = Get-TwCleanupSummary $script:TwCleanup $sel $sizes
            }
            $estBytes = if ($summaryObj -and $summaryObj.TotalBytes -gt 0) { [int64]$summaryObj.TotalBytes } else { [int64]0 }
            $whyLow = if ($estBytes -gt 0) {
                (Get-TwText 'health.disk.lowSpaceWhyEst') -f (Format-TwSize $estBytes)
            } else {
                Get-TwText 'health.disk.lowSpaceWhy'
            }
            $findings.Add([pscustomobject]@{
                What        = ((Get-TwText 'health.disk.lowSpaceWhat') -f $drv, (Format-TwSize $freeB), $freePct)
                Why         = $whyLow
                Severity    = if ($freePct -lt 5) { 'Danger' } else { 'Warn' }
                ActionKind  = 'OpenCleanup'
                ActionData  = $summaryObj
                ActionLabel = ''
            })
        }
    }

    $summary = if ($findings.Count -eq 0) {
        Get-TwText 'health.disk.summaryOk'
    } else {
        (Get-TwText 'health.disk.summaryIssues') -f $findings.Count
    }

    return (New-TwHealthModule -Id 'disk' -Title $title -MaxPoints 25 -EarnedPoints $earned -HasData $true -Summary $summary -Findings $findings.ToArray() -Rows $rows.ToArray())
}

# Anti-cheat services derived from $script:TwGuardServices in Core.ps1.
$script:TwAntiCheatGroups = @(
    @{ Name = 'FACEIT Anti-Cheat'; Services = @('FACEIT', 'FACEITService') },
    @{ Name = 'Riot Vanguard';     Services = @('vgc', 'vgk') },
    @{ Name = 'EasyAntiCheat';     Services = @('EasyAntiCheat', 'EasyAntiCheat_EOS') },
    @{ Name = 'BattlEye';          Services = @('BEService') }
)

function Get-TwAntiCheatRawData {
    $isAdmin = Test-TwAdmin
    $guard = @()
    try { $guard = @(Get-TwGuardStatus) } catch {}
    $guardMap = @{}
    foreach ($g in $guard) {
        if ($g -and $g.Name) { $guardMap[[string]$g.Name] = $g }
    }

    # Secure Boot via Confirm-SecureBootUEFI (handles non-admin and Legacy BIOS honestly)
    $sb = 'Unknown'
    try {
        $sbVal = Confirm-SecureBootUEFI -ErrorAction Stop
        $sb = if ($sbVal) { 'On' } else { 'Off' }
    } catch {
        $msg = [string]$_.Exception.Message
        if ($_.Exception -is [PlatformNotSupportedException] -or $msg -match 'not supported|Legacy') {
            $sb = 'Legacy'
        } elseif (-not $isAdmin -or $_.Exception -is [UnauthorizedAccessException] -or $msg -match 'Unauthorized|denied|administrator|привилеги|правах|отказано') {
            $sb = 'NeedAdmin'
        } elseif ($guardMap.ContainsKey('Secure Boot')) {
            $sb = if ($guardMap['Secure Boot'].Ok -eq $true) { 'On' } else { 'Off' }
        }
    }

    # TPM via Get-Tpm (admin) or Win32_Tpm fallback
    $tpm = 'Unknown'
    if ($isAdmin) {
        try {
            $tObj = Get-Tpm -ErrorAction Stop
            if ($tObj.TpmPresent -and $tObj.TpmReady) { $tpm = 'Ready' }
            elseif ($tObj.TpmPresent) { $tpm = 'NotReady' }
            else { $tpm = 'Absent' }
        } catch {
            try {
                $wt = Get-CimInstance -Namespace 'root\CIMV2\Security\MicrosoftTpm' -ClassName 'Win32_Tpm' -ErrorAction Stop
                if ($wt -and $wt.IsEnabled_InitialValue -and $wt.IsActivated_InitialValue) { $tpm = 'Ready' }
                elseif ($wt) { $tpm = 'NotReady' }
                else { $tpm = 'Absent' }
            } catch {}
        }
    } else {
        $tpm = 'NeedAdmin'
    }

    # VBS / HVCI via Win32_DeviceGuard (reusing Get-TwGuardStatus when available)
    $vbs = 'Unknown'; $hvci = 'Unknown'
    if ($guardMap.ContainsKey('VBS') -or $guardMap.ContainsKey('Memory Integrity (HVCI)')) {
        $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName 'Win32_DeviceGuard' -ErrorAction SilentlyContinue
        if ($dg) {
            $vbs = if ($dg.VirtualizationBasedSecurityStatus -eq 2) { 'On' } else { 'Off' }
            $hvci = if (@($dg.SecurityServicesRunning) -contains 2) { 'On' } else { 'Off' }
        }
    }

    # DEP & Defender RTP from Get-TwGuardStatus
    $dep = 'Unknown'; $depDetail = ''
    if ($guardMap.ContainsKey('DEP')) {
        $depDetail = [string]$guardMap['DEP'].Detail
        if ($depDetail -and $depDetail -ne '?') {
            $dep = if ($guardMap['DEP'].Ok -eq $true) { 'On' } else { 'Off' }
        }
    }

    $defKey = Get-TwText 'guard.defender'
    $defender = 'Unknown'
    if ($guardMap.ContainsKey($defKey) -and $null -ne $guardMap[$defKey].Ok) {
        $defender = if ($guardMap[$defKey].Ok -eq $true) { 'On' } else { 'Off' }
    }

    $svcStates = @{}
    foreach ($grp in $script:TwAntiCheatGroups) {
        foreach ($sn in $grp.Services) {
            if ($script:TwGuardServices -contains $sn) {
                $svcStates[$sn] = Get-TwSvcStart $sn
            }
        }
    }

    return [pscustomobject]@{
        IsAdmin    = $isAdmin
        SecureBoot = $sb
        Tpm        = $tpm
        Vbs        = $vbs
        Hvci       = $hvci
        Dep        = $dep
        DepDetail  = $depDetail
        Defender   = $defender
        Services   = $svcStates
    }
}

function Get-TwAntiCheatDiagnosis {
    param([object]$Snapshot = $null)
    $title = Get-TwText 'health.mod.anticheat'
    $snap = if ($null -ne $Snapshot) { $Snapshot } else { Get-TwAntiCheatRawData }

    $rows = [Collections.Generic.List[object]]::new()
    $findings = [Collections.Generic.List[object]]::new()
    $knownCount = 0
    $okCount = 0

    # Secure Boot
    $sb = [string]$snap.SecureBoot
    switch ($sb) {
        'On' {
            $knownCount++; $okCount++
            $rows.Add([pscustomobject]@{ Component = 'Secure Boot'; State = (Get-TwText 'enabled'); Meaning = (Get-TwText 'health.ac.sbOn') })
        }
        'Off' {
            $knownCount++
            $rows.Add([pscustomobject]@{ Component = 'Secure Boot'; State = (Get-TwText 'disabled'); Meaning = (Get-TwText 'health.ac.sbOff') })
            $findings.Add([pscustomobject]@{ What = ((Get-TwText 'health.ac.offTitle') -f 'Secure Boot'); Why = (Get-TwText 'health.ac.sbOff'); Severity = 'Warn'; ActionKind = ''; ActionData = $null; ActionLabel = '' })
        }
        'Legacy' {
            $knownCount++
            $rows.Add([pscustomobject]@{ Component = 'Secure Boot'; State = (Get-TwText 'health.ac.legacy'); Meaning = (Get-TwText 'health.ac.sbLegacy') })
            $findings.Add([pscustomobject]@{ What = 'Secure Boot (Legacy BIOS)'; Why = (Get-TwText 'health.ac.sbLegacy'); Severity = 'Warn'; ActionKind = ''; ActionData = $null; ActionLabel = '' })
        }
        'NeedAdmin' {
            $rows.Add([pscustomobject]@{ Component = 'Secure Boot'; State = (Get-TwText 'admin.required'); Meaning = (Get-TwText 'health.ac.needAdmin') })
        }
        default {
            $rows.Add([pscustomobject]@{ Component = 'Secure Boot'; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
        }
    }

    # TPM 2.0
    $tpm = [string]$snap.Tpm
    switch ($tpm) {
        'Ready' {
            $knownCount++; $okCount++
            $rows.Add([pscustomobject]@{ Component = 'TPM 2.0'; State = (Get-TwText 'ready'); Meaning = (Get-TwText 'health.ac.tpmOn') })
        }
        { $_ -in 'NotReady', 'Absent' } {
            $knownCount++
            $stLbl = if ($tpm -eq 'Absent') { Get-TwText 'missing' } else { Get-TwText 'unready' }
            $rows.Add([pscustomobject]@{ Component = 'TPM 2.0'; State = $stLbl; Meaning = (Get-TwText 'health.ac.tpmOff') })
            $findings.Add([pscustomobject]@{ What = ((Get-TwText 'health.ac.offTitle') -f 'TPM 2.0'); Why = (Get-TwText 'health.ac.tpmOff'); Severity = 'Warn'; ActionKind = ''; ActionData = $null; ActionLabel = '' })
        }
        'NeedAdmin' {
            $rows.Add([pscustomobject]@{ Component = 'TPM 2.0'; State = (Get-TwText 'admin.required'); Meaning = (Get-TwText 'health.ac.needAdmin') })
        }
        default {
            $rows.Add([pscustomobject]@{ Component = 'TPM 2.0'; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
        }
    }

    # VBS
    $vbs = [string]$snap.Vbs
    if ($vbs -eq 'On') {
        $knownCount++; $okCount++
        $rows.Add([pscustomobject]@{ Component = 'VBS'; State = (Get-TwText 'running'); Meaning = (Get-TwText 'health.ac.vbsOn') })
    } elseif ($vbs -eq 'Off') {
        $knownCount++
        $rows.Add([pscustomobject]@{ Component = 'VBS'; State = (Get-TwText 'stopped'); Meaning = (Get-TwText 'health.ac.vbsOff') })
    } else {
        $rows.Add([pscustomobject]@{ Component = 'VBS'; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
    }

    # Memory Integrity (HVCI)
    $hvci = [string]$snap.Hvci
    if ($hvci -eq 'On') {
        $knownCount++; $okCount++
        $rows.Add([pscustomobject]@{ Component = 'Memory Integrity (HVCI)'; State = (Get-TwText 'running'); Meaning = (Get-TwText 'health.ac.hvciOn') })
    } elseif ($hvci -eq 'Off') {
        $knownCount++
        $rows.Add([pscustomobject]@{ Component = 'Memory Integrity (HVCI)'; State = (Get-TwText 'stopped'); Meaning = (Get-TwText 'health.ac.hvciOff') })
        $findings.Add([pscustomobject]@{ What = ((Get-TwText 'health.ac.offTitle') -f 'Memory Integrity (HVCI)'); Why = (Get-TwText 'health.ac.hvciOff'); Severity = 'Info'; ActionKind = ''; ActionData = $null; ActionLabel = '' })
    } else {
        $rows.Add([pscustomobject]@{ Component = 'Memory Integrity (HVCI)'; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
    }

    # DEP
    $dep = [string]$snap.Dep
    $depDetail = if ($snap.PSObject.Properties['DepDetail'] -and $snap.DepDetail) { [string]$snap.DepDetail } else { '' }
    if ($dep -eq 'On') {
        $knownCount++; $okCount++
        $rows.Add([pscustomobject]@{ Component = 'DEP'; State = $(if ($depDetail) { $depDetail } else { Get-TwText 'enabled' }); Meaning = (Get-TwText 'health.ac.depOn') })
    } elseif ($dep -eq 'Off') {
        $knownCount++
        $rows.Add([pscustomobject]@{ Component = 'DEP'; State = $(if ($depDetail) { $depDetail } else { 'AlwaysOff' }); Meaning = (Get-TwText 'health.ac.depOff') })
        $findings.Add([pscustomobject]@{ What = ((Get-TwText 'health.ac.offTitle') -f 'DEP'); Why = (Get-TwText 'health.ac.depOff'); Severity = 'Warn'; ActionKind = ''; ActionData = $null; ActionLabel = '' })
    } else {
        $rows.Add([pscustomobject]@{ Component = 'DEP'; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
    }

    # Windows Defender RTP
    $defName = Get-TwText 'guard.defender'
    $def = [string]$snap.Defender
    if ($def -eq 'On') {
        $knownCount++; $okCount++
        $rows.Add([pscustomobject]@{ Component = $defName; State = (Get-TwText 'enabled'); Meaning = (Get-TwText 'health.ac.defOn') })
    } elseif ($def -eq 'Off') {
        $knownCount++
        $rows.Add([pscustomobject]@{ Component = $defName; State = (Get-TwText 'disabled'); Meaning = (Get-TwText 'health.ac.defOff') })
        $findings.Add([pscustomobject]@{
            What        = ((Get-TwText 'health.ac.offTitle') -f $defName)
            Why         = (Get-TwText 'health.ac.defOff')
            Severity    = 'Danger'
            ActionKind  = 'StageTweaks'
            ActionData  = @('sec.defender')
            ActionLabel = ''
        })
    } else {
        $rows.Add([pscustomobject]@{ Component = $defName; State = (Get-TwText 'health.ac.noReport'); Meaning = (Get-TwText 'health.ac.noReport') })
    }

    # Anti-cheat services (informational only; absent services never deduct points)
    $svcMap = if ($snap.PSObject.Properties['Services'] -and $snap.Services) { $snap.Services } else { @{} }
    foreach ($grp in $script:TwAntiCheatGroups) {
        $foundModes = [Collections.Generic.List[string]]::new()
        $anyDisabled = $false
        foreach ($sn in $grp.Services) {
            if ($svcMap.ContainsKey($sn) -and $svcMap[$sn] -and $svcMap[$sn] -ne 'Absent') {
                $mode = [string]$svcMap[$sn]
                $foundModes.Add("${sn}: $mode")
                if ($mode -eq 'Disabled') { $anyDisabled = $true }
            }
        }
        if (-not $foundModes.Count) {
            $rows.Add([pscustomobject]@{ Component = $grp.Name; State = (Get-TwText 'missing'); Meaning = (Get-TwText 'health.ac.svcAbsent') })
        } elseif ($anyDisabled) {
            $rows.Add([pscustomobject]@{ Component = $grp.Name; State = (Get-TwText 'disabled'); Meaning = (Get-TwText 'health.ac.svcDisabled') })
        } else {
            $rows.Add([pscustomobject]@{ Component = $grp.Name; State = (Get-TwText 'installed'); Meaning = ((Get-TwText 'health.ac.svcPresent') -f ($foundModes -join ', ')) })
        }
    }

    $links = @(
        [pscustomobject]@{ Title = (Get-TwText 'health.ac.linkFaceit'); Url = $script:TwHealthLinks.Faceit },
        [pscustomobject]@{ Title = (Get-TwText 'health.ac.linkVanguard'); Url = $script:TwHealthLinks.Vanguard },
        [pscustomobject]@{ Title = (Get-TwText 'health.ac.linkEac'); Url = $script:TwHealthLinks.EasyAntiCheat }
    )

    $hasData = ($knownCount -gt 0)
    $earned = if ($hasData) { [int][math]::Round((20.0 * $okCount) / [double]$knownCount) } else { 0 }

    return (New-TwHealthModule -Id 'anticheat' -Title $title -MaxPoints 20 -EarnedPoints $earned -HasData $hasData `
        -Summary (Get-TwText 'health.ac.summary') -Findings $findings.ToArray() -Rows $rows.ToArray() -Links $links)
}

function Get-TwOwnCatalogPaths {
    param(
        [object[]]$Catalog = $script:TwCatalog,
        [string[]]$AppliedIds = $null
    )
    $regSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $svcSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($allowed in @($script:TwAllowedWuPolicies)) {
        if ($allowed) { [void]$regSet.Add([string]$allowed) }
    }
    foreach ($t in @($Catalog)) {
        if (-not $t) { continue }
        foreach ($r in @($t.Reg)) {
            if ($r -and $r.P -and $null -ne $r.N) { [void]$regSet.Add("$($r.P)\$($r.N)") }
        }
        foreach ($s in @($t.Svc)) {
            if ($s -and $s.N) { [void]$svcSet.Add([string]$s.N) }
        }
    }
    $applied = if ($PSBoundParameters.ContainsKey('AppliedIds')) { @($AppliedIds) } else {
        try { @(Get-TwAppliedIds) } catch { @() }
    }
    return [pscustomobject]@{
        RegPaths   = $regSet
        Services   = $svcSet
        AppliedIds = $applied
    }
}

function Get-TwOptimizerTraces {
    param(
        [hashtable]$RegistryFixture = $null,
        [hashtable]$ServiceFixture = $null,
        [Nullable[bool]]$StorePresent = $null,
        [hashtable]$TweakStates = $null,
        [object[]]$Catalog = $script:TwCatalog,
        [string[]]$AppliedIds = $null,
        [string[]]$DriftIds = $null
    )
    $title = Get-TwText 'health.mod.traces'
    $own = if ($PSBoundParameters.ContainsKey('AppliedIds')) {
        Get-TwOwnCatalogPaths -Catalog $Catalog -AppliedIds $AppliedIds
    } else {
        Get-TwOwnCatalogPaths -Catalog $Catalog
    }

    $groups = [ordered]@{
        wu          = [Collections.Generic.List[string]]::new()
        defender    = [Collections.Generic.List[string]]::new()
        smartscreen = [Collections.Generic.List[string]]::new()
        firewall    = [Collections.Generic.List[string]]::new()
        store       = [Collections.Generic.List[string]]::new()
    }
    $restoreItems = [Collections.Generic.List[object]]::new()

    # 1. Check disabling policies against Guard regex & allowlist, excluding our own catalog and TwAllowedWuPolicies
    foreach ($rule in @($script:TwRestoreDefaultPolicies)) {
        $qualified = "$($rule.Path)\$($rule.Name)"
        if ($own.RegPaths.Contains($qualified)) { continue }
        if (-not (Test-TwProtectedValue $rule.Path $rule.Name)) { continue }

        $val = $script:D
        if ($null -ne $RegistryFixture) {
            if ($RegistryFixture.ContainsKey($qualified)) { $val = $RegistryFixture[$qualified] }
        } else {
            $val = Get-TwRegValue $rule.Path $rule.Name
        }
        if ($val -is [string] -and $val -eq $script:D) { continue }

        $matchedBad = $false
        foreach ($bad in @($rule.BadValues)) {
            if ($bad -is [string]) {
                if ([string]$val -ieq $bad) { $matchedBad = $true; break }
            } else {
                try { if ([int64]$val -eq [int64]$bad) { $matchedBad = $true; break } } catch {}
            }
        }
        if (-not $matchedBad) { continue }

        $groups[$rule.Group].Add($rule.Name)
        $restoreItems.Add([pscustomobject]@{
            Kind  = 'DeletePolicy'
            Path  = [string]$rule.Path
            Name  = [string]$rule.Name
            Group = [string]$rule.Group
        })
    }

    # 2. Check disabled core guarded services from TwGuardServices, excluding our own catalog services
    foreach ($sn in $script:TwRestoreDefaultServices.Keys) {
        if ($script:TwGuardServices -notcontains $sn) { continue }
        if ($own.Services.Contains($sn)) { continue }
        $rule = $script:TwRestoreDefaultServices[$sn]
        $startMode = if ($null -ne $ServiceFixture) {
            if ($ServiceFixture.ContainsKey($sn)) { [string]$ServiceFixture[$sn] } else { 'Manual' }
        } else {
            Get-TwSvcStart $sn
        }
        if ($startMode -eq 'Disabled') {
            $groups[$rule.Group].Add($sn)
            $restoreItems.Add([pscustomobject]@{
                Kind   = 'RestoreService'
                Name   = [string]$sn
                Target = [string]$rule.Default
                Group  = [string]$rule.Group
            })
        }
    }

    # 3. Check Microsoft Store presence (read-only; never auto-reinstall, link to Microsoft guide only)
    $hasStore = $true
    if ($null -ne $StorePresent) {
        $hasStore = [bool]$StorePresent
    } else {
        try {
            $pkg = Get-AppxPackage -Name 'Microsoft.WindowsStore' -ErrorAction SilentlyContinue
            $hasStore = ($null -ne $pkg)
        } catch { $hasStore = $true }
    }

    $findings = [Collections.Generic.List[object]]::new()
    $earned = 30
    $foreignCount = 0

    $groupMeta = [ordered]@{
        wu          = @{ What = 'health.traces.wuWhat';          Why = 'health.traces.wuWhy';          Sev = 'Danger' }
        defender    = @{ What = 'health.traces.defenderWhat';    Why = 'health.traces.defenderWhy';    Sev = 'Danger' }
        smartscreen = @{ What = 'health.traces.smartscreenWhat'; Why = 'health.traces.smartscreenWhy'; Sev = 'Warn' }
        firewall    = @{ What = 'health.traces.firewallWhat';    Why = 'health.traces.firewallWhy';    Sev = 'Danger' }
        store       = @{ What = 'health.traces.storeSvcWhat';    Why = 'health.traces.storeSvcWhy';    Sev = 'Warn' }
    }

    foreach ($gKey in $groupMeta.Keys) {
        $names = @($groups[$gKey])
        if (-not $names.Count) { continue }
        $foreignCount++
        $earned -= 10
        $meta = $groupMeta[$gKey]
        $findings.Add([pscustomobject]@{
            What        = ((Get-TwText $meta.What) -f ($names -join ', '))
            Why         = (Get-TwText $meta.Why)
            Severity    = $meta.Sev
            ActionKind  = ''
            ActionData  = $null
            ActionLabel = ''
            Group       = $gKey
        })
    }

    if (-not $hasStore) {
        $foreignCount++
        $earned -= 5
        $findings.Add([pscustomobject]@{
            What        = (Get-TwText 'health.traces.storeMissingWhat')
            Why         = (Get-TwText 'health.traces.storeMissingWhy')
            Severity    = 'Warn'
            ActionKind  = 'Link'
            ActionData  = $script:TwHealthLinks.MicrosoftStore
            ActionLabel = (Get-TwText 'health.traces.storeGuide')
            Group       = 'storeApp'
        })
    }

    # 4. Reuse Get-TwDrift for our own applied tweaks (never classified as foreign optimizer traces)
    $drifted = @()
    if ($PSBoundParameters.ContainsKey('DriftIds')) {
        $drifted = @($DriftIds | Where-Object { $_ })
    } elseif ($null -ne $TweakStates -and $TweakStates.Count -gt 0 -and (Get-Command Get-TwDrift -ErrorAction SilentlyContinue)) {
        $drifted = @(Get-TwDrift $TweakStates)
    }
    if ($drifted.Count -gt 0) {
        $findings.Add([pscustomobject]@{
            What        = ((Get-TwText 'health.traces.driftWhat') -f $drifted.Count)
            Why         = (Get-TwText 'health.traces.driftWhy')
            Severity    = 'Info'
            ActionKind  = 'StageTweaks'
            ActionData  = $drifted
            ActionLabel = ''
            Group       = 'drift'
        })
    }

    $summary = if ($foreignCount -eq 0) {
        Get-TwText 'health.traces.clean'
    } else {
        (Get-TwText 'health.traces.found') -f $foreignCount
    }

    return (New-TwHealthModule -Id 'traces' -Title $title -MaxPoints 30 -EarnedPoints $earned -HasData $true `
        -Summary $summary -Findings $findings.ToArray() -RestoreItems $restoreItems.ToArray())
}

function Get-TwGpuVendorInfo([string]$AdapterName) {
    if (-not $AdapterName) { return $null }
    $n = $AdapterName.ToLowerInvariant()
    if ($n -match 'nvidia|geforce|quadro|\brtx\b|\bgtx\b') {
        return [pscustomobject]@{ Vendor = 'NVIDIA'; Url = $script:TwHealthLinks.NvidiaDrivers }
    }
    if ($n -match '\bamd\b|radeon|firepro') {
        return [pscustomobject]@{ Vendor = 'AMD'; Url = $script:TwHealthLinks.AmdDrivers }
    }
    if ($n -match '\bintel\b|iris|uhd graphics|hd graphics|\barc\b') {
        return [pscustomobject]@{ Vendor = 'Intel'; Url = $script:TwHealthLinks.IntelDrivers }
    }
    return $null
}

function ConvertFrom-TwDriverDate($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) {
        if ($Value.Year -ge 2000 -and $Value.Year -le 2100) { return $Value.ToUniversalTime() }
        return $null
    }
    $s = ([string]$Value).Trim()
    if ($s -match '^(\d{4})(\d{2})(\d{2})') {
        try {
            $dt = [datetime]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], 0, 0, 0, [DateTimeKind]::Utc)
            if ($dt.Year -ge 2000 -and $dt.Year -le 2100) { return $dt }
        } catch {}
    }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
        if ($parsed.Year -ge 2000 -and $parsed.Year -le 2100) { return $parsed.ToUniversalTime() }
    }
    return $null
}

function Get-TwGpuDriverDiagnosis {
    param(
        [object[]]$Controllers,
        [datetime]$Now = [datetime]::UtcNow
    )
    $title = Get-TwText 'health.mod.gpu'
    $adapters = if ($PSBoundParameters.ContainsKey('Controllers')) {
        @($Controllers)
    } else {
        try {
            @(Get-CimInstance -ClassName Win32_VideoController -Property Name,DriverVersion,DriverDate -ErrorAction Stop)
        } catch { @() }
    }
    $hardware = @($adapters | Where-Object {
        $_ -and $_.Name -and $_.Name -notmatch 'Microsoft Basic Display|Microsoft Remote Display|Virtual Display|Meta Virtual|Parsec|Citrix|IddSampleDriver'
    })
    if (-not $hardware.Count) { $hardware = @($adapters | Where-Object { $_ -and $_.Name }) }
    if (-not $hardware.Count) {
        return (New-TwHealthModule -Id 'gpu' -Title $title -MaxPoints 10 -EarnedPoints 0 -HasData $false -Summary (Get-TwText 'health.gpu.noAdapters'))
    }

    $earned = 10
    $findings = [Collections.Generic.List[object]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $names = [Collections.Generic.List[string]]::new()
    $nowUtc = $Now.ToUniversalTime()
    $cutoff = $nowUtc.AddMonths(-12)

    foreach ($gpu in $hardware) {
        $name = ([string]$gpu.Name).Trim()
        $ver = if ($gpu.DriverVersion) { ([string]$gpu.DriverVersion).Trim() } else { '?' }
        $names.Add($name)
        $dt = ConvertFrom-TwDriverDate $gpu.DriverDate
        if ($null -eq $dt) {
            # Unknown date: explicitly zero penalty points
            $notes.Add(((Get-TwText 'health.gpu.unknownDate') -f $name))
            continue
        }
        if ($dt -lt $cutoff) {
            $months = [int][math]::Max(13, [math]::Floor(($nowUtc - $dt).TotalDays / 30.4375))
            $earned = [math]::Max(0, $earned - 5)
            $vendor = Get-TwGpuVendorInfo $name
            $actKind = if ($vendor) { 'Link' } else { '' }
            $actData = if ($vendor) { $vendor.Url } else { $null }
            $actLabel = if ($vendor) { (Get-TwText 'health.gpu.linkVendor') -f $vendor.Vendor } else { '' }
            $findings.Add([pscustomobject]@{
                What        = ((Get-TwText 'health.gpu.outdatedWhat') -f $name, $months, $ver)
                Why         = (Get-TwText 'health.gpu.outdatedWhy')
                Severity    = 'Warn'
                ActionKind  = $actKind
                ActionData  = $actData
                ActionLabel = $actLabel
            })
        }
    }

    $summary = if ($findings.Count -gt 0) {
        $findings[0].What
    } elseif ($notes.Count -gt 0 -and $notes.Count -eq $hardware.Count) {
        $notes[0]
    } else {
        (Get-TwText 'health.gpu.ok') -f ($names -join ', ')
    }
    return (New-TwHealthModule -Id 'gpu' -Title $title -MaxPoints 10 -EarnedPoints $earned -HasData $true `
        -Summary $summary -Note ($notes -join ' ') -Findings $findings.ToArray())
}

function Invoke-TwHealthCheck {
    param(
        [hashtable]$TweakStates = $null,
        [hashtable]$CleanupSizes = $null
    )
    Send-TwProgress 15 (Get-TwText 'health.mod.boot')
    $mBoot = Get-TwBootDiagnosis -TweakStates $TweakStates
    Send-TwProgress 35 (Get-TwText 'health.mod.disk')
    $mDisk = Get-TwDiskDiagnosis -CleanupSizes $CleanupSizes
    Send-TwProgress 55 (Get-TwText 'health.mod.anticheat')
    $mAc = Get-TwAntiCheatDiagnosis
    Send-TwProgress 75 (Get-TwText 'health.mod.traces')
    $mTraces = Get-TwOptimizerTraces -TweakStates $TweakStates
    Send-TwProgress 90 (Get-TwText 'health.mod.gpu')
    $mGpu = Get-TwGpuDriverDiagnosis

    $modules = @($mBoot, $mDisk, $mAc, $mTraces, $mGpu)
    $score = Get-TwHealthScore $modules
    $nowUtc = [datetime]::UtcNow
    Send-TwProgress 100 (Get-TwText 'nav.health')
    return [pscustomobject]@{
        CapturedUtc   = $nowUtc.ToString('o')
        CapturedLocal = $nowUtc.ToLocalTime().ToString('HH:mm')
        Score         = $score
        Modules       = $modules
    }
}

function Get-TwHealthSampleReport {
    $xml100 = '<Event><System><EventID>100</EventID></System><EventData><Data Name="BootTime">26400</Data></EventData></Event>'
    $xml101a = '<Event><System><EventID>101</EventID></System><EventData><Data Name="FriendlyName">Discord</Data><Data Name="FileName">Discord.exe</Data><Data Name="DegradationTime">4200</Data></EventData></Event>'
    $xml101b = '<Event><System><EventID>101</EventID></System><EventData><Data Name="FriendlyName">Discord</Data><Data Name="FileName">Discord.exe</Data><Data Name="DegradationTime">4200</Data></EventData></Event>'
    $xml102 = '<Event><System><EventID>102</EventID></System><EventData><Data Name="Name">nvlddmkm.sys</Data><Data Name="DegradationTime">2100</Data></EventData></Event>'
    $xml103 = '<Event><System><EventID>103</EventID></System><EventData><Data Name="FriendlyName">Print Spooler</Data><Data Name="DegradationTime">1400</Data></EventData></Event>'
    $sampleStartup = @(
        [pscustomobject]@{ Kind = 'Run'; Name = 'Discord'; Command = '"%LOCALAPPDATA%\Discord\Discord.exe"'; Scope = (Get-TwText 'scope.user'); Approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Enabled = $true }
    )
    $mBoot = Get-TwBootDiagnosis -EventXmls @($xml100, $xml101a, $xml101b, $xml102, $xml103) -StartupItems $sampleStartup -TweakStates @{ 'perf.startupdelay' = 'Off' }

    $sampleDisks = @(
        [pscustomobject]@{ FriendlyName = 'NVMe SSD 512 GB'; MediaType = 'SSD'; HealthStatus = 'Healthy'; Wear = 14; Temperature = 38; ReadErrorsTotal = 0; WriteErrorsTotal = 0; PowerOnHours = 2140; HasCounter = $true }
    )
    $mDisk = Get-TwDiskDiagnosis -Disks $sampleDisks -SystemDrive @{ Drive = 'C:'; FreeBytes = [int64]142GB; TotalBytes = [int64]512GB }

    $mAc = Get-TwAntiCheatDiagnosis -Snapshot ([pscustomobject]@{
        IsAdmin = $true; SecureBoot = 'On'; Tpm = 'Ready'; Vbs = 'On'; Hvci = 'On'; Dep = 'On'; DepDetail = 'OptIn'; Defender = 'On'
        Services = @{ FACEIT = 'Manual'; FACEITService = 'Absent'; vgc = 'Manual'; vgk = 'System'; EasyAntiCheat = 'Absent'; EasyAntiCheat_EOS = 'Absent'; BEService = 'Absent' }
    })

    $mTraces = Get-TwOptimizerTraces `
        -RegistryFixture @{ 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU\NoAutoUpdate' = 1 } `
        -ServiceFixture @{ wuauserv = 'Disabled'; BITS = 'Manual'; DoSvc = 'AutoDelayed'; WinDefend = 'Automatic'; SecurityHealthService = 'Manual'; wscsvc = 'AutoDelayed'; mpssvc = 'Automatic'; BFE = 'Automatic'; AppXSvc = 'Manual'; ClipSVC = 'Manual'; InstallService = 'Manual' } `
        -StorePresent $true -DriftIds @()

    $sampleNow = [datetime]::new(2026, 12, 15, 12, 0, 0, [DateTimeKind]::Utc)
    $mGpu = Get-TwGpuDriverDiagnosis -Controllers @(
        [pscustomobject]@{ Name = 'NVIDIA GeForce Sample GPU'; DriverVersion = '31.0.15.3623'; DriverDate = [datetime]::new(2024, 6, 1, 0, 0, 0, [DateTimeKind]::Utc) }
    ) -Now $sampleNow

    $modules = @($mBoot, $mDisk, $mAc, $mTraces, $mGpu)
    return [pscustomobject]@{
        CapturedUtc   = [datetime]::UtcNow.ToString('o')
        CapturedLocal = '14:30'
        Score         = (Get-TwHealthScore $modules)
        Modules       = $modules
    }
}
