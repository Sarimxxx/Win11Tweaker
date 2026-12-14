#requires -Version 5.1
# Collectors only read the machine. Saving/exporting is an explicit UI action.
$script:TwMetricKeys = 'BootMs','RamBytes','Processes','RunningServices','Startup','TempBytes'

function Get-TwBootMs {
    try {
        $last = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop
        $xml = [xml]$last.ToXml()
        foreach ($entry in $xml.Event.EventData.Data) {
            if ($entry.Name -eq 'BootTime' -and $entry.InnerText -match '^\d+$') { return [long]$entry.InnerText }
        }
    } catch {}
    return $null
}

function Get-TwTempBytes([string]$Path = $env:TEMP) {
    if (-not (Test-TwPlainFolder $Path)) { return $null }
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push([IO.DirectoryInfo]::new($Path))
    $total = 0L
    while ($pending.Count) {
        $dir = $pending.Pop()
        try {
            if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $children = $dir.GetFileSystemInfos()
        } catch { continue }
        foreach ($file in $children) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($file -is [IO.DirectoryInfo]) { $pending.Push($file) }
            else { $total += $file.Length }
        }
    }
    $total
}

function Get-TwMetrics {
    $ram = $null
    try {
        $os = Get-CimInstance Win32_OperatingSystem -Property TotalVisibleMemorySize,FreePhysicalMemory -ErrorAction Stop
        if ($os.TotalVisibleMemorySize -and $null -ne $os.FreePhysicalMemory) {
            $ram = ([long]$os.TotalVisibleMemorySize - [long]$os.FreePhysicalMemory) * 1KB
        }
    } catch {}
    $processes = try { @(Get-Process -ErrorAction Stop).Count } catch { $null }
    $running = try { @(Get-Service -ErrorAction Stop | Where-Object { $_.Status -eq 'Running' }).Count } catch { $null }
    $startup = try { @(Get-TwStartupItems | Where-Object { $_.Enabled }).Count } catch { $null }
    [pscustomobject][ordered]@{
        CapturedUtc = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        BootMs = Get-TwBootMs; RamBytes = $ram; Processes = $processes
        RunningServices = $running; Startup = $startup; TempBytes = Get-TwTempBytes
    }
}

function Save-TwMetrics($Metrics) {
    $ErrorActionPreference = 'Stop'
    [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
    $name = 'metrics-' + [datetime]::UtcNow.ToString('yyyy-MM-dd_HH-mm-ss-fff') + '.json'
    Write-TwJson (Join-Path $script:TwHistoryDir $name) $Metrics
}

function Get-TwMetricHistory {
    foreach ($file in Get-ChildItem -LiteralPath $script:TwHistoryDir -Filter 'metrics-*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending) {
        if ($file.Length -gt 8192 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        try {
            $m = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json -ErrorAction Stop
            if ($m.CapturedUtc -notmatch '^\d{4}-\d\d-\d\dT\d{2}:\d{2}:\d{2}\.\d{3}Z$') { continue }
            $valid = $true
            foreach ($k in $script:TwMetricKeys) {
                if (-not $m.PSObject.Properties[$k] -or ($null -ne $m.$k -and ($m.$k -isnot [long] -and $m.$k -isnot [int] -or $m.$k -lt 0))) {
                    $valid = $false; break
                }
            }
            if ($valid) { $m }
        } catch { continue }
    }
}

function Format-TwMetric([string]$Key, $Value) {
    if ($null -eq $Value) { return Get-TwText 'state.na' }
    if ($Key -eq 'BootMs') { return ((Get-TwText 'metrics.seconds') -f ($Value / 1000)) }
    if ($Key -like '*Bytes') { return Format-TwSize $Value }
    return [string]$Value
}

function Compare-TwMetrics($Before, $After) {
    foreach ($k in $script:TwMetricKeys) {
        [pscustomobject]@{ Metric = (Get-TwText ('metrics.' + $k)); Before = (Format-TwMetric $k $Before.$k); After = (Format-TwMetric $k $After.$k) }
    }
}

function ConvertTo-TwMetricsMarkdown($Before, $After) {
    $lines = @(
        '# ' + (Get-TwText 'metrics.share')
        ''
        "| $(Get-TwText 'metrics.metric') | $(Get-TwText 'metrics.before') | $(Get-TwText 'metrics.after') |"
        '| --- | ---: | ---: |'
        foreach ($row in Compare-TwMetrics $Before $After) { "| $($row.Metric) | $($row.Before) | $($row.After) |" }
        ''
        Get-TwText 'metrics.hint'
    )
    return ($lines -join [Environment]::NewLine)
}
