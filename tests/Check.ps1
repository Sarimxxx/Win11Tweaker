#requires -Version 5.1
# No system changes. File operations use disposable fixtures under tests only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'
$files = @(Get-ChildItem -LiteralPath $app, $PSScriptRoot -Filter '*.ps1' -File -Recurse)
foreach ($file in $files) {
    $tokens = $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count) {
        foreach ($e in $errors) { Write-Host "$($file.Name):$($e.Extent.StartLineNumber) $($e.ErrorId) $($e.Extent.Text.Substring(0, [math]::Min(60, $e.Extent.Text.Length)))" }
        throw $file.Name
    }
    $functions = $ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($func in $functions) {
        if ($func.Name -notmatch '^[a-z]+-Tw\w+$' -or (Get-Alias -Name $func.Name -ErrorAction SilentlyContinue)) {
            throw "Unexpected function name $($func.Name)"
        }
    }
    # Parse the embedded worker scripts separately from the surrounding string literals.
    foreach ($token in $tokens) {
        if ($token.Kind -notin 'StringLiteral', 'HereStringLiteral') { continue }
        if ($token.Value -notmatch '^(?:Initialize-TwStateCache|\$[a-z]+ = |if \(\$Tw|\.(?: )?\(Join-Path \$TwAppDir|Protect-TwBatch |Set-TwStartupItem )') { continue }
        $embedded = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($token.Value, [ref]$null, [ref]$embedded)
        if ($embedded.Count) { throw "$($file.Name) $($embedded | Out-String)" }
    }
}
"PASS PowerShell $($PSVersionTable.PSVersion) parser, names and workers ($($files.Count) files)"

. (Join-Path $app 'Core.ps1')
$script:TwSettings = [ordered]@{ language = 'en'; targetDrive = ''; logDir = 'logs' }
Set-TwDataPaths $root
Test-TwLanguage
foreach ($language in 'en', 'ru') {
    $script:TwSettings.language = $language
    . (Join-Path $app 'Catalog.ps1')
    . (Join-Path $app 'Presets.ps1')
    . (Join-Path $app 'Cleanup.ps1')
    . (Join-Path $app 'Mover.ps1')
    . (Join-Path $app 'Repair.ps1')
    $errors = @(Test-TwCatalog $script:TwCatalog)
    if ($errors.Count) { throw ($errors -join ', ') }
    $presetErrors = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
    if ($presetErrors.Count) { throw ($presetErrors -join ', ') }
    if ($script:TwCleanup.Count -ne 12 -or 'wintemp' -in $script:TwCleanup.Id) { throw 'Cleanup catalog' }
    if ($script:TwRepairs.Count -ne 12) { throw 'Repair catalog count' }
    foreach ($r in $script:TwRepairs) {
        if (-not $r.Why -or $r.Why -match '[\r\n]') { throw "Invalid repair Why $($r.Id)" }
    }
    foreach ($t in $script:TwCatalog) {
        if ($t.EnableOnly) { continue }
        $hasRevert = [bool]$t.Revert -or [bool]$t.Appx -or [bool]$t.Task -or
            (@($t.Reg | Where-Object { $null -ne $_.Off }).Count -gt 0 -and @($t.Reg | Where-Object { $null -eq $_.Off }).Count -eq 0) -or
            (@($t.Svc | Where-Object { $_.Off }).Count -gt 0)
        if (-not $hasRevert) { throw "Missing revert mechanism on $($t.Id)" }
    }
    foreach ($group in @($script:TwCatalog, $script:TwMoves, $script:TwCleanup, $script:TwRepairs)) {
        if (@($group | Group-Object { $_.Id } | Where-Object Count -gt 1).Count) { throw "Duplicate IDs $($group.Id -join ',')" }
        if (@($group | Where-Object { -not $_.Name -or -not $_.Desc -or ($_.Danger -and $_.Rec) }).Count) { throw 'Invalid entry' }
    }
    "PASS $language ($($script:TwCatalog.Count) tweaks, $($script:TwPresets.Count) presets, $($script:TwCleanup.Count) cleanup, $($script:TwMoves.Count) moves, $($script:TwRepairs.Count) repairs)"
}

# Validate the schema independently so malformed fixtures cannot hide a Guard regression.
$valid = $script:TwCatalog | Where-Object { $_.Id -eq 'sec.fileext' }
foreach ($field in 'MinBuild', 'MaxBuild', 'Os', 'Impact', 'Reboot', 'Tags', 'Why') {
    $copy = $valid.Clone()
    $copy.Remove($field)
    if (-not @(Test-TwCatalog @($copy)).Count) { throw "Missing $field" }
}
$invalidFields = @{ MinBuild = 0; MaxBuild = 1; Os = 'Win12'; Impact = 'Unknown'; Reboot = 'Yes'; Tags = @('a', ' '); Why = "a`nb" }
foreach ($field in $invalidFields.Keys) {
    $copy = $valid.Clone()
    $copy[$field] = $invalidFields[$field]
    if (-not @(Test-TwCatalog @($copy)).Count) { throw "Invalid $field" }
}
'PASS required metadata, ranges, enums, tags and single-line Why'

