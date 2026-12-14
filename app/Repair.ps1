#requires -Version 5.1
# =====================================================================
#  Win11 Tweaker — ремонт и диагностика (действия с подтверждением и логом)
# =====================================================================

function Test-TwSsdPresent {
    try {
        $disks = @(Get-CimInstance -Namespace 'root\Microsoft\Windows\Storage' -ClassName MSFT_PhysicalDisk -Property MediaType -ErrorAction Stop)
        foreach ($d in $disks) { if ([int]$d.MediaType -eq 4) { return $true } }
    } catch {}
    return ((Get-TwSystemInfo).SystemDisk -eq 'SSD')
}

function Get-TwStorageHealth {
    $ns = 'root\Microsoft\Windows\Storage'
    $rows = New-Object System.Collections.Generic.List[string]
    try {
        $disks = @(Get-CimInstance -Namespace $ns -ClassName MSFT_PhysicalDisk -ErrorAction Stop)
        foreach ($d in $disks) {
            $mType = switch ([int]$d.MediaType) { 3 { 'HDD' } 4 { 'SSD' } 5 { 'SCM' } default { 'Disk' } }
            $sizeGb = if ($d.Size) { '{0:N0} GB' -f ($d.Size / 1GB) } else { '?' }
            $health = if ($d.HealthStatus -eq 0 -or [string]$d.HealthStatus -eq 'Healthy') { Get-TwText 'repair.ssd.healthy' } else { [string]$d.HealthStatus }
            $wearText = 'N/A'
            $tempText = 'N/A'
            $hoursText = ''
            try {
                $rel = Get-StorageReliabilityCounter -PhysicalDisk $d -ErrorAction Stop
                if ($null -ne $rel) {
                    if ($null -ne $rel.Wear) { $wearText = "$($rel.Wear)%" }
                    if ($null -ne $rel.Temperature -and [int]$rel.Temperature -gt 0) { $tempText = "$($rel.Temperature) °C" }
                    if ($null -ne $rel.PowerOnHours -and [int]$rel.PowerOnHours -gt 0) {
                        $hoursText = ' · ' + ((Get-TwText 'repair.ssd.hours') -f $rel.PowerOnHours)
                    }
                }
            } catch {}
            $line = ((Get-TwText 'repair.ssd.line') -f $d.FriendlyName, $mType, $sizeGb, $health, $wearText, $tempText) + $hoursText
            $rows.Add($line)
            Write-TwLog $line 'INFO'
        }
    } catch {
        $msg = (Get-TwText 'repair.ssd.error') -f $_.Exception.Message
        $rows.Add($msg)
        Write-TwLog $msg 'WARN'
    }
    if (-not $rows.Count) {
        $empty = Get-TwText 'repair.ssd.empty'
        $rows.Add($empty)
        Write-TwLog $empty 'WARN'
    }
    return ($rows -join [Environment]::NewLine)
}

function Get-TwReliabilitySummary {
    $since = (Get-Date).AddDays(-7)
    $lines = New-Object System.Collections.Generic.List[string]
    try {
        $events = @(Get-WinEvent -FilterHashtable @{ LogName = @('Application', 'System'); Level = @(1, 2); StartTime = $since } -MaxEvents 40 -ErrorAction Stop)
        $grouped = @($events | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 6)
        $head = (Get-TwText 'repair.rel.summary') -f $events.Count
        $lines.Add($head)
        Write-TwLog $head 'INFO'
        foreach ($g in $grouped) {
            $sample = ([string]$g.Group[0].Message -split '[\r\n]+')[0]
            if ($sample.Length -gt 110) { $sample = $sample.Substring(0, 107) + '...' }
            $entry = "• $($g.Name) ($($g.Count)) — $sample"
            $lines.Add($entry)
            Write-TwLog $entry 'INFO'
        }
    } catch {
        $none = Get-TwText 'repair.rel.none'
        $lines.Add($none)
        Write-TwLog $none 'OK'
    }
    return ($lines -join [Environment]::NewLine)
}

