#requires -Version 5.1
# Only allow catalog sources and destinations derived from their local paths.
$script:TwMoves = @(
    @{ Id = 'dxcache'; Rec = $true; Name = (Get-TwText 'move.dxcache.name'); Src = "$env:LOCALAPPDATA\NVIDIA\DXCache"; Procs = @()
       Desc = (Get-TwText 'move.dxcache.desc') }
    @{ Id = 'minecraft'; Rec = $true; Name = (Get-TwText 'move.minecraft.name'); Src = "$env:APPDATA\.minecraft"; Procs = @('javaw', 'TLauncher')
       Desc = (Get-TwText 'move.minecraft.desc') }
    @{ Id = 'capcut'; Rec = $true; Name = (Get-TwText 'move.capcut.name'); Src = "$env:LOCALAPPDATA\CapCut"; Procs = @('CapCut')
       Desc = (Get-TwText 'move.capcut.desc') }
    @{ Id = 'ollama'; Rec = $true; Name = (Get-TwText 'move.ollama.name'); Src = "$env:LOCALAPPDATA\Programs\Ollama"; Procs = @('ollama', 'ollama app')
       Desc = (Get-TwText 'move.ollama.desc') }
    @{ Id = 'android'; Rec = $true; Name = (Get-TwText 'move.android.name'); Src = "$env:LOCALAPPDATA\Android"; Procs = @('studio64', 'adb', 'emulator', 'qemu-system-x86_64')
       Desc = (Get-TwText 'move.android.desc') }
    @{ Id = 'nabyscape'; Rec = $true; Name = (Get-TwText 'move.nabyscape.name'); Src = "$env:LOCALAPPDATA\Programs\NabyScape"; Procs = @('NabyScape')
       Desc = (Get-TwText 'move.nabyscape.desc') }
    @{ Id = 'jetbrains'; Rec = $true; Name = (Get-TwText 'move.jetbrains.name'); Src = "$env:LOCALAPPDATA\JetBrains"; Procs = @('idea64', 'pycharm64', 'jetbrains-toolbox')
       Desc = (Get-TwText 'move.jetbrains.desc') }
    @{ Id = 'unigine'; Rec = $true; Name = (Get-TwText 'move.unigine.name'); Src = "$env:ProgramFiles\Unigine"; Procs = @('superposition')
       Desc = (Get-TwText 'move.unigine.desc') }
    @{ Id = 'npmglobal'; Rec = $true; Name = (Get-TwText 'move.npmglobal.name'); Src = "$env:APPDATA\npm"; Procs = @('node')
       Desc = (Get-TwText 'move.npmglobal.desc') }
    @{ Id = 'cdpr'; Rec = $true; Name = (Get-TwText 'move.cdpr.name'); Src = "$env:LOCALAPPDATA\Programs\CD Projekt Red"; Procs = @('REDlauncher')
       Desc = (Get-TwText 'move.cdpr.desc') }
    @{ Id = 'storevol'; Rec = $false; Kind = 'Setting'; Name = (Get-TwText 'move.storevol.name')
       Desc = (Get-TwText 'move.storevol.desc')
       Available = { [bool](Get-Command Get-AppxDefaultVolume -ErrorAction SilentlyContinue) } }
    @{ Id = 'npmcache'; Rec = $false; Kind = 'Setting'; Name = (Get-TwText 'move.npmcache.name')
       Desc = (Get-TwText 'move.npmcache.desc')
       Available = { [bool](Get-Command npm.cmd -CommandType Application -ErrorAction SilentlyContinue) } }
)

function Get-TwMoveDest([string]$Src, [string]$Drive = $script:TwSettings.targetDrive) {
    if (-not $Drive) { return $null }
    if ($Drive -notmatch '^[a-z]:$' -or $Drive -eq $env:SystemDrive -or
        $Src -notmatch '^[a-z]:\\.' -or $Src.Substring(0, 2) -ne $env:SystemDrive -or
        [IO.Path]::GetFullPath($Src) -ne $Src) { throw (Get-TwText 'move.invalid') }
    return "$Drive\Relocated\$($Src.Substring(3))"
}