& {
    function Get-TwSystemInfo([switch]$PlatformOnly) { $fixture }
    $only11 = 'ui.classicmenu', 'ui.widgets', 'ui.left', 'ui.snapflyout', 'exp.compact', 'app.gameassist',
              'game.windowed', 'ui.recommended', 'ui.endtask', 'exp.home', 'exp.gallery', 'priv.copilot', 'priv.recall', 'ui.chat'
    $only10 = 'ui.meetnow', 'ui.news10'
    foreach ($build in 19045, 22631, 26100) {
        $win10 = $build -eq 19045
        $fixture = @{ Os = if ($win10) { 'Win10' } else { 'Win11' }; Build = $build }
        . (Join-Path $app 'Catalog.ps1')
        $issues = @(Test-TwCatalog $script:TwCatalog)
        if ($issues.Count -or $script:TwCatalog.Count -ne 126) { throw "Catalog $build $issues ($($script:TwCatalog.Count))" }
        $byId = @{}
        $na = 0
        foreach ($t in $script:TwCatalog) {
            $byId[$t.Id] = $t
            $expectedNA = ($win10 -and $t.Id -in $only11) -or ((-not $win10) -and $t.Id -in $only10) -or ($build -lt 26100 -and $t.Id -eq 'priv.recall')
            # Isolate the platform decision from the host's installed apps, services and drivers.
            $probe = $t.Clone()
            foreach ($field in 'Svc', 'Reg', 'Task', 'Appx', 'Available') { $probe.Remove($field) }
            $probe.Test = { $true }
            if ($expectedNA) { $na++; $probe.Available = { $calls.Probes++; $true } }
            $calls = @{ Probes = 0 }
            $expected = if ($expectedNA) { 'NA' } else { 'On' }
            if ((Get-TwTweakState $probe) -ne $expected -or $calls.Probes) { throw "$build $($t.Id) platform gate" }
        }
        foreach ($id in 'ui.classicmenu', 'ui.widgets', 'priv.copilot', 'priv.recall', 'exp.home', 'exp.gallery', 'ui.left', 'ui.chat') {
            $state = Get-TwTweakState $byId[$id]
            if (($state -eq 'NA') -ne ($win10 -or ($id -eq 'priv.recall' -and $build -lt 26100))) { throw "$build $id state" }
        }
        foreach ($id in 'ui.meetnow', 'ui.news10') {
            $state = Get-TwTweakState $byId[$id]
            if (($state -eq 'NA') -ne (-not $win10)) { throw "$build $id win10 state" }
        }
        if (($byId['app.junk'].Appx -contains 'Microsoft.Microsoft3DViewer') -ne $win10 -or
            ($byId['app.junk'].Appx -contains 'Microsoft.Copilot') -eq $win10 -or
            ($byId['app.phonelink'].Appx -contains 'MicrosoftWindows.CrossDevice') -eq $win10 -or
            ($byId['ui.startrecs'].Reg.N -contains 'Start_IrisRecommendations') -eq $win10 -or
            ($byId['exp.recent'].Reg.N -contains 'ShowCloudFilesInQuickAccess') -eq $win10 -or
            ($byId['ui.shake'].Reg.N -contains 'NoWindowMinimizingShortcuts') -ne $win10) { throw "Variants $build" }
        & {
            # Inspect the selection only. No Apply/Revert script block or system command can run.
            function Get-TwTweakState($t) { return 'On' }
            function Write-TwLog {}
            function Invoke-TwTweakList($Tweaks, $Enable) {
                if ($Enable) { throw 'Unexpected apply' }
                foreach ($item in $Tweaks) { $item.Id }
            }
            $undo = @(Invoke-TwRevertAll $script:TwCatalog)
            foreach ($id in 'app.junk', 'app.phonelink') {
                if (($id -in $undo) -ne $win10 -or -not $byId[$id].ConfirmOnly) { throw "App rollback $build $id" }
            }
            foreach ($id in 'ui.startrecs', 'ui.shake', 'exp.recent') {
                if ($id -notin $undo) { throw "Registry rollback $build $id" }
                foreach ($spec in $byId[$id].Reg) {
                    if ($null -eq $spec.On -or $null -eq $spec.Off) { throw "Incomplete variant $id" }
                }
            }
            if ('sec.defender' -in $undo -or 'sec.cloud' -in $undo) { throw 'Enable-only rollback' }
        }
        $probe = @{ Os = 'Any'; MinBuild = $build; MaxBuild = $build; Test = { $true } }
        if ((Get-TwTweakState $probe) -ne 'On') { throw 'Inclusive limits' }
        $probe.MaxBuild--
        if ((Get-TwTweakState $probe) -ne 'NA') { throw 'MaxBuild' }
        $probe.MaxBuild = $build + 1
        $probe.MinBuild++
        if ((Get-TwTweakState $probe) -ne 'NA') { throw 'MinBuild' }
        $probe.MinBuild = 1
        $probe.Os = if ($win10) { 'Win11' } else { 'Win10' }
        if ((Get-TwTweakState $probe) -ne 'NA') { throw 'OS mismatch' }
        "PASS $($fixture.Os) $build ($na platform NA, $(126 - $na) eligible, variants and boundaries)"
    }
}
. (Join-Path $app 'Catalog.ps1')

& {
    $calls = @{ Packages = 0; Tasks = 0; Services = 0 }
    function Get-TwFixturePackages { $calls.Packages++ }
    function Get-TwFixtureTasks {
        $calls.Tasks++
        [pscustomobject]@{ TaskPath = '\'; TaskName = 'Fixture'; State = 'Disabled'
            Triggers = @(@{ CimClass = @{ CimClassName = 'MSFT_TaskLogonTrigger' } }); Actions = @(@{ Execute = 'fixture' }) }
    }
    function Get-TwFixtureServices { $calls.Services++; [pscustomobject]@{ Name = 'DiagTrack'; StartType = 'Disabled' } }
    Set-Alias -Name Get-AppxPackage -Value Get-TwFixturePackages -Scope Local
    Set-Alias -Name Get-ScheduledTask -Value Get-TwFixtureTasks -Scope Local
    Set-Alias -Name Get-Service -Value Get-TwFixtureServices -Scope Local
    foreach ($round in 1, 2) {
        Initialize-TwStateCache
        $null = Get-TwBgPackages
        if ((Test-TwAppxPresent 'missing') -or (Test-TwAppxPresent 'missing')) { throw 'Empty Appx cache' }
        if ((Get-TwTaskState '\Fixture') -ne 'Disabled' -or (Get-TwSvcStart 'DiagTrack') -ne 'Disabled') { throw 'Snapshot' }
        $startup = @(Get-TwStartupItems | Where-Object { $_.Kind -eq 'Task' -and $_.Name -eq 'Fixture' })
        if ($startup.Count -ne 1 -or $startup[0].Enabled) { throw 'Startup task snapshot' }
        foreach ($count in $calls.Values) { if ($count -ne $round) { throw 'Duplicate or stale query' } }
    }
}
$script:TwCache = @{}
'PASS one Appx, task and service query per refresh, including empty results'

