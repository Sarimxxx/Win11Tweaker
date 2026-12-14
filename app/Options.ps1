#requires -Version 5.1
$script:TwVersion = '1.0.0'

function Get-TwDriftTaskSpec {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    [pscustomobject]@{
        Name = 'Win11Tweaker-Drift-' + $sid; Sid = $sid
        Program = Join-Path $PSHOME 'powershell.exe'
        Arguments = '-NoProfile -NonInteractive -STA -WindowStyle Hidden -File "' + (Join-Path $PSScriptRoot 'Tweaker.ps1') + '" -DriftCheck -NotifyDrift'
        Subscription = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name="Microsoft-Windows-WindowsUpdateClient"] and EventID=19]]</Select></Query></QueryList>'
    }
}

function New-TwScheduler { New-Object -ComObject 'Schedule.Service' }

function Get-TwTaskFolder {
    $service = New-TwScheduler
    $service.Connect()
    return $service.GetFolder('\')
}

function Test-TwDriftTask {
    $spec = Get-TwDriftTaskSpec
    $folder = Get-TwTaskFolder
    $existing = $folder.GetTasks(1) | Where-Object { $_.Name -eq $spec.Name } | Select-Object -First 1
    if (-not $existing) { return $false }
    if ($existing.Definition.RegistrationInfo.Source -ne 'Win11Tweaker.Drift' -or
        $existing.Definition.Actions.Count -ne 1 -or $existing.Definition.Actions.Item(1).Arguments -ne $spec.Arguments -or
        $existing.Definition.Actions.Item(1).Path -ne $spec.Program) { throw (Get-TwText 'drift.foreign') }
    return $true
}

function Set-TwDriftTask([bool]$Enable) {
    $ErrorActionPreference = 'Stop'
    if ((Test-TwDriftTask) -eq $Enable) { return }
    $spec = Get-TwDriftTaskSpec
    $service = New-TwScheduler
    $service.Connect()
    $folder = $service.GetFolder('\')
    if (-not $Enable) { $folder.DeleteTask($spec.Name, 0); return }
    $def = $service.NewTask(0)
    $def.RegistrationInfo.Source = 'Win11Tweaker.Drift'
    $def.RegistrationInfo.Description = Get-TwText 'drift.taskHint'
    $def.Settings.ExecutionTimeLimit = 'PT5M'
    $def.Settings.DisallowStartIfOnBatteries = $false; $def.Settings.StopIfGoingOnBatteries = $false
    $def.Principal.UserId = $spec.Sid
    $def.Principal.LogonType = 3 # TASK_LOGON_INTERACTIVE_TOKEN
    $def.Principal.RunLevel = 0 # TASK_RUNLEVEL_LUA
    $trigger = $def.Triggers.Create(0) # TASK_TRIGGER_EVENT
    $trigger.Subscription = $spec.Subscription
    $trigger.Delay = 'PT1M'
    $action = $def.Actions.Create(0)
    $action.Path = $spec.Program; $action.Arguments = $spec.Arguments
    # TASK_CREATE never overwrites another registration.
    $null = $folder.RegisterTaskDefinition($spec.Name, $def, 2, $spec.Sid, $null, 3)
}

function Get-TwReleaseRepo {
    $file = Join-Path $script:TwRoot 'config\app.json'
    try { $app = [IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop } catch { return }
    if ($app.owner -isnot [string] -or $app.repo -isnot [string] -or
        $app.owner -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9-]{0,38}\z' -or
        $app.repo -cnotmatch '\A[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}\z') { return }
    return ($app.owner + '/' + $app.repo)
}

function Get-TwReleaseInfo([string]$Repo, $Tag) {
    if ($Tag -isnot [string] -or $Tag -cnotmatch '\Av?(\d{1,8}\.\d{1,8}\.\d{1,8}(?:\.\d{1,8})?)\z') { return }
    $version = $Matches[1]
    $candidate = [version]$version
    $current = [version]$script:TwVersion
    if ([version]::new($candidate.Major,$candidate.Minor,$candidate.Build,[math]::Max(0,$candidate.Revision)) -le
        [version]::new($current.Major,$current.Minor,$current.Build,[math]::Max(0,$current.Revision))) { return }
    [pscustomobject]@{ Version = $version; Url = "https://github.com/$Repo/releases/tag/$Tag" }
}

function Get-TwUpdateCache([string]$Repo) {
    $file = Join-Path $script:TwHistoryDir 'github-check.json'
    if (-not [IO.File]::Exists($file)) { return }
    try {
        $cache = [IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop
        if ($cache.Repo -eq $Repo -and $cache.UtcTicks -is [long] -and $cache.UtcTicks -gt [datetime]::UtcNow.AddDays(-7).Ticks) { $cache }
    } catch {}
}

function Invoke-TwUpdateCheck {
    if ($script:TwSettings.checkUpdates -isnot [bool] -or -not $script:TwSettings.checkUpdates) { return }
    $repo = Get-TwReleaseRepo
    if (-not $repo) { return }
    [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
    $lockFile = Join-Path $script:TwHistoryDir 'github-check.lock'
    try { $lock = [IO.File]::Open($lockFile,'OpenOrCreate','ReadWrite','None') } catch { return }
    try {
        $cached = Get-TwUpdateCache $repo
        if ($cached) { return Get-TwReleaseInfo $repo $cached.Tag }
        $path = Join-Path $script:TwHistoryDir 'github-check.json'
        $data = @{ Repo = $repo; UtcTicks = [datetime]::UtcNow.Ticks; Tag = '' }
        # Count an attempted request as a check, including offline failures.
        Write-TwJson $path $data
        $uri = "https://api.github.com/repos/$repo/releases/latest"
        $response = Invoke-RestMethod -Uri $uri -Method Get -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 10 -UserAgent "Win11Tweaker/$script:TwVersion" -Headers @{ Accept = 'application/vnd.github+json' } -ErrorAction Stop
        $info = Get-TwReleaseInfo $repo $response.tag_name
        if ($info) { $data.Tag = $response.tag_name; Write-TwJson $path $data }
        return $info
    } catch { Write-TwLog (Get-TwText 'settings.offline') 'WARN' }
    finally { $lock.Dispose() }
}