function Invoke-TwRepairProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$Arguments = '',
        [string]$Title = '',
        [switch]$UnicodeOutput,
        [int]$FixedSeconds = 0,
        $CancelToken = $null
    )
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if ($UnicodeOutput) {
        $psi.StandardOutputEncoding = [Text.Encoding]::Unicode
        $psi.StandardErrorEncoding = [Text.Encoding]::Unicode
    } else {
        try {
            $oem = [Globalization.CultureInfo]::CurrentUICulture.TextInfo.OEMCodePage
            $enc = [Text.Encoding]::GetEncoding($oem)
            $psi.StandardOutputEncoding = $enc
            $psi.StandardErrorEncoding = $enc
        } catch {}
    }
    $proc = [Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    if (-not $proc.Start()) { throw ((Get-TwText 'repair.procFail') -f $FilePath) }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lastPct = -1
    $tail = New-Object System.Collections.Generic.List[string]
    $outTask = $proc.StandardOutput.ReadLineAsync()
    $errTask = $proc.StandardError.ReadLineAsync()
    $outDone = $false
    $errDone = $false
    try {
        while (-not ($proc.HasExited -and $outDone -and $errDone)) {
            if ($CancelToken -and $CancelToken.IsCancellationRequested) {
                try {
                    if (-not $proc.HasExited) {
                        & "$env:SystemRoot\System32\taskkill.exe" /PID $proc.Id /T /F 2>$null | Out-Null
                        if (-not $proc.HasExited) { $proc.Kill() }
                    }
                } catch {}
                Write-TwLog ((Get-TwText 'repair.cancelled') -f $Title) 'WARN'
                return [pscustomobject]@{ Cancelled = $true; ExitCode = -1; Summary = ((Get-TwText 'repair.cancelled') -f $Title) }
            }
            $active = @()
            if (-not $outDone) { $active += $outTask }
            if (-not $errDone) { $active += $errTask }
            if ($active.Count) {
                [void][Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]$active, 200)
            } else {
                Start-Sleep -Milliseconds 100
            }
            foreach ($pair in @(@('out', $outTask, $outDone), @('err', $errTask, $errDone))) {
                if ($pair[2] -or -not $pair[1].IsCompleted) { continue }
                $raw = $null
                if (-not $pair[1].IsFaulted -and -not $pair[1].IsCanceled) { $raw = $pair[1].Result }
                if ($null -eq $raw) {
                    if ($pair[0] -eq 'out') { $outDone = $true } else { $errDone = $true }
                    continue
                }
                if ($pair[0] -eq 'out') { $outTask = $proc.StandardOutput.ReadLineAsync() }
                else { $errTask = $proc.StandardError.ReadLineAsync() }
                $clean = ([string]$raw).Replace([string][char]0, '').Trim()
                if (-not $clean) { continue }
                if ($clean -match '(\d{1,3})(?:[.,]\d+)?\s*%') {
                    $pct = [math]::Min(100, [math]::Max(0, [int]$Matches[1]))
                    if ($pct -ne $lastPct) { $lastPct = $pct; Send-TwProgress $pct "$Title ($pct%)" }
                }
                if ($clean -notmatch '^\[=*\s*\d') {
                    $tail.Add($clean)
                    if ($tail.Count -gt 25) { $tail.RemoveAt(0) }
                    Write-TwLog $clean
                }
            }
            if ($FixedSeconds -gt 0 -and -not $proc.HasExited) {
                $pct = [math]::Min(99, [int](100 * $sw.Elapsed.TotalSeconds / $FixedSeconds))
                if ($pct -ne $lastPct) { $lastPct = $pct; Send-TwProgress $pct "$Title ($pct%)" }
            }
        }
        $proc.WaitForExit()
        Send-TwProgress 100 $Title
        $lastLine = if ($tail.Count) { $tail[$tail.Count - 1] } else { '' }
        return [pscustomobject]@{ Cancelled = $false; ExitCode = $proc.ExitCode; Summary = $lastLine }
    } finally {
        $proc.Dispose()
    }
}