$sys = Get-TwSystemInfo
if (-not [object]::ReferenceEquals($sys, (Get-TwSystemInfo))) { throw 'Session cache' }
foreach ($field in 'Os','Build','UBR','Edition','Language','Architecture','DeviceType','CpuVendor','GpuVendors','HybridGpu','RamGB','SystemDisk','Admin','Sandbox','VM') {
    if ($field -notin $sys.PSObject.Properties.Name) { throw "System field $field" }
}
if ((Get-TwEdition 'CoreSingleLanguage') -ne 'Home' -or (Get-TwEdition 'Professional') -ne 'Pro' -or
    (Get-TwEdition 'Enterprise') -ne 'Enterprise' -or (Get-TwEdition 'EnterpriseS') -ne 'LTSC') { throw 'Edition' }
$igpu = @{ PNPDeviceID = 'PCI\VEN_8086'; Name = 'Intel UHD Graphics' }
$dgpu = @{ PNPDeviceID = 'PCI\VEN_10DE'; Name = 'NVIDIA GeForce' }
$pair = Get-TwGpuInfo @($igpu, $dgpu)
if (-not $pair.Hybrid -or $pair.Vendors.Count -ne 2 -or (Get-TwGpuInfo @($dgpu, $dgpu)).Hybrid) { throw 'Hybrid GPU' }
'PASS system fields, session cache, editions and GPU classification'

if ((Get-TwDefaultLanguage 'kk-KZ') -ne 'ru' -or (Get-TwDefaultLanguage 'ru-RU') -ne 'ru' -or
    (Get-TwDefaultLanguage 'fr-FR') -ne 'en') { throw 'Language detection' }
$volumes = @(@{ DeviceID = 'X:' }, @{ DeviceID = 'Y:' })
if ((Get-TwTargetDrive $volumes '') -ne 'X:' -or (Get-TwTargetDrive $volumes 'y') -ne 'Y:' -or
    (Get-TwTargetDrive @() 'Y:') -ne '' -or (Get-TwTargetDrive $volumes '..') -ne 'X:') { throw 'Drive selection' }
if (-not (Test-TwOosuProfile)) { throw 'Invalid profile' }
if ((Get-TwTweakState @{ Available = { $false }; Test = { throw 'Unexpected' } }) -ne 'NA') { throw 'Availability' }
if ((Get-TwMoveDest "$env:SystemDrive\Example") -or (Get-TwMoveState @{ Src = '' }) -ne 'Absent') { throw 'No drive' }
'PASS cultures, volumes, offline profile and unavailable items'
$target = if ($env:SystemDrive -eq 'X:') { 'Y:' } else { 'X:' }
if ((Get-TwMoveDest "$env:SystemDrive\Example" $target) -ne "$target\Relocated\Example") { throw 'Move destination' }
foreach ($invalid in $env:SystemDrive, '..', '\\server\share') {
    $blocked = $false
    try { $null = Get-TwMoveDest "$env:SystemDrive\Example" $invalid } catch { $blocked = $true }
    if (-not $blocked) { throw 'Invalid target accepted' }
}
if ((Get-TwRequiredBytes 100) -ne 110 -or (Get-TwRequiredBytes 101) -ne 112) { throw 'Free space margin' }
$null = [System.Management.Automation.Language.NullString]::Value
'PASS destination validation and 10% free space margin'