function Get-TwMoveRecords {
    if (Test-Path -LiteralPath $script:TwMoveManifest) {
        $json = Get-Content -LiteralPath $script:TwMoveManifest -Raw -Encoding UTF8 -ErrorAction Stop
        if ($json -notmatch '^\s*\[') { throw (Get-TwText 'move.manifest') }
        $json | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ }
    }
}

function Save-TwMoveManifest([string]$Id, [string]$Src, [string]$Dst, [bool]$Add) {
    $list = @(Get-TwMoveRecords | Where-Object { $_.Id -ne $Id })
    if ($Add) { $list += [pscustomobject]@{ Id = $Id; Src = $Src; Dst = $Dst; Date = (Get-Date -Format 's') } }
    Write-TwJson $script:TwMoveManifest $list
}

function Get-TwMovedPath($m) {
    $row = @(Get-TwMoveRecords | Where-Object { $_.Id -eq $m.Id })
    if ($row.Count -ne 1 -or $row[0].Src -ne $m.Src -or $row[0].Dst -notmatch '^[a-z]:\\') { return }
    $dst = $row[0].Dst
    if ($dst -ne (Get-TwMoveDest $m.Src $dst.Substring(0, 2))) { return }
    $item = Get-Item -LiteralPath $m.Src -Force -ErrorAction Stop
    if ($item.LinkType -eq 'Junction' -and @($item.Target)[0] -eq $dst -and (Test-TwPlainFolder $dst)) { return $dst }
}

function Get-TwMoveState($m) {
    try {
        if ($m.Kind -eq 'Setting') {
            if (-not (Test-TwAvailable $m)) { return 'Absent' }
            $record = Get-TwMoveRecords | Where-Object { $_.Id -eq $m.Id }
            if ($record) { return 'Moved' }
            if (-not $script:TwSettings.targetDrive) { return 'Absent' }
            return 'OnSource'
        }
        if (-not (Test-Path -LiteralPath $m.Src -PathType Container)) { return 'Absent' }
        $item = Get-Item -LiteralPath $m.Src -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if (Get-TwMovedPath $m) { return 'Moved' }
            return 'Absent'
        }
        if ($script:TwSettings.targetDrive -and (Get-TwMoveDest $m.Src) -and (Test-TwPlainFolder $m.Src)) { return 'OnSource' }
    } catch { return 'Absent' }
    return 'Absent'
}

function Set-TwMoveSetting($m, [bool]$Restore) {
    $record = Get-TwMoveRecords | Where-Object { $_.Id -eq $m.Id }
    $drive = $script:TwSettings.targetDrive
    if ($m.Id -eq 'storevol') {
        $current = [string](Get-AppxDefaultVolume -ErrorAction Stop).PackageStorePath
        $destination = "$drive\WindowsApps"
    } else {
        $current = [string](& npm.cmd config get cache --location=user --offline --no-update-notifier 2>$null)
        if ($LASTEXITCODE -ne 0) { throw (Get-TwText 'move.config') }
        $destination = "$drive\DevCache\npm-cache"
    }
    if ($Restore) {
        if (-not $record -or $record.Dst -ne $current) { throw (Get-TwText 'move.manifest') }
        $destination = [string]$record.Src
    }
    if ($current -eq $destination) { return }
    if ($current -notmatch '^[a-z]:\\' -or $destination -notmatch '^[a-z]:\\' -or
        $destination -match '[%&|<>^"]') { throw (Get-TwText 'move.invalid') }
    if (-not $Restore) { Save-TwMoveManifest $m.Id $current $destination $true }
    try {
        if ($m.Id -eq 'storevol') {
            $v = Get-AppxVolume -ErrorAction Stop | Where-Object { $_.PackageStorePath -eq $destination } | Select-Object -First 1
            if (-not $v -and -not $Restore) { $v = Add-AppxVolume -Path $destination -ErrorAction Stop }
            if (-not $v) { throw (Get-TwText 'move.config') }
            if ($v.IsOffline) { Mount-AppxVolume -Volume $v -ErrorAction Stop | Out-Null }
            Set-AppxDefaultVolume -Volume $v -ErrorAction Stop
        } else {
            & npm.cmd config set cache $destination --location=user --offline --no-update-notifier | Out-Null
            if ($LASTEXITCODE -ne 0) { throw (Get-TwText 'move.config') }
        }
    } catch {
        if (-not $Restore) { Save-TwMoveManifest $m.Id '' '' $false }
        throw
    }
    if ($Restore) { Save-TwMoveManifest $m.Id '' '' $false }
}