function Reset-TwUpdateCache {
    $dlDir = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    $services = @('bits', 'wuauserv')
    $freed = [int64]0
    try {
        Send-TwProgress 15 (Get-TwText 'rep.wucache.stopping')
        foreach ($svc in $services) {
            Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
        }
        Send-TwProgress 50 (Get-TwText 'rep.wucache.cleaning')
        if ((Test-Path -LiteralPath $dlDir -PathType Container) -and (Test-TwPlainFolder $dlDir)) {
            $freed = Remove-TwFiles $dlDir 0
        }
    } finally {
        Send-TwProgress 85 (Get-TwText 'rep.wucache.starting')
        foreach ($svc in @('wuauserv', 'bits')) {
            Start-Service -Name $svc -ErrorAction SilentlyContinue
        }
    }
    $msg = (Get-TwText 'rep.wucache.done') -f (Format-TwSize $freed)
    Write-TwLog $msg 'OK'
    return $msg
}

$script:TwRepairs = @(
    @{ Id = 'rep.sfc'; Group = 'system'; Admin = $true; Cancellable = $true; Caution = $false
       Name = (Get-TwText 'rep.sfc.name'); Desc = (Get-TwText 'rep.sfc.desc'); Why = (Get-TwText 'rep.sfc.why')
       What = (Get-TwText 'rep.sfc.what'); Affects = (Get-TwText 'rep.sfc.affects') }
    @{ Id = 'rep.dism'; Group = 'system'; Admin = $true; Cancellable = $true; Caution = $false
       Name = (Get-TwText 'rep.dism.name'); Desc = (Get-TwText 'rep.dism.desc'); Why = (Get-TwText 'rep.dism.why')
       What = (Get-TwText 'rep.dism.what'); Affects = (Get-TwText 'rep.dism.affects') }
    @{ Id = 'rep.wucache'; Group = 'system'; Admin = $true; Cancellable = $false; Caution = $true
       Name = (Get-TwText 'rep.wucache.name'); Desc = (Get-TwText 'rep.wucache.desc'); Why = (Get-TwText 'rep.wucache.why')
       What = (Get-TwText 'rep.wucache.what'); Affects = (Get-TwText 'rep.wucache.affects') }
    @{ Id = 'rep.dns'; Group = 'network'; Admin = $false; Cancellable = $false; Caution = $false
       Name = (Get-TwText 'rep.dns.name'); Desc = (Get-TwText 'rep.dns.desc'); Why = (Get-TwText 'rep.dns.why')
       What = (Get-TwText 'rep.dns.what'); Affects = (Get-TwText 'rep.dns.affects') }
    @{ Id = 'rep.netreset'; Group = 'network'; Admin = $true; Cancellable = $false; Caution = $true
       Name = (Get-TwText 'rep.netreset.name'); Desc = (Get-TwText 'rep.netreset.desc'); Why = (Get-TwText 'rep.netreset.why')
       What = (Get-TwText 'rep.netreset.what'); Affects = (Get-TwText 'rep.netreset.affects') }
    @{ Id = 'rep.explorer'; Group = 'network'; Admin = $false; Cancellable = $false; Caution = $false
       Name = (Get-TwText 'rep.explorer.name'); Desc = (Get-TwText 'rep.explorer.desc'); Why = (Get-TwText 'rep.explorer.why')
       What = (Get-TwText 'rep.explorer.what'); Affects = (Get-TwText 'rep.explorer.affects') }
    @{ Id = 'rep.ssdhealth'; Group = 'storage'; Admin = $false; Cancellable = $false; Caution = $false; ReadOnly = $true
       Name = (Get-TwText 'rep.ssdhealth.name'); Desc = (Get-TwText 'rep.ssdhealth.desc'); Why = (Get-TwText 'rep.ssdhealth.why')
       What = (Get-TwText 'rep.ssdhealth.what'); Affects = (Get-TwText 'rep.ssdhealth.affects') }
    @{ Id = 'rep.trim'; Group = 'storage'; Admin = $true; Cancellable = $true; Caution = $false
       Available = { Test-TwSsdPresent }
       Name = (Get-TwText 'rep.trim.name'); Desc = (Get-TwText 'rep.trim.desc'); Why = (Get-TwText 'rep.trim.why')
       What = (Get-TwText 'rep.trim.what'); Affects = (Get-TwText 'rep.trim.affects') }
    @{ Id = 'rep.chkdsk'; Group = 'storage'; Admin = $true; Cancellable = $true; Caution = $false
       Name = (Get-TwText 'rep.chkdsk.name'); Desc = (Get-TwText 'rep.chkdsk.desc'); Why = (Get-TwText 'rep.chkdsk.why')
       What = (Get-TwText 'rep.chkdsk.what'); Affects = (Get-TwText 'rep.chkdsk.affects') }
    @{ Id = 'rep.battery'; Group = 'reports'; Admin = $false; Cancellable = $false; Caution = $false; ReadOnly = $true
       Available = { (Get-TwSystemInfo).HasBattery -eq $true }
       Name = (Get-TwText 'rep.battery.name'); Desc = (Get-TwText 'rep.battery.desc'); Why = (Get-TwText 'rep.battery.why')
       What = (Get-TwText 'rep.battery.what'); Affects = (Get-TwText 'rep.battery.affects') }
    @{ Id = 'rep.energy'; Group = 'reports'; Admin = $true; Cancellable = $true; Caution = $false; ReadOnly = $true
       Name = (Get-TwText 'rep.energy.name'); Desc = (Get-TwText 'rep.energy.desc'); Why = (Get-TwText 'rep.energy.why')
       What = (Get-TwText 'rep.energy.what'); Affects = (Get-TwText 'rep.energy.affects') }
    @{ Id = 'rep.reliability'; Group = 'reports'; Admin = $false; Cancellable = $false; Caution = $false; ReadOnly = $true
       Name = (Get-TwText 'rep.reliability.name'); Desc = (Get-TwText 'rep.reliability.desc'); Why = (Get-TwText 'rep.reliability.why')
       What = (Get-TwText 'rep.reliability.what'); Affects = (Get-TwText 'rep.reliability.affects') }
)