# Confine real NTFS operations to a unique folder beside this test, including the outside sentinel.
& {
    $base = Join-Path $PSScriptRoot ('tw-test-' + [guid]::NewGuid().ToString('N'))
    if ((Test-Path -LiteralPath $base) -or -not (Test-TwPlainFolder $PSScriptRoot)) { throw 'Unsafe fixture root' }
    # CodeDom must keep its temporary files in the disposable test tree as well.
    $savedLanguage = $script:TwSettings.language
    $savedTmp = $env:TMP
    $savedTemp = $env:TEMP
    $link = $null
    $script:TwSettings.language = 'en'
    $events = [Collections.Generic.List[string]]::new()
    function Write-TwLog($Message, $Level) { $events.Add("$Level $Message") }
    function Get-TwFreeSpace($Drive) { return [IO.DriveInfo]::new($Drive).AvailableFreeSpace }
    function Get-TwFixtureRules([string]$Path) {
        $acl = (Get-Item -LiteralPath $Path -Force).GetAccessControl('Access')
        foreach ($ace in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            '{0}/{1}/{2}/{3}/{4}' -f $ace.IdentityReference.Value, $ace.AccessControlType,
                [int]$ace.FileSystemRights, [int]$ace.InheritanceFlags, [int]$ace.PropagationFlags
        }
    }
    function Add-TwFixtureGrant([string]$Path, [string]$Sid, [string]$Rights) {
        $entry = Get-Item -LiteralPath $Path -Force
        $acl = $entry.GetAccessControl('Access')
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            [Security.Principal.SecurityIdentifier]::new($Sid), $Rights, 'Allow'))
        $entry.SetAccessControl($acl)
    }
    try {
        $null = New-Item -ItemType Directory -Path $base -ErrorAction Stop
        $env:TMP = $base
        $env:TEMP = $base
        if (-not ('TwTestToken' -as [type])) {
            Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Security.Principal;
using System.Runtime.InteropServices;
public static class TwTestToken {
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr buffer, int size, out int length);

    // Only the runner's own restriction SIDs may need extra access to disposable test data.
    public static string[] RestrictedSids(IntPtr token) {
        const int TokenRestrictedSids = 11;
        int size;
        GetTokenInformation(token, TokenRestrictedSids, IntPtr.Zero, 0, out size);
        if (size <= 0) throw new Win32Exception(Marshal.GetLastWin32Error());
        IntPtr data = Marshal.AllocHGlobal(size);
        try {
            if (!GetTokenInformation(token, TokenRestrictedSids, data, size, out size))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            var groups = new string[Marshal.ReadInt32(data)];
            // TOKEN_GROUPS aligns its SID_AND_ATTRIBUTES array to pointer size.
            for (int i = 0; i < groups.Length; i++) {
                var sid = Marshal.ReadIntPtr(data, IntPtr.Size * (1 + 2 * i));
                groups[i] = new SecurityIdentifier(sid).Value;
            }
            return groups;
        } finally { Marshal.FreeHGlobal(data); }
    }
}
'@
        }
        $restrictionSids = [TwTestToken]::RestrictedSids([Security.Principal.WindowsIdentity]::GetCurrent().Token)
        $restricted = $restrictionSids.Count -gt 0
        $fixtureAcl = New-TwRelocationAcl
        if ($restricted) {
            $fixtureAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                [Security.Principal.WindowsIdentity]::GetCurrent().User, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
            # The runner also needs its workspace-specific access entries for test files.
            foreach ($ace in [IO.Directory]::GetAccessControl($base).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                if ($ace.IdentityReference.Value -in $restrictionSids -and $ace.IdentityReference.Value -like 'S-1-5-21-*' -and
                    $ace.AccessControlType -eq 'Allow') {
                    $fixtureAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                        $ace.IdentityReference, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
                }
            }
        }
        $userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        foreach ($pf in $false, $true) {
            $policy = New-TwRelocationAcl -ProgramFiles:$pf
            $grants = @{}
            foreach ($rule in $policy.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                if ($rule.AccessControlType -ne 'Allow' -or [int]$rule.InheritanceFlags -ne 3 -or
                    [int]$rule.PropagationFlags -ne 0 -or $rule.IsInherited) { throw 'Invalid relocation inheritance' }
                $grants[$rule.IdentityReference.Value] = [int]$rule.FileSystemRights
            }
            $full = [int][Security.AccessControl.FileSystemRights]::FullControl
            if (-not $policy.AreAccessRulesProtected -or $grants['S-1-5-18'] -ne $full -or
                $grants['S-1-5-32-544'] -ne $full -or $grants.Count -ne 3) { throw 'Unexpected relocation principals' }
            if ($pf) {
                if ($grants['S-1-5-32-545'] -ne [int][Security.AccessControl.FileSystemRights]'ReadAndExecute,Synchronize') {
                    throw 'Program Files ACL'
                }
            } elseif ($grants[$userSid] -ne [int][Security.AccessControl.FileSystemRights]'Modify,Synchronize') { throw 'Relocated ACL' }
        }
        $relocated = Join-Path $base 'Relocated'
        if (-not $restricted -and (Test-TwAdmin)) {
            foreach ($name in 'Users', 'Program Files', 'Program Files (x86)') {
                $path = Join-Path $relocated "$name\Example"
                Initialize-TwMoveParent $relocated $path
                Initialize-TwMoveParent $relocated $path -VerifyOnly
                $parent = [IO.Directory]::GetAccessControl((Split-Path -Parent $path))
                $policy = New-TwRelocationAcl -ProgramFiles:($name -ne 'Users')
                if ($parent.GetSecurityDescriptorSddlForm('Access') -ne $policy.GetSecurityDescriptorSddlForm('Access')) {
                    throw "Unexpected permissions on $name"
                }
            }
            'PASS protected relocation hierarchy on disk'
        } else {
            'PASS protected root and Program Files policies in memory (restricted or non-admin)'
        }
        $insecure = Join-Path $base 'other\Relocated'
        [void][IO.Directory]::CreateDirectory($insecure)
        $blocked = $false
        try { Initialize-TwMoveParent $insecure "$insecure\Users\App" }
        catch { $blocked = $_.Exception.Message -eq ((Get-TwText 'move.acl') -f $insecure) }
        if (-not $blocked -or (Test-Path -LiteralPath "$insecure\Users")) { throw 'Inherited relocation root accepted' }
        $target = Join-Path $base 'copy'
        $programs = Join-Path $base 'programs'
        if (Test-TwAdmin) {
            [void][IO.Directory]::CreateDirectory($programs, $fixtureAcl)
            $src = Join-Path $programs 'source'
            [void][IO.Directory]::CreateDirectory("$src\sub")
            [IO.File]::WriteAllText("$src\sub\one.txt", 'sample')
            Add-TwFixtureGrant "$src\sub" 'S-1-5-32-545' 'ReadAndExecute'
            Add-TwFixtureGrant "$src\sub\one.txt" 'S-1-5-11' 'Read'
            Copy-TwVerifiedFolder $src $target
            Assert-TwCopyAcl $src $target
            foreach ($suffix in '', '\sub', '\sub\one.txt') {
                $original = (Get-TwFixtureRules ($src + $suffix) | Sort-Object) -join '|'
                $copy = (Get-TwFixtureRules ($target + $suffix) | Sort-Object) -join '|'
                if (-not $original -or $copy -ne $original) { throw "DACL mismatch $suffix" }
            }
            Add-TwFixtureGrant "$target\sub\one.txt" 'S-1-5-11' 'Write'
            $blocked = $false
            try { Assert-TwCopyAcl $src $target } catch { $blocked = $_.Exception.Message -eq ((Get-TwText 'move.acl') -f "$target\sub\one.txt") }
            if (-not $blocked) { throw 'Writable nested file accepted' }
            Add-TwFixtureGrant $target 'S-1-5-32-545' 'Modify'
            $blocked = $false
            try { Assert-TwCopyAcl $src $target } catch { $blocked = $_.Exception.Message -eq ((Get-TwText 'move.acl') -f $target) }
            if (-not $blocked) { throw 'Writable destination accepted' }
            'PASS NTFS relocation ACLs, real robocopy, nested DACL equality and broad-write rejection'
            & {
                # Widen the copy after verification, as the manifest is recorded. All paths remain in the fixture.
                $transaction = @{ Destination = (Join-Path $base 'second'); Saved = $false; Checked = $false }
                function Get-TwMoveDest { $transaction.Destination }
                function Get-TwMoveRecords {}
                function Save-TwMoveManifest($Id, $Src, $Dst, $Add) {
                    $transaction.Saved = $Add
                    if ($Add) { Add-TwFixtureGrant $Dst 'S-1-5-11' 'Modify' }
                }
                function Initialize-TwMoveParent($Root, $Destination, [switch]$VerifyOnly) {
                    if (-not $VerifyOnly -or $Destination -ne $transaction.Destination) { throw 'Unexpected relocation root' }
                    $transaction.Checked = $true
                }
                $rejected = $false
                try { Move-TwItem @{ Id = 'fixture'; Src = $src } }
                catch { $rejected = $_.Exception.Message -eq ((Get-TwText 'move.acl') -f $transaction.Destination) }
                if (-not $rejected -or -not $transaction.Checked -or $transaction.Saved -or
                    (Test-Path -LiteralPath "$src.tw-bak") -or -not (Test-TwPlainFolder $src) -or
                    [IO.File]::ReadAllText("$src\sub\one.txt") -ne 'sample') { throw 'Failed pre-junction rollback' }
            }
            'PASS pre-junction ACL change restores the source and clears the manifest'
        } else {
            'SKIP NTFS relocation ACLs and pre-junction rollback (requires admin)'
        }

        $clean = Join-Path $base 'cache'
        $outside = Join-Path $base 'cache-sibling'
        $link = Join-Path $clean 'redirect'
        [void][IO.Directory]::CreateDirectory($outside)
        [void][IO.Directory]::CreateDirectory($link)
        [IO.File]::WriteAllText("$outside\keep.txt", 'sentinel')
        [IO.File]::WriteAllText("$link\keep.txt", 'local')
        [IO.File]::WriteAllText("$clean\delete.txt", 'gone')
        [IO.File]::WriteAllText("$clean\new.txt", 'new')
        [IO.File]::SetLastWriteTimeUtc("$clean\delete.txt", [DateTime]::UtcNow.AddDays(-2))
        $stale = Get-Item -LiteralPath "$link\keep.txt" -Force
        Rename-Item -LiteralPath $link -NewName 'original' -ErrorAction Stop
        $null = New-Item -ItemType Junction -Path $link -Target $outside -ErrorAction Stop
        $events.Clear()
        $freed = Remove-TwFiles $clean 24
        if ($freed -ne 4 -or [IO.File]::Exists("$clean\delete.txt") -or -not [IO.File]::Exists("$clean\new.txt") -or
            -not ($events -like "*$link*")) { throw "Cleanup age or junction skip: $events" }
        & {
            # Replay a FileInfo from before the directory was replaced, plus a sibling with the same prefix.
            function Get-TwFilesSafe { $stale; [IO.FileInfo]::new("$outside\keep.txt") }
            $events.Clear()
            if ((Remove-TwFiles $clean) -ne 0 -or $events.Count -ne 2) { throw 'Stale cleanup entry' }
        }
        if ([IO.File]::ReadAllText("$outside\keep.txt") -ne 'sentinel') { throw 'Cleanup escaped its root' }
        if ('wintemp' -in $script:TwCleanup.Id -or (Test-TwCleanupRoot "$env:SystemRoot\Temp")) { throw 'Shared Windows Temp' }
        'PASS cleanup age, real junction, stale FileInfo and sibling prefix, outside sentinel intact'
    } finally {
        $script:TwSettings.language = $savedLanguage
        $env:TMP = $savedTmp
        $env:TEMP = $savedTemp
        try {
            if ($link -and [IO.Directory]::Exists($link)) {
                $junction = Get-Item -LiteralPath $link -Force -ErrorAction Stop
                if ($junction.LinkType -ne 'Junction' -or @($junction.Target)[0] -ne $outside) { throw 'Unexpected fixture link' }
                # Unlink only the verified junction. PS 5.1 recursive removal can traverse it.
                [IO.Directory]::Delete($link, $false)
            }
            if (Test-Path -LiteralPath $base) {
                $resolved = (Resolve-Path -LiteralPath $base -ErrorAction Stop).ProviderPath
                if ((Split-Path -Parent $resolved) -ne $PSScriptRoot -or $resolved -ne $base -or
                    (Split-Path -Leaf $resolved) -notmatch '^tw-test-[a-f0-9]{32}$') { throw 'Unsafe teardown' }
                $null = Get-TwTreeStats $resolved
                Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
            }
        } catch { Write-Warning "Test cleanup failed: $($_.Exception.Message)"; throw }
    }
}

