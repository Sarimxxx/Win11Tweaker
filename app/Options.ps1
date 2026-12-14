#requires -Version 5.1
. (Join-Path $PSScriptRoot 'Version.ps1')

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

function Get-TwDriftRegistration($Folder, $Spec) {
    $existing = $folder.GetTasks(1) | Where-Object { $_.Name -eq $spec.Name } | Select-Object -First 1
    if ($existing -and $existing.Definition.RegistrationInfo.Source -cne 'Win11Tweaker.Drift') {
        throw (Get-TwText 'drift.foreign')
    }
    return $existing
}

function Test-TwDriftTask {
    return [bool](Get-TwDriftRegistration (Get-TwTaskFolder) (Get-TwDriftTaskSpec))
}

function Set-TwDriftTask([bool]$Enable) {
    $ErrorActionPreference = 'Stop'
    $spec = Get-TwDriftTaskSpec
    $service = New-TwScheduler
    $service.Connect()
    $folder = $service.GetFolder('\')
    $existing = Get-TwDriftRegistration $folder $spec
    if (-not $Enable) {
        if ($existing) { $folder.DeleteTask($spec.Name, 0) }
        return
    }
    $flags = 2 # TASK_CREATE, never overwrite a new registration.
    if ($existing) {
        $actions = $existing.Definition.Actions
        if ($actions.Count -eq 1 -and $actions.Item(1).Arguments -eq $spec.Arguments -and
            $actions.Item(1).Path -eq $spec.Program -and $existing.Enabled) { return }
        $flags = 4 # TASK_UPDATE after a move, only for our own task.
    }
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
    $null = $folder.RegisterTaskDefinition($spec.Name, $def, $flags, $spec.Sid, $null, 3)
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
