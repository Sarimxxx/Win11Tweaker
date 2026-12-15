#requires -Version 5.1
# Curated winget software catalog. Only exact IDs from config\apps.json are permitted.
# Arbitrary user-supplied winget IDs are strictly rejected.

$script:TwWingetStoreUrl = 'https://apps.microsoft.com/detail/9NBLGGH4NNS1'
$script:TwAppGroups = @('browsers', 'messengers', 'games', 'media', 'office', 'utilities', 'dev')

function Get-TwAppCatalog {
    param([string]$Path = '')
    if (-not $Path) { $Path = Join-Path $script:TwRoot 'config\apps.json' }
    if (-not [IO.File]::Exists($Path)) { return @() }
    $raw = [IO.File]::ReadAllText($Path)
    $entries = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    $seen = @{}
    $list = [Collections.Generic.List[object]]::new()
    foreach ($e in @($entries)) {
        if (-not $e -or $e.id -isnot [string] -or $e.name -isnot [string] -or $e.group -isnot [string] -or $e.key -isnot [string]) { continue }
        $id = $e.id.Trim()
        $grp = $e.group.Trim().ToLowerInvariant()
        $key = $e.key.Trim().ToLowerInvariant()
        if ($id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9.+_-]{1,127}\z' -or $id -notlike '*.*') { continue }
        if ($grp -cnotin $script:TwAppGroups -or $key -cnotmatch '\A[a-z0-9_-]{1,40}\z') { continue }
        if ($seen.ContainsKey($id)) { continue }
        $seen[$id] = $true
        $whatKey = 'sw.' + $key + '.what'
        $what = try { Get-TwText $whatKey } catch { '' }
        $list.Add([pscustomobject]@{
            Id    = $id
            Name  = $e.name.Trim()
            Group = $grp
            Key   = $key
            What  = $what
        })
    }
    return $list.ToArray()
}

function Test-TwAppIdAllowed([string]$Id, [object[]]$Catalog = $null) {
    if (-not $Id -or $Id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9.+_-]{1,127}\z') { return $false }
    if ($null -eq $Catalog) { $Catalog = @(Get-TwAppCatalog) }
    foreach ($item in $Catalog) {
        if ($item.Id -ceq $Id) { return $true }
    }
    return $false
}

function Test-TwWingetAvailable {
    try {
        $cmd = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
        if (-not $cmd) { $cmd = Get-Command 'winget' -ErrorAction SilentlyContinue }
        return ($null -ne $cmd)
    } catch { return $false }
}

function Invoke-TwWingetProcess {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [int]$TimeoutMs = -1
    )
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'winget.exe'
    $psi.Arguments = ($Arguments -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        # Drain both pipes at once: reading them one after another deadlocks when the other buffer fills.
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $timedOut = -not $proc.WaitForExit($TimeoutMs)
        if ($timedOut) { try { $proc.Kill() } catch {} }
        # Installers started by winget can inherit the pipes; never wait on them forever.
        $outText = if ($outTask.Wait(5000)) { $outTask.Result } else { '' }
        $errText = if ($errTask.Wait(5000)) { $errTask.Result } else { '' }
        $code = if ($timedOut) { -1 } else { [int]$proc.ExitCode }
        return [pscustomobject]@{ ExitCode = $code; Output = $outText; Error = $errText; TimedOut = $timedOut }
    } finally {
        $proc.Dispose()
    }
}

function Get-TwWingetInstalledIds([object[]]$Catalog = $null) {
    $installed = @{}
    if (-not (Test-TwWingetAvailable)) { return $installed }
    if ($null -eq $Catalog) { $Catalog = @(Get-TwAppCatalog) }
    try {
        $res = Invoke-TwWingetProcess -Arguments @('list', '--source', 'winget', '--disable-interactivity') -TimeoutMs 15000
        $stdout = $res.Output
        if ($stdout) {
            foreach ($item in $Catalog) {
                $esc = [regex]::Escape($item.Id)
                if ($stdout -match "(?i)(?:^|\s)$esc(?:\s|$)") {
                    $installed[$item.Id] = $true
                }
            }
        }
    } catch {}
    return $installed
}

function Invoke-TwWingetInstall {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [object[]]$Catalog = $null
    )
    if (-not (Test-TwAppIdAllowed $Id $Catalog)) {
        throw "Rejected unknown or invalid winget package ID: $Id"
    }
    if (-not (Test-TwWingetAvailable)) {
        throw (Get-TwText 'sw.missingTitle')
    }
    $wingetArgs = @(
        'install', '--id', $Id, '--exact', '--source', 'winget', '--silent',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
    )
    $res = Invoke-TwWingetProcess -Arguments $wingetArgs
    $code = [int]$res.ExitCode
    # 0 = installed; -1978335189 (0x8A15002B) = already installed & up to date
    $ok = ($code -eq 0 -or $code -eq -1978335189)
    return [pscustomobject]@{ Id = $Id; Success = $ok; ExitCode = $code; Output = ($res.Output + $res.Error).Trim() }
}

function Invoke-TwWingetInstallBatch {
    param(
        [Parameter(Mandatory = $true)][string[]]$Ids,
        [object[]]$Catalog = $null
    )
    if ($null -eq $Catalog) { $Catalog = @(Get-TwAppCatalog) }
    $byId = @{}
    foreach ($it in $Catalog) { $byId[$it.Id] = $it }
    $validIds = [Collections.Generic.List[string]]::new()
    foreach ($rawId in @($Ids)) {
        if (-not (Test-TwAppIdAllowed $rawId $Catalog)) {
            throw "Rejected unknown or invalid winget package ID: $rawId"
        }
        if (-not $validIds.Contains($rawId)) { $validIds.Add($rawId) }
    }
    $installed = 0
    $failed = [Collections.Generic.List[string]]::new()
    $total = $validIds.Count
    for ($i = 0; $i -lt $total; $i++) {
        if ($script:TwCancelToken -and $script:TwCancelToken.IsCancellationRequested) { break }
        $id = $validIds[$i]
        $name = if ($byId.ContainsKey($id)) { $byId[$id].Name } else { $id }
        $pct = if ($total -gt 0) { [int][math]::Floor((100.0 * $i) / $total) } else { 0 }
        if (Get-Command Send-TwProgress -ErrorAction SilentlyContinue) {
            Send-TwProgress $pct ((Get-TwText 'sw.installing') -f $name)
        }
        try {
            $res = Invoke-TwWingetInstall -Id $id -Catalog $Catalog
            if ($res -and $res.Success) { $installed++ }
            else { $failed.Add($name) }
        } catch {
            $failed.Add($name)
        }
    }
    if (Get-Command Send-TwProgress -ErrorAction SilentlyContinue) {
        Send-TwProgress 100 ((Get-TwText 'sw.installSummary') -f $installed, $total)
    }
    return [pscustomobject]@{
        Success   = ($failed.Count -eq 0)
        Installed = $installed
        Total     = $total
        Failed    = $failed.ToArray()
    }
}