$bad = $valid.Clone()
$bad.Id = 'fixture'
$bad.Rec = $false
if (@(Test-TwCatalog @($bad)).Count) { throw 'Invalid Guard fixture' }
foreach ($value in 'DeviceGuard', 'SecureBoot', 'TPM', 'DEP', 'IOMMU', 'MemoryIntegrity', 'HVCI', 'VBS',
        'NoAutoUpdate', 'SmartScreen', 'EnableLUA', 'ConsentPromptBehaviorAdmin', 'DisableRealtimeMonitoring') {
    $bad.Reg = @(@{ P = 'HKLM:\Software\Example'; N = $value })
    if (-not @(Test-TwCatalog @($bad)).Count) { throw "Guard accepted $value" }
}
$bad.Remove('Reg')
foreach ($service in $script:TwGuardServices) {
    $bad.Svc = @(@{ N = $service })
    if (-not @(Test-TwCatalog @($bad)).Count) { throw "Guard accepted $service" }
}
$bad.Remove('Svc')
$bad.Task = @('\Microsoft\Windows\WindowsUpdate\Example')
if (-not @(Test-TwCatalog @($bad)).Count) { throw 'Task guard' }
foreach ($entry in $script:TwCatalog | Where-Object { $_.EnableOnly }) {
    if ($entry.Rec -or -not $entry.NoRevertAll -or [string]$entry.Revert -notmatch '^\s*throw ') { throw $entry.Id }
}
$bad.Remove('Task')
$bad.Apply = { Set-TwRegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'NoAutoUpdate' 1 }
$bad.Revert = { throw 'test only' }
if (-not @(Test-TwCatalog @($bad)).Count) { throw 'Guard missed a protected script block' }
$bad.Remove('Apply'); $bad.Remove('Revert')
foreach ($wuDisable in 'NoAutoUpdate', 'DisableWindowsUpdateAccess', 'AUOptions', 'SetDisableUXWUAccess') {
    $bad.Reg = @(@{ P = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; N = $wuDisable })
    if (-not @(Test-TwCatalog @($bad)).Count) { throw "Guard accepted WU disable $wuDisable" }
}
& {
    $guiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null)
    $selAst = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Select-TwTweaks' }, $true)
    if (-not $selAst) { throw 'Missing Select-TwTweaks' }
    . ([scriptblock]::Create($selAst.Extent.Text))
    $fMap = @{}
    foreach ($t in $script:TwCatalog) { $fMap[$t.Id] = if ($t.Os -eq 'Win10') { 'NA' } elseif ($t.Id -eq 'game.mpo') { 'On' } else { 'Off' } }
    $byWhy = @(Select-TwTweaks -Items $script:TwCatalog -Query 'ExcludeWUDriversInQualityUpdate' -StateMap $fMap)
    if ($byWhy.Count -ne 1 -or $byWhy[0].Id -ne 'upd.nodrivers') { throw 'Search by Why/Id failed' }
    $byFilter = @(Select-TwTweaks -Items $script:TwCatalog -Impact 'Comfort' -Risk 'Caution' -Reboot 'Reboot' -StateMap $fMap)
    if (-not ($byFilter.Id -contains 'game.mpo')) { throw 'Impact/Risk/Reboot filter failed' }
    $byAvail = @(Select-TwTweaks -Items $script:TwCatalog -Os 'Available' -StateMap $fMap)
    if ($byAvail.Id -contains 'ui.meetnow') { throw 'Available OS filter failed' }
    $byStateSort = @(Select-TwTweaks -Items $script:TwCatalog -Sort 'StateOn' -StateMap $fMap)
    if ($byStateSort[0].Id -ne 'game.mpo') { throw 'StateOn sort failed' }
}
'PASS protected registry, services, tasks, WU guard, search, filters and sorting'