function Get-TwTreeStats([string]$Path) {
    if (-not (Test-TwPlainFolder $Path)) { throw (Get-TwText 'move.invalid') }
    $dirs = New-Object 'System.Collections.Generic.Stack[string]'
    $dirs.Push($Path)
    $count = 0; $bytes = [int64]0
    while ($dirs.Count) {
        foreach ($entry in ([IO.DirectoryInfo]$dirs.Pop()).GetFileSystemInfos()) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw (Get-TwText 'move.invalid') }
            if ($entry -is [IO.DirectoryInfo]) { $dirs.Push($entry.FullName); continue }
            $handle = $entry.Open('Open', 'Read', 'None')
            try { $bytes += $handle.Length; $count++ } finally { $handle.Dispose() }
        }
    }
    return [pscustomobject]@{ Files = $count; Bytes = $bytes }
}

function Get-TwRequiredBytes([int64]$Bytes) {
    return [int64][math]::Ceiling([decimal]$Bytes * 11 / 10)
}

function Copy-TwVerifiedFolder([string]$From, [string]$To) {
    if (Test-Path -LiteralPath $To) { throw ((Get-TwText 'move.conflict') -f $To) }
    $parent = Split-Path -Parent $To
    while (-not (Test-Path -LiteralPath $parent)) {
        if ($parent.Length -le 3) { throw (Get-TwText 'move.invalid') }
        $parent = Split-Path -Parent $parent
    }
    if ($parent.Length -gt 3 -and -not (Test-TwPlainFolder $parent)) { throw (Get-TwText 'move.invalid') }
    $before = Get-TwTreeStats $From
    $need = Get-TwRequiredBytes $before.Bytes
    $drive = $To.Substring(0, 2)
    if ((Get-TwFreeSpace $drive) -le $need) { throw ((Get-TwText 'move.space') -f $drive, (Format-TwSize $need)) }
    Write-TwLog ((Get-TwText 'move.copy') -f $From, $To)
    [void][IO.Directory]::CreateDirectory($To)
    if (-not (Test-TwPlainFolder $To)) { throw (Get-TwText 'move.invalid') }
    $null = & robocopy.exe $From $To /E /COPY:DAT /DCOPY:DAT /XJ /R:1 /W:1 /MT:16 /NFL /NDL /NP /NJH /NJS
    if ($LASTEXITCODE -ge 8) { throw "robocopy $LASTEXITCODE" }
    $original = Get-TwTreeStats $From
    $copy = Get-TwTreeStats $To
    if ($copy.Files -ne $original.Files -or $copy.Bytes -ne $original.Bytes -or
        $original.Files -ne $before.Files -or $original.Bytes -ne $before.Bytes) { throw (Get-TwText 'move.verify') }
}

function Remove-TwVerifiedCopy([string]$Path, [string]$Other) {
    # Recheck both complete trees before releasing either copy.
    try {
        $a = Get-TwTreeStats $Path
        $b = Get-TwTreeStats $Other
        if ($a.Files -ne $b.Files -or $a.Bytes -ne $b.Bytes) { throw (Get-TwText 'move.verify') }
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
    } catch { Write-TwLog ((Get-TwText 'move.held') -f $Path) 'WARN' }
}