function Invoke-TwRepairAction([string]$Id, $CancelToken = $null) {
    $item = $script:TwRepairs | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $item) { throw ((Get-TwText 'cli.unknown') -f $Id) }
    if ($item.Admin -and -not (Test-TwAdmin)) { throw (Get-TwText 'admin.required') }
    Write-TwLog "$($item.Name)" 'STEP'
    switch ($Id) {
        'rep.sfc' {
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\sfc.exe" -Arguments '/scannow' -Title $item.Name -UnicodeOutput -CancelToken $CancelToken
            if ($r.Cancelled) { return [pscustomobject]@{ Id = $Id; Text = $r.Summary; ReportPath = '' } }
            $lvl = if ($r.ExitCode -eq 0) { 'OK' } else { 'WARN' }
            $done = (Get-TwText 'repair.exitCode') -f $item.Name, $r.ExitCode
            Write-TwLog $done $lvl
            return [pscustomobject]@{ Id = $Id; Text = ($done + $(if ($r.Summary) { " — $($r.Summary)" } else { '' })); ReportPath = '' }
        }
        'rep.dism' {
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\dism.exe" -Arguments '/Online /Cleanup-Image /RestoreHealth' -Title $item.Name -CancelToken $CancelToken
            if ($r.Cancelled) { return [pscustomobject]@{ Id = $Id; Text = $r.Summary; ReportPath = '' } }
            $lvl = if ($r.ExitCode -eq 0) { 'OK' } else { 'WARN' }
            $done = (Get-TwText 'repair.exitCode') -f $item.Name, $r.ExitCode
            Write-TwLog $done $lvl
            return [pscustomobject]@{ Id = $Id; Text = ($done + $(if ($r.Summary) { " — $($r.Summary)" } else { '' })); ReportPath = '' }
        }
        'rep.wucache' {
            $summary = Reset-TwUpdateCache
            return [pscustomobject]@{ Id = $Id; Text = $summary; ReportPath = '' }
        }
        'rep.dns' {
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\ipconfig.exe" -Arguments '/flushdns' -Title $item.Name
            $done = if ($r.Summary) { $r.Summary } else { (Get-TwText 'action.done') -f $item.Name }
            Write-TwLog $done 'OK'
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = '' }
        }
        'rep.netreset' {
            $r1 = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\netsh.exe" -Arguments 'winsock reset' -Title "$($item.Name) (Winsock)"
            $r2 = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\netsh.exe" -Arguments 'int ip reset' -Title "$($item.Name) (TCP/IP)"
            $exitCode = if ($r1.ExitCode -ne 0) { $r1.ExitCode } else { $r2.ExitCode }
            $done = (Get-TwText 'rep.netreset.done') -f $exitCode
            Write-TwLog $done 'WARN'
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = '' }
        }
        'rep.explorer' {
            Restart-TwExplorer
            $done = (Get-TwText 'action.done') -f $item.Name
            Write-TwLog $done 'OK'
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = '' }
        }
        'rep.ssdhealth' {
            $summary = Get-TwStorageHealth
            return [pscustomobject]@{ Id = $Id; Text = $summary; ReportPath = '' }
        }
        'rep.trim' {
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\defrag.exe" -Arguments "$env:SystemDrive /L /U" -Title $item.Name -CancelToken $CancelToken
            if ($r.Cancelled) { return [pscustomobject]@{ Id = $Id; Text = $r.Summary; ReportPath = '' } }
            $done = (Get-TwText 'repair.exitCode') -f $item.Name, $r.ExitCode
            Write-TwLog $done $(if ($r.ExitCode -eq 0) { 'OK' } else { 'WARN' })
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = '' }
        }
        'rep.chkdsk' {
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\chkdsk.exe" -Arguments "$env:SystemDrive /scan" -Title $item.Name -CancelToken $CancelToken
            if ($r.Cancelled) { return [pscustomobject]@{ Id = $Id; Text = $r.Summary; ReportPath = '' } }
            $done = (Get-TwText 'repair.exitCode') -f $item.Name, $r.ExitCode
            Write-TwLog $done $(if ($r.ExitCode -eq 0) { 'OK' } else { 'WARN' })
            return [pscustomobject]@{ Id = $Id; Text = ($done + $(if ($r.Summary) { " — $($r.Summary)" } else { '' })); ReportPath = '' }
        }
        'rep.battery' {
            [void][IO.Directory]::CreateDirectory($script:TwLogDir)
            $out = Join-Path $script:TwLogDir 'battery-report.html'
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\powercfg.exe" -Arguments ('/batteryreport /output "{0}"' -f $out) -Title $item.Name
            if (-not (Test-Path -LiteralPath $out -PathType Leaf)) { throw ((Get-TwText 'repair.reportFail') -f $r.ExitCode) }
            $done = (Get-TwText 'repair.reportSaved') -f $out
            Write-TwLog $done 'OK'
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = $out }
        }
        'rep.energy' {
            [void][IO.Directory]::CreateDirectory($script:TwLogDir)
            $out = Join-Path $script:TwLogDir 'energy-report.html'
            $r = Invoke-TwRepairProcess -FilePath "$env:SystemRoot\System32\powercfg.exe" -Arguments ('/energy /output "{0}" /duration 60' -f $out) -Title $item.Name -FixedSeconds 60 -CancelToken $CancelToken
            if ($r.Cancelled) { return [pscustomobject]@{ Id = $Id; Text = $r.Summary; ReportPath = '' } }
            if (-not (Test-Path -LiteralPath $out -PathType Leaf)) { throw ((Get-TwText 'repair.reportFail') -f $r.ExitCode) }
            $done = (Get-TwText 'repair.reportSaved') -f $out
            Write-TwLog $done 'OK'
            return [pscustomobject]@{ Id = $Id; Text = $done; ReportPath = $out }
        }
        'rep.reliability' {
            $summary = Get-TwReliabilitySummary
            return [pscustomobject]@{ Id = $Id; Text = $summary; ReportPath = '' }
        }
    }
}