# Shadow only in this child scope. No Windows restore or export command runs.
& {
    function New-TwRestorePoint { return $false }
    function New-TwBackup { throw 'mock backup failed' }
    $stopped = $false
    try { Protect-TwBatch @() } catch { $stopped = $_.Exception.Message -eq (Get-TwText 'batch.cancel') }
    if (-not $stopped) { throw 'Restore failure did not cancel before backup' }
    $stopped = $false
    try { Protect-TwBatch @() -RestoreDone } catch { $stopped = $_.Exception.Message -eq 'mock backup failed' }
    if (-not $stopped) { throw 'Backup failure did not stop the batch' }
}
'PASS batch stopped on restore and backup failures'
$launcher = Get-Content -LiteralPath (Join-Path $app 'Tweaker.ps1') -Raw -Encoding UTF8
$firstFrame = $launcher.IndexOf('[Windows.Threading.Dispatcher]::PushFrame($frame)')
if ($firstFrame -lt 0 -or $launcher.Substring(0, $firstFrame) -match 'Core\.ps1|Lang\.ps1|Catalog\.ps1|UI\.xaml|Find-TwSteamGame|Update-TwState') {
    throw 'Discovery or page data loaded before the first frame'
}
'PASS WPF first frame precedes page data and discovery'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
[xml]$xml = Get-Content -LiteralPath (Join-Path $app 'UI.xaml') -Raw -Encoding UTF8
$window = [Windows.Window]::new()
$window.Resources = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
$window.Style = $window.FindResource('MainWindow')
$window.Content = $window.FindResource('Workspace').LoadContent()
foreach ($name in 'NavList', 'ContentHost', 'LanguageButton', 'LogBox', 'BtnApplyRec', 'BtnRevertAll') {
    if (-not $window.Content.FindName($name)) { throw $name }
}
if ($window.FontFamily.Source -notmatch '(?:^|,\s*)Segoe UI$' -or $xml.OuterXml -match 'Mica') { throw 'Windows 10 WPF fallback' }
$window.Close()
'PASS WPF window loaded without display'

# Keep the status check in this process so no machine details reach the job log.
$statusJson = & (Join-Path $app 'Tweaker.ps1') -Status -Json -Language en
if ($LASTEXITCODE -ne 0) { throw 'Status failed' }
$statusObject = $statusJson | ConvertFrom-Json -ErrorAction Stop
if (-not $statusObject.System -or $statusObject.System.Build -ne $sys.Build -or $statusObject.Language -ne 'en' -or $statusObject.Tweaks.Count -ne $script:TwCatalog.Count -or
    $statusObject.Moves.Count -ne $script:TwMoves.Count -or $statusObject.Guard.Count -lt 1) {
    throw 'Status schema or language mismatch'
}
"PASS CLI $($statusObject.Language) ($($statusObject.Tweaks.Count) tweaks, $($statusObject.Moves.Count) moves, $($statusObject.Guard.Count) guard)"