function Move-TwItem($m) {
    $src = $m.Src
    $dst = Get-TwMoveDest $src
    $bak = "$src.tw-bak"
    if (Test-Path -LiteralPath $bak) { throw ((Get-TwText 'move.conflict') -f $bak) }
    if (Get-TwMoveRecords | Where-Object { $_.Id -eq $m.Id }) { throw (Get-TwText 'move.manifest') }
    Copy-TwVerifiedFolder $src $dst
    Save-TwMoveManifest $m.Id $src $dst $true
    try {
        Rename-Item -LiteralPath $src -NewName (Split-Path -Leaf $bak) -ErrorAction Stop
        $null = New-Item -ItemType Junction -Path $src -Target $dst -ErrorAction Stop
        if ((Get-TwMovedPath $m) -ne $dst) { throw (Get-TwText 'move.invalid') }
    } catch {
        if (-not (Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath $bak)) {
            Rename-Item -LiteralPath $bak -NewName (Split-Path -Leaf $src) -ErrorAction Stop
        }
        if (Test-TwPlainFolder $src) { Save-TwMoveManifest $m.Id '' '' $false }
        throw
    }
    Remove-TwVerifiedCopy $bak $dst
}

function Restore-TwItem($m) {
    $src = $m.Src
    $dst = Get-TwMovedPath $m
    if (-not $dst -or $dst.Substring(0, 2) -notin @(Get-TwTargetVolumes | ForEach-Object { $_.DeviceID })) {
        throw (Get-TwText 'move.invalid')
    }
    $staging = "$src.tw-bak"
    Copy-TwVerifiedFolder $dst $staging
    if ((Get-TwMovedPath $m) -ne $dst) { throw (Get-TwText 'move.invalid') }
    # Delete only the verified junction, never recurse through its target.
    [IO.Directory]::Delete($src, $false)
    try { Rename-Item -LiteralPath $staging -NewName (Split-Path -Leaf $src) -ErrorAction Stop }
    catch {
        if (-not (Test-Path -LiteralPath $src)) { $null = New-Item -ItemType Junction -Path $src -Target $dst -ErrorAction Stop }
        throw
    }
    Save-TwMoveManifest $m.Id '' '' $false
    Remove-TwVerifiedCopy $dst $src
}

function Invoke-TwMoves([string[]]$Ids, [bool]$Restore = $false) {
    $items = @($script:TwMoves | Where-Object { $Ids -contains $_.Id })
    $i = 0; $fail = 0
    foreach ($m in $items) {
        $i++; Send-TwProgress ([int](100 * $i / $items.Count)) $m.Name
        try {
            $state = Get-TwMoveState $m
            if ($Restore -and $state -ne 'Moved') { continue }
            if (-not $Restore) {
                if ($script:TwSettings.targetDrive -notin @(Get-TwTargetVolumes | ForEach-Object { $_.DeviceID })) {
                    throw (Get-TwText 'move.none')
                }
                if ($state -ne 'OnSource') { continue }
            }
            if ($m.Procs -and (Get-Process -Name $m.Procs -ErrorAction SilentlyContinue)) { throw (Get-TwText 'move.busy') }
            if ($Restore) { Write-TwLog ((Get-TwText 'move.back') -f $m.Name) 'STEP' }
            else { Write-TwLog ((Get-TwText 'move.run') -f $m.Name) 'STEP' }
            if ($m.Kind -eq 'Setting') { Set-TwMoveSetting $m $Restore }
            elseif ($Restore) { Restore-TwItem $m }
            else { Move-TwItem $m }
        } catch {
            $fail++
            Write-TwLog ((Get-TwText 'move.failed') -f $_.Exception.Message) 'ERR'
        }
    }
    Write-TwLog ((Get-TwText 'action.result') -f $items.Count, $fail) $(if ($fail) { 'WARN' } else { 'OK' })
    return ($fail -eq 0)
}
