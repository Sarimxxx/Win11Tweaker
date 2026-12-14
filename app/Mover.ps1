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
       Available = { if ($script:TwCache.ContainsKey('AppxVolume')) { return $script:TwCache.AppxVolume }
                     [bool](Get-Command Get-AppxDefaultVolume -ErrorAction SilentlyContinue) } }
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

# Stable SIDs work on every locale. Never adopt a pre-existing writable relocation tree.
function New-TwRelocationAcl([switch]$ProgramFiles) {
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $grants = [ordered]@{ 'S-1-5-18' = 'FullControl'; 'S-1-5-32-544' = 'FullControl' }
    if ($ProgramFiles) { $grants['S-1-5-32-545'] = 'ReadAndExecute' }
    else {
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        if (-not $grants.Contains($user)) { $grants[$user] = 'Modify' }
    }
    foreach ($sid in $grants.Keys) {
        $rule = [Security.AccessControl.FileSystemAccessRule]::new(
            [Security.Principal.SecurityIdentifier]::new($sid), $grants[$sid],
            'ContainerInherit, ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    return $acl
}

function Initialize-TwMoveParent([string]$Root, [string]$Destination, [switch]$VerifyOnly) {
    $prefix = $Root + '\'
    if (-not $Destination.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetFullPath($Destination) -ne $Destination -or
        [IO.Path]::GetFileName($Root) -ne 'Relocated') { throw (Get-TwText 'move.invalid') }
    $parts = $Destination.Substring($prefix.Length).Split('\')
    $programFolders = @('Program Files', 'Program Files (x86)')
    foreach ($base in $env:ProgramFiles, [Environment]::GetFolderPath('ProgramFilesX86'), $env:ProgramW6432) {
        if ($base) { $programFolders += [IO.Path]::GetFileName($base) }
    }
    $trusted = 'S-1-5-18', 'S-1-5-32-544', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $path = $Root
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($i) { $path = Join-Path $path $parts[$i - 1] }
        $expected = New-TwRelocationAcl -ProgramFiles:($i -gt 0 -and $parts[0] -in $programFolders)
        if (-not $VerifyOnly -and -not (Test-Path -LiteralPath $path)) {
            # Supply the protected DACL at creation, before writing any data.
            [void][IO.Directory]::CreateDirectory($path, $expected)
        }
        if (-not (Test-TwPlainFolder $path)) { throw (Get-TwText 'move.invalid') }
        $actual = [IO.Directory]::GetAccessControl($path, 'Access, Owner')
        if ($actual.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted -or
            -not $actual.AreAccessRulesProtected -or
            $actual.GetSecurityDescriptorSddlForm('Access') -cne $expected.GetSecurityDescriptorSddlForm('Access')) {
            throw ((Get-TwText 'move.acl') -f $path)
        }
    }
}

function Get-TwMoveAcl([IO.FileSystemInfo]$Entry) {
    $Entry.Refresh()
    if (-not $Entry.Exists -or ($Entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw (Get-TwText 'move.invalid')
    }
    $acl = $Entry.GetAccessControl('Access')
    $protected = $acl.AreAccessRulesProtected
    $sd = [Security.AccessControl.RawSecurityDescriptor]::new($acl.GetSecurityDescriptorBinaryForm(), 0)
    if (-not $sd.DiscretionaryAcl.Count) { throw ((Get-TwText 'move.acl') -f $Entry.FullName) }
    # Modify includes read bits. Test only write/delete/ownership/DACL and generic write/all.
    $unsafe = [int][Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership' -bor 0x50000000
    $rules = [string[]]::new($sd.DiscretionaryAcl.Count)
    $index = 0; $block = 0; $last = $null
    foreach ($ace in $sd.DiscretionaryAcl) {
        if ($ace.AceType -notin 'AccessAllowed', 'AccessDenied' -or
            ($ace.AceType -eq 'AccessAllowed' -and ($ace.AccessMask -band $unsafe) -and
             $ace.SecurityIdentifier.Value -in 'S-1-5-32-545', 'S-1-5-11', 'S-1-1-0', 'S-1-5-32-546', 'S-1-5-7')) {
            throw ((Get-TwText 'move.acl') -f $Entry.FullName)
        }
        # Windows may reorder adjacent allows. Never sort an allow across a deny.
        if ($ace.AceType -ne $last) { $block++; $last = $ace.AceType }
        $ace.AceFlags = [int]$ace.AceFlags -band (-bnot [int][Security.AccessControl.AceFlags]::Inherited)
        $rules[$index++] = "$block/$last/$($ace.SecurityIdentifier.Value)/$($ace.AccessMask)/$([int]$ace.AceFlags)"
    }
    [array]::Sort($rules, [StringComparer]::Ordinal)
    $sd.SetFlags('DiscretionaryAclPresent, DiscretionaryAclProtected, SelfRelative')
    $bytes = [byte[]]::new($sd.BinaryLength)
    $sd.GetBinaryForm($bytes, 0)
    $acl.SetSecurityDescriptorBinaryForm($bytes, 'Access')
    return @{ Acl = $acl; Protected = $protected; Rules = $rules -join '|' }
}

function Assert-TwCopyAcl([string]$From, [string]$To, [switch]$Sync) {
    if (-not (Test-TwPlainFolder $From) -or -not (Test-TwPlainFolder $To)) { throw (Get-TwText 'move.invalid') }
    $pending = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
    $pending.Push([IO.DirectoryInfo]::new($To))
    while ($pending.Count) {
        $item = $pending.Pop()
        $original = $From + $item.FullName.Substring($To.Length)
        $folder = $item -is [IO.DirectoryInfo]
        $source = if ($folder) { [IO.DirectoryInfo]::new($original) } else { [IO.FileInfo]::new($original) }
        $expected = Get-TwMoveAcl $source
        $actual = Get-TwMoveAcl $item
        $protect = $item.FullName -eq $To -or $expected.Protected
        if ($actual.Rules -cne $expected.Rules -or ($protect -and -not $actual.Protected)) {
            if (-not $Sync) { throw ((Get-TwText 'move.acl') -f $item.FullName) }
            $item.SetAccessControl($expected.Acl)
            $actual = Get-TwMoveAcl $item
            if (-not $actual.Protected -or $actual.Rules -cne $expected.Rules) {
                throw ((Get-TwText 'move.acl') -f $item.FullName)
            }
        }
        if ($folder) { foreach ($child in $item.GetFileSystemInfos()) { $pending.Push($child) } }
    }
}

function Get-TwTreeStats([string]$Path, [switch]$CheckAccess) {
    if (-not (Test-TwPlainFolder $Path)) { throw (Get-TwText 'move.invalid') }
    $dirs = New-Object 'System.Collections.Generic.Stack[string]'
    $dirs.Push($Path)
    $count = 0; $bytes = [int64]0
    while ($dirs.Count) {
        foreach ($entry in ([IO.DirectoryInfo]$dirs.Pop()).GetFileSystemInfos()) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw (Get-TwText 'move.invalid') }
            if ($CheckAccess) { $null = Get-TwMoveAcl $entry }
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
    $before = Get-TwTreeStats $From -CheckAccess
    $rootAcl = Get-TwMoveAcl ([IO.DirectoryInfo]::new($From))
    $need = Get-TwRequiredBytes $before.Bytes
    $drive = $To.Substring(0, 2)
    if ((Get-TwFreeSpace $drive) -le $need) { throw ((Get-TwText 'move.space') -f $drive, (Format-TwSize $need)) }
    Write-TwLog ((Get-TwText 'move.copy') -f $From, $To)
    if ($To -match '^([A-Z]:\\Relocated)\\') {
        Initialize-TwMoveParent $Matches[1] $To
    } elseif (-not (Test-TwPlainFolder (Split-Path -Parent $To))) {
        throw (Get-TwText 'move.invalid')
    }
    if (Test-Path -LiteralPath $To) { throw ((Get-TwText 'move.conflict') -f $To) }
    [void][IO.Directory]::CreateDirectory($To, $rootAcl.Acl)
    if (-not (Test-TwPlainFolder $To)) { throw (Get-TwText 'move.invalid') }
    # /DCOPY accepts no S flag. Verify the root, subdirectories and files independently.
    $null = & "$env:SystemRoot\System32\robocopy.exe" $From $To /E /COPY:DATS /DCOPY:DAT /XJ /R:1 /W:1 /MT:16 /NFL /NDL /NP /NJH /NJS
    if ($LASTEXITCODE -ge 8) { throw "robocopy $LASTEXITCODE" }
    Assert-TwCopyAcl $From $To -Sync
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
    $root = Join-Path ([IO.Path]::GetPathRoot($dst)) 'Relocated'
    Copy-TwVerifiedFolder $src $dst
    Save-TwMoveManifest $m.Id $src $dst $true
    try {
        Rename-Item -LiteralPath $src -NewName (Split-Path -Leaf $bak) -ErrorAction Stop
        Initialize-TwMoveParent $root $dst -VerifyOnly
        Assert-TwCopyAcl $bak $dst
        $null = New-Item -ItemType Junction -Path $src -Target $dst -ErrorAction Stop
        if ((Get-TwMovedPath $m) -ne $dst) { throw (Get-TwText 'move.invalid') }
    } catch {
        if (-not (Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath $bak)) {
            Rename-Item -LiteralPath $bak -NewName (Split-Path -Leaf $src) -ErrorAction Stop
        }
        if (Test-TwPlainFolder $src) { Save-TwMoveManifest $m.Id '' '' $false }
        Write-TwLog ((Get-TwText 'move.held') -f $dst) 'WARN'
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
    $root = Join-Path ([IO.Path]::GetPathRoot($dst)) 'Relocated'
    Initialize-TwMoveParent $root $dst -VerifyOnly
    $staging = "$src.tw-bak"
    Copy-TwVerifiedFolder $dst $staging
    if ((Get-TwMovedPath $m) -ne $dst) { throw (Get-TwText 'move.invalid') }
    # Delete only the verified junction, never recurse through its target.
    [IO.Directory]::Delete($src, $false)
    try { Rename-Item -LiteralPath $staging -NewName (Split-Path -Leaf $src) -ErrorAction Stop }
    catch {
        if (-not (Test-Path -LiteralPath $src)) {
            Initialize-TwMoveParent $root $dst -VerifyOnly
            Assert-TwCopyAcl $staging $dst
            $null = New-Item -ItemType Junction -Path $src -Target $dst -ErrorAction Stop
        }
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