# Presets: guard, security exclusion, laptop/work rules, combining, conflicts, auto-suggestion, Lang keys and read-only -ListPresets.
$catById = @{}
foreach ($t in $script:TwCatalog) { $catById[$t.Id] = $t }
$expectedPresets = 'safe', 'universal', 'gaming', 'esports', 'responsive', 'privacy', 'laptop', 'lowend', 'work', 'custom'
foreach ($pidName in $expectedPresets) {
    $p = Get-TwPreset $pidName
    if (-not $p) { throw "Missing preset $pidName" }
    foreach ($loc in 'ru', 'en') {
        $script:TwSettings.language = $loc
        if (-not (Get-TwText $p.Name) -or -not (Get-TwText $p.Desc)) { throw "Preset lang $loc $pidName" }
    }
    foreach ($tid in @($p.Tweaks)) {
        if (-not $catById.ContainsKey($tid)) { throw "Unknown preset tweak $pidName $tid" }
        if ($catById[$tid].Risk -eq 'Security' -or $catById[$tid].EnableOnly) { throw "Security tweak in $pidName $tid" }
    }
}
if ((Get-TwPreset 'laptop').Tweaks -contains 'perf.power') { throw 'perf.power in laptop' }
foreach ($tid in 'svc.spooler', 'svc.wsearch', 'app.onedrive', 'app.phonelink') {
    if ((Get-TwPreset 'work').Tweaks -contains $tid) { throw "Forbidden work tweak $tid" }
}
foreach ($tid in (Get-TwPreset 'safe').Tweaks) {
    if ($catById[$tid].Risk -ne 'Safe') { throw "Non-safe tweak in safe $tid" }
}
$cf1 = @(Get-TwPresetConflicts @('laptop', 'esports'))
$cf2 = @(Get-TwPresetConflicts @('esports', 'laptop'))
$cf3 = @(Get-TwPresetConflicts @('gaming', 'privacy'))
if ($cf1.Count -ne 1 -or $cf2.Count -ne 1 -or $cf3.Count -ne 0) { throw 'Preset conflict detection' }
$merged = Resolve-TwPresetSelection -PresetIds @('gaming', 'privacy') -Catalog $script:TwCatalog -IncludeUnavailable
if ($merged.Conflicts.Count -ne 0 -or $merged.TweakIds.Count -ne @($merged.TweakIds | Select-Object -Unique).Count) { throw 'Preset merge dedup' }
# Custom preset must filter out Security, ConfirmOnly, Appx and NA tweaks on resolution and settings load.
$savedCustom = @($script:TwSettings.customTweaks)
$script:TwSettings.customTweaks = @('app.junk')
$tamperedErrors = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
if (-not ($tamperedErrors -like '*custom app.junk*')) { throw 'Test-TwPresets accepted app.junk in customTweaks' }
$script:TwSettings.customTweaks = @('sec.defender', 'sec.cloud', 'app.junk', 'game.powerthrottle', 'perf.menudelay', 'priv.recall')
$fakeStates = @{ 'sec.defender' = 'On'; 'sec.cloud' = 'On'; 'app.junk' = 'Off'; 'game.powerthrottle' = 'Off'; 'perf.menudelay' = 'Off'; 'priv.recall' = 'NA' }
$customRes = Resolve-TwPresetSelection -PresetIds @('custom') -Catalog $script:TwCatalog -StateMap $fakeStates
if ($customRes.TweakIds.Count -ne 1 -or $customRes.TweakIds[0] -ne 'perf.menudelay') { throw 'Custom security/Appx/ConfirmOnly/NA filter' }
& {
    $tempRoot = Join-Path $PSScriptRoot ('tw-cfg-' + [guid]::NewGuid().ToString('N'))
    $prevRoot = $script:TwRoot
    $prevSettings = $script:TwSettings
    try {
        [void][IO.Directory]::CreateDirectory((Join-Path $tempRoot 'config'))
        $badJson = @{
            language = 'ru'
            activePreset = 'custom'
            customTweaks = @('app.junk', 'app.xbox', 'game.powerthrottle', 'sec.defender', 'unknown.tweak', 'perf.menudelay')
        } | ConvertTo-Json
        [IO.File]::WriteAllText((Join-Path $tempRoot 'config\settings.json'), $badJson, [Text.Encoding]::UTF8)
        $script:TwRoot = $tempRoot
        Initialize-TwSettings -DeferVolumes
        if ($script:TwSettings.customTweaks.Count -ne 1 -or $script:TwSettings.customTweaks[0] -ne 'perf.menudelay') {
            throw "customTweaks load filter failed: $($script:TwSettings.customTweaks -join ',')"
        }
        if (@(Test-TwPresets $script:TwPresets $script:TwCatalog).Count) { throw 'Filtered customTweaks failed Test-TwPresets' }
    } finally {
        $script:TwRoot = $prevRoot
        $script:TwSettings = $prevSettings
        Set-TwDataPaths $root
        if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
# Verify GUI Invoke-TwPresetApply blocks app.junk and ignores -SkipPrompt on Caution/Appx/ConfirmOnly.
& {
    $guiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null)
    $fnAst = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TwPresetApply' }, $true)
    if (-not $fnAst) { throw 'Missing Invoke-TwPresetApply' }
    . ([scriptblock]::Create($fnAst.Extent.Text))
    $script:IsAdmin = $true
    $prompts = [Collections.Generic.List[string]]::new()
    $jobs = [Collections.Generic.List[string]]::new()
    function Show-TwMessage([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') {
        $prompts.Add("$Buttons|$Icon|$Text")
        return 'No'
    }
    function Get-TwItemState([string]$Id) { return 'Off' }
    function Start-TwJob([string]$Title) { $jobs.Add($Title) }
    function Save-TwPresetSettings {}
    function Show-TwPage([string]$Key) {}

    $junkItem = $script:TwCatalog | Where-Object { $_.Id -eq 'app.junk' } | Select-Object -First 1
    $fakeJunkSel = [pscustomobject]@{ Conflicts = @(); Presets = @((Get-TwPreset 'custom')); Tweaks = @($junkItem); AvailableCount = 1 }
    $appliedJunk = Invoke-TwPresetApply -PresetIds @('custom') -Selection $fakeJunkSel -SkipPrompt
    if ($appliedJunk -or $jobs.Count -ne 0 -or $prompts.Count -ne 1 -or $prompts[0] -notlike 'OK|Warning|*app.junk*') {
        throw "app.junk was not blocked in Invoke-TwPresetApply -SkipPrompt ($appliedJunk, jobs=$($jobs.Count), prompts=$prompts)"
    }

    $prompts.Clear()
    $cautionItem = $script:TwCatalog | Where-Object { $_.Id -eq 'game.mpo' } | Select-Object -First 1
    $fakeCautionSel = [pscustomobject]@{ Conflicts = @(); Presets = @((Get-TwPreset 'custom')); Tweaks = @($cautionItem); AvailableCount = 1 }
    $appliedCaution = Invoke-TwPresetApply -PresetIds @('custom') -Selection $fakeCautionSel -SkipPrompt
    if ($appliedCaution -or $jobs.Count -ne 0 -or $prompts.Count -ne 1 -or $prompts[0] -notlike 'YesNo|Warning*') {
        throw "-SkipPrompt bypassed confirmation for Caution tweak ($appliedCaution, jobs=$($jobs.Count), prompts=$prompts)"
    }
}
$script:TwSettings.customTweaks = $savedCustom
'PASS presets schema, Guard, security/Appx/ConfirmOnly exclusion, settings.json filter, -SkipPrompt safety, merge and conflicts'

foreach ($loc in 'ru', 'en') {
    $script:TwSettings.language = $loc
    $sLaptop = Get-TwPresetSuggestion -SystemInfo ([pscustomobject]@{ DeviceType = 'Laptop'; RamGB = 16; SystemDisk = 'SSD'; GpuVendors = @('Intel'); HybridGpu = $false; Gpu = 'Intel Iris Xe' }) -GamingApps @()
    if ($sLaptop.PresetId -ne 'laptop' -or -not $sLaptop.Reason -or $sLaptop.Warning) { throw "Suggest laptop $loc" }
    $sLaptopGpu = Get-TwPresetSuggestion -SystemInfo ([pscustomobject]@{ DeviceType = 'Laptop'; RamGB = 16; SystemDisk = 'SSD'; GpuVendors = @('Intel', 'NVIDIA'); HybridGpu = $true; Gpu = 'Intel UHD + NVIDIA RTX' }) -GamingApps @()
    if ($sLaptopGpu.PresetId -ne 'gaming' -or -not $sLaptopGpu.Reason -or -not $sLaptopGpu.Warning) { throw "Suggest laptop dGPU $loc" }
    $sLow = Get-TwPresetSuggestion -SystemInfo ([pscustomobject]@{ DeviceType = 'PC'; RamGB = 8; SystemDisk = 'HDD'; GpuVendors = @('Intel'); HybridGpu = $false; Gpu = 'Intel UHD' }) -GamingApps @('Steam')
    if ($sLow.PresetId -ne 'lowend' -or -not $sLow.Reason) { throw "Suggest 8GB HDD $loc" }
    $sGaming = Get-TwPresetSuggestion -SystemInfo ([pscustomobject]@{ DeviceType = 'PC'; RamGB = 32; SystemDisk = 'SSD'; GpuVendors = @('NVIDIA'); HybridGpu = $false; Gpu = 'NVIDIA RTX' }) -GamingApps @('Steam', 'FACEIT')
    if ($sGaming.PresetId -ne 'gaming' -or -not $sGaming.Reason.Contains('Steam')) { throw "Suggest gaming PC $loc" }
    $sUniv = Get-TwPresetSuggestion -SystemInfo ([pscustomobject]@{ DeviceType = 'PC'; RamGB = 16; SystemDisk = 'SSD'; GpuVendors = @('Intel'); HybridGpu = $false; Gpu = 'Intel UHD' }) -GamingApps @()
    if ($sUniv.PresetId -ne 'universal' -or -not $sUniv.Reason) { throw "Suggest universal $loc" }
}
'PASS preset auto-suggestion on laptop, laptop dGPU, 8 GB HDD, gaming PC and universal (ru, en)'

$settingsPath = Join-Path $root 'config\settings.json'
$beforeExists = Test-Path -LiteralPath $settingsPath
$beforeHash = if ($beforeExists) { (Get-FileHash -LiteralPath $settingsPath -Algorithm SHA256).Hash } else { '' }
$presetJson = & (Join-Path $app 'Tweaker.ps1') -ListPresets -Json -Language en
if ($LASTEXITCODE -ne 0) { throw 'ListPresets failed' }
$presetList = @($presetJson | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
if ($presetList.Count -ne 10 -or -not ($presetList | Where-Object { $_.Id -eq 'gaming' })) { throw 'ListPresets schema' }
$afterExists = Test-Path -LiteralPath $settingsPath
$afterHash = if ($afterExists) { (Get-FileHash -LiteralPath $settingsPath -Algorithm SHA256).Hash } else { '' }
if ($beforeExists -ne $afterExists -or $beforeHash -ne $afterHash) { throw 'ListPresets modified settings.json' }
"PASS CLI -ListPresets read-only ($($presetList.Count) presets, settings untouched)"
