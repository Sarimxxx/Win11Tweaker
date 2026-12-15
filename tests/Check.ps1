#requires -Version 5.1
# No system changes. File operations use disposable fixtures under tests only.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'
$files = @(Get-ChildItem -LiteralPath $app, $PSScriptRoot, (Join-Path $root 'tools') -Filter '*.ps1' -File -Recurse)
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

# Parse embedded Windows PowerShell steps without installing or running CI dependencies.
$workflow = [IO.File]::ReadAllText((Join-Path $root '.github\workflows\lint.yml'))
$steps = [regex]::Matches($workflow, '(?m)^        run: \|\r?\n((?:          .*\n)+)')
if (-not $steps.Count) { throw 'Missing CI script blocks' }
foreach ($step in $steps) {
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($step.Groups[1].Value, [ref]$null, [ref]$errors)
    if ($errors.Count) { throw "CI PowerShell syntax $($errors | Out-String)" }
}
"PASS CI PowerShell script blocks ($($steps.Count))"

. (Join-Path $app 'Core.ps1')
$script:TwSettings = [ordered]@{ language = 'en'; targetDrive = ''; logDir = 'logs' }
Set-TwDataPaths $root
$script:TwLangStrict = $true
Test-TwLanguage
$allLocales = @((Get-TwLanguages).Code)
foreach ($key in $script:TwStrings.en.Keys) {
    $format = @([regex]::Matches($script:TwStrings.en[$key], '\{\d[^}]*\}') | ForEach-Object { $_.Value } | Sort-Object) -join ','
    foreach ($locale in $allLocales) {
        if ($locale -ceq 'en') { continue }
        $value = $script:TwStrings[$locale][$key]
        $slots = @([regex]::Matches($value, '\{\d[^}]*\}') | ForEach-Object { $_.Value } | Sort-Object) -join ','
        if (-not $value.Trim() -or $format -cne $slots) { throw "Translation $locale $key" }
    }
}
"PASS $($allLocales.Count) languages keys and placeholders ($($script:TwStrings.en.Count) each)"
foreach ($language in $allLocales) {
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
# Exercise the dispatch and all admin gates with inert implementations.
& {
    $calls = @{ Admin=$false; Count=0 }
    function Test-TwAdmin { $calls.Admin }
    function Write-TwLog {}
    function Restart-TwExplorer { $calls.Count++ }
    function Get-TwStorageHealth { $calls.Count++; 'storage' }
    function Get-TwReliabilitySummary { $calls.Count++; 'reliability' }
    function Reset-TwUpdateCache { $calls.Count++; 'cache' }
    function Invoke-TwRepairProcess {
        param($FilePath,$Arguments,$Title,[switch]$UnicodeOutput,$CancelToken,$FixedSeconds)
        $calls.Count++
        if ($Arguments -match '/output "([^"]+)"') {
            if ((Split-Path -Parent $Matches[1]) -ne $script:TwLogDir) { throw 'Unexpected report path' }
            [IO.File]::WriteAllText($Matches[1],'fixture')
        }
        @{ Cancelled=[bool]$CancelToken; ExitCode=0; Summary='mock' }
    }
    $before = $script:TwLogDir
    $fixture = Join-Path $PSScriptRoot ('tw-repair-' + [guid]::NewGuid().ToString('N'))
    try {
        $script:TwLogDir = $fixture
        foreach ($item in $script:TwRepairs) {
            $calls.Count = 0
            if ($item.Admin) {
                $calls.Admin = $false
                $denied = $false
                try { $null = Invoke-TwRepairAction $item.Id } catch { $denied = $_.Exception.Message -eq (Get-TwText 'admin.required') }
                if (-not $denied -or $calls.Count) { throw "Repair admin gate $($item.Id)" }
            }
            $calls.Admin = $true
            $result = Invoke-TwRepairAction $item.Id
            if (-not $calls.Count -or $result.Id -ne $item.Id -or -not $result.Text) { throw "Repair dispatch $($item.Id)" }
            if ($item.Cancellable -and (Invoke-TwRepairAction $item.Id $true).Text -ne 'mock') { throw "Repair cancellation $($item.Id)" }
        }
    } finally {
        $script:TwLogDir = $before
        if (Test-Path -LiteralPath $fixture) {
            try {
                $resolved = [IO.Path]::GetFullPath($fixture)
                if ([IO.Path]::GetDirectoryName($resolved) -ne $PSScriptRoot -or
                    [IO.Path]::GetFileName($resolved) -notmatch '^tw-repair-[a-f0-9]{32}$' -or
                    -not (Test-TwPlainFolder $resolved)) { throw 'Unsafe repair fixture teardown' }
                $null = Get-TwTreeStats $resolved
                Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
            } catch { Write-Warning $_.Exception.Message; throw }
        }
    }
}
'PASS repair dispatch, admin gates, cancellation and reports (12 mocked actions)'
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
        if ($issues.Count -or $script:TwCatalog.Count -ne 127) { throw "Catalog $build $issues ($($script:TwCatalog.Count))" }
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
        "PASS $($fixture.Os) $build ($na platform NA, $(127 - $na) eligible, variants and boundaries)"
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

if ((Get-TwDefaultLanguage 'kk-KZ') -ne 'kk' -or (Get-TwDefaultLanguage 'KK-latn-KZ') -ne 'kk' -or (Get-TwDefaultLanguage 'ru-RU') -ne 'ru' -or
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
        'NoAutoUpdate', 'WindowsFirewall', 'FirewallPolicy', 'SmartScreen', 'EnableLUA', 'ConsentPromptBehaviorAdmin', 'DisableRealtimeMonitoring') {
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
foreach ($wuDisable in 'NoAutoUpdate', 'DisableWindowsUpdateAccess', 'AUOptions', 'SetDisableUXWUAccess', 'DeferQualityUpdates', 'DeferQualityUpdatesPeriodInDays') {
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
foreach ($name in 'NavList', 'ContentHost', 'LanguageButton', 'LogBox', 'BtnRefresh', 'BtnToggleLog', 'PageFooter') {
    if (-not $window.Content.FindName($name)) { throw $name }
}
if ($window.Content.FindName('BtnRevertAll')) { throw 'BtnRevertAll must not be in top bar' }
if ($window.FontFamily.Source -notmatch '(?:^|,\s*)Segoe UI$' -or $xml.OuterXml -match 'Mica') { throw 'Windows 10 WPF fallback' }
$window.Close()
'PASS WPF window loaded without display'

# Report paths only, never matched text. Scan both tracked working files and staged content.
if (Test-Path -LiteralPath (Join-Path $root '.git')) {
    $digits = '[0-9]{16}|(^|[^0-9])[0-9]{4}([ -][0-9]{4}){3}([^0-9]|$)'
    if (('1' * 16) -notmatch $digits -or ((('2' * 4) + ' ') * 4) -notmatch $digits) { throw 'Card detector' }
    foreach ($cached in $false,$true) {
        $gitArgs = @('-C',$root,'grep','-I','-l','-E')
        if ($cached) { $gitArgs += '--cached' }
        $found = @(& git @gitArgs $digits --)
        if ($LASTEXITCODE -ne 1 -or $found.Count) { throw "Tracked payment number or scan failure in $($found -join ', ')" }
    }
    $private = @(& git -C $root ls-files -- 'config/donate.json')
    if ($LASTEXITCODE -or $private.Count) { throw 'Do not commit config/donate.json with payment data' }
    'PASS tracked files and Git index contain no payment numbers or donate.json'
} else { 'SKIP tracked payment-data scan (no Git checkout)' }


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
foreach ($id in 'game.mpo', 'game.vrropt', 'exp.downloadsgroup') {
    $item = $catById[$id]
    if ($item.Risk -ne 'Caution' -or $item.Rec -or -not $item.NoPreset -or $id -in $script:TwPresets.Tweaks) { throw "Manual only $id" }
    $script:TwSettings.customTweaks = @($id)
    if (-not @(Test-TwPresets $script:TwPresets $script:TwCatalog).Count) { throw "Custom accepted $id" }
    Sync-TwCustomTweaks $script:TwCatalog
    if ($script:TwSettings.customTweaks.Count) { throw "Stored custom accepted $id" }
}
'PASS quality updates protected and manual-only MPO, VRR, Downloads'
$expectedPresets = 'safe', 'universal', 'gaming', 'esports', 'responsive', 'privacy', 'laptop', 'lowend', 'work', 'custom'
foreach ($pidName in $expectedPresets) {
    $p = Get-TwPreset $pidName
    if (-not $p) { throw "Missing preset $pidName" }
    foreach ($loc in 'ru', 'kk', 'en') {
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
        if (Test-Path -LiteralPath $tempRoot) {
            try {
                if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($tempRoot)) -ne $PSScriptRoot -or
                    [IO.Path]::GetFileName($tempRoot) -notmatch '^tw-cfg-[a-f0-9]{32}$') { throw 'Unsafe config teardown' }
                Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction Stop
            } catch { Write-Warning $_.Exception.Message; throw }
        }
    }
}
# Verify GUI Invoke-TwPresetApply blocks app.junk, stages Caution tweaks into $script:Pending without starting a job, and flags Caution for risk confirmation.
& {
    . (Join-Path $app 'ToolsUI.ps1')
    $guiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null)
    $fnAst = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TwPresetApply' }, $true)
    if (-not $fnAst) { throw 'Missing Invoke-TwPresetApply' }
    . ([scriptblock]::Create($fnAst.Extent.Text))
    $script:IsAdmin = $true
    $script:Pending = [ordered]@{}
    $script:PendingMeta = $null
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
    function Update-TwTweakRowVisual([string]$Id) {}
    function Update-TwApplyBar {}

    $junkItem = $script:TwCatalog | Where-Object { $_.Id -eq 'app.junk' } | Select-Object -First 1
    $fakeJunkSel = [pscustomobject]@{ Conflicts = @(); Presets = @((Get-TwPreset 'custom')); Tweaks = @($junkItem); AvailableCount = 1 }
    $appliedJunk = Invoke-TwPresetApply -PresetIds @('custom') -Selection $fakeJunkSel -SkipPrompt
    if ($appliedJunk -or $jobs.Count -ne 0 -or $script:Pending.Count -ne 0 -or $prompts.Count -ne 1 -or $prompts[0] -notlike 'OK|Warning|*app.junk*') {
        throw "app.junk was not blocked in Invoke-TwPresetApply -SkipPrompt ($appliedJunk, jobs=$($jobs.Count), prompts=$prompts)"
    }

    $prompts.Clear()
    $cautionItem = $script:TwCatalog | Where-Object { $_.Id -eq 'perf.power' } | Select-Object -First 1
    $fakeCautionSel = [pscustomobject]@{ Conflicts = @(); Presets = @((Get-TwPreset 'custom')); Tweaks = @($cautionItem); AvailableCount = 1 }
    $appliedCaution = Invoke-TwPresetApply -PresetIds @('custom') -Selection $fakeCautionSel -SkipPrompt
    $riskList = @(Get-TwPendingRiskItems $script:Pending $script:TwCatalog '')
    if (-not $appliedCaution -or $jobs.Count -ne 0 -or $prompts.Count -ne 0 -or $script:Pending['perf.power'] -ne 'On' -or $riskList.Count -ne 1 -or $riskList[0].Id -ne 'perf.power') {
        throw "Caution preset staging or risk detection failed ($appliedCaution, jobs=$($jobs.Count), risk=$($riskList.Count))"
    }
}
$script:TwSettings.customTweaks = $savedCustom
'PASS presets schema, Guard, security/Appx/ConfirmOnly exclusion, settings.json filter, -SkipPrompt safety, merge and conflicts'

foreach ($loc in 'ru', 'kk', 'en') {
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
'PASS preset auto-suggestion on laptop, laptop dGPU, 8 GB HDD, gaming PC and universal (ru, kk, en)'

$settingsPath = Join-Path $root 'config\settings.json'
$beforeExists = Test-Path -LiteralPath $settingsPath
$beforeHash = if ($beforeExists) { (Get-FileHash -LiteralPath $settingsPath -Algorithm SHA256).Hash } else { '' }
$presetJson = & (Join-Path $app 'Tweaker.ps1') -ListPresets -Json -Language en
if ($LASTEXITCODE -ne 0) { throw 'ListPresets failed' }
$presetList = @($presetJson | ConvertFrom-Json -ErrorAction Stop | ForEach-Object { $_ })
if ($presetList.Count -ne 11 -or -not ($presetList | Where-Object { $_.Id -eq 'gaming' }) -or -not ($presetList | Where-Object { $_.Id -eq 'simple' })) { throw 'ListPresets schema' }
$afterExists = Test-Path -LiteralPath $settingsPath
$afterHash = if ($afterExists) { (Get-FileHash -LiteralPath $settingsPath -Algorithm SHA256).Hash } else { '' }
if ($beforeExists -ne $afterExists -or $beforeHash -ne $afterHash) { throw 'ListPresets modified settings.json' }
"PASS CLI -ListPresets read-only ($($presetList.Count) presets, settings untouched)"

# Stage 4. The only writable paths in these tests are below a unique fixture in tests.
foreach ($module in 'Changes','History','Metrics','Profiles','Options','Support') { . (Join-Path $app ($module + '.ps1')) }
function Assert-TwRejected([scriptblock]$Action, [string]$Label) {
    $rejected = $false
    try { $null = & $Action } catch { $rejected = $true }
    if (-not $rejected) { throw "Accepted $Label" }
}

function Test-TwPreviewCoverage($Catalog) {
    # Only inspect actual switch labels, including grouped { $_ -in ... } cases.
    $switch = (Get-Command Get-TwExtraChanges).ScriptBlock.Ast.Find({
        param($n) $n -is [Management.Automation.Language.SwitchStatementAst] -and $n.Condition.Extent.Text -eq '$Item.Id'
    }, $true)
    $covered = @(foreach ($clause in $switch.Clauses) {
        if (-not $clause.Item2.Statements.Count) { continue }
        $clause.Item1.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true) |
            ForEach-Object { $_.Value }
    })
    foreach ($t in $Catalog) {
        if ($t.Apply -and -not ($t.Reg -or $t.Svc -or $t.Task -or $t.Appx -or $t.EnableOnly) -and
            $t.Id -notin $covered) { throw "No preview for $($t.Id)" }
    }
}
Test-TwPreviewCoverage $script:TwCatalog
Assert-TwRejected { Test-TwPreviewCoverage @(@{ Id='fixture.unhandled'; Apply={ throw 'Must never run' } }) } 'missing preview'
if ($launcher -notmatch 'Write-TwLog \$script:RefreshText' -or $launcher -notmatch '\$script:RefreshWatch\.Stop\(' -or
    $launcher -notmatch '\$MeasureStartup -and -not \$VisibleStartup') {
    throw 'Visible startup instrumentation'
}
foreach ($locale in 'ru','kk','en') {
    $script:TwSettings.language = $locale
    if ((Get-TwText 'game.mpo.why') -notmatch 'NVIDIA answer ID 5157' -or
        (Format-TwPlanValue $script:D) -ne (Get-TwText 'plan.absent') -or
        (Format-TwPlanValue $script:D -After) -ne (Get-TwText 'plan.del')) { throw 'Plan markers or MPO source' }
}
'PASS preview coverage including negative fixture, visible timings, localized markers and MPO reference'

function Get-TwDataFingerprint {
    foreach ($folder in 'config','logs','backups','history') {
        $path = Join-Path $root $folder
        if ([IO.Directory]::Exists($path)) {
            $folder
            foreach ($f in Get-ChildItem -LiteralPath $path -File -Recurse | Sort-Object FullName) {
                "$($f.FullName)|$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
            }
        }
    }
}

$beforeDryRun = @(Get-TwDataFingerprint) -join ';'
$driftJson = & (Join-Path $app 'Tweaker.ps1') -DriftCheck -Json -Language en
if ($LASTEXITCODE -or ([string]$driftJson).Trim() -notmatch '^\[') { throw 'Drift CLI' }
foreach ($action in @(@{Apply='Recommended'}, @{Apply='sec.fileext'}, @{Revert='sec.fileext'}, @{Preset='safe'}, @{Revert='All'})) {
    $output = @(& (Join-Path $app 'Tweaker.ps1') @action -WhatIf -Json -Language en 2>&1)
    $cliErrors = @($output | Where-Object { $_ -is [Management.Automation.ErrorRecord] })
    # A host without eligible tweaks (for example Windows Server on CI) must report an empty mode, not a plan.
    if ($action.Preset -and $LASTEXITCODE -eq 1 -and $cliErrors.Count -eq 1 -and
        $cliErrors[0].Exception.Message -ceq (Get-TwText 'cli.presetEmpty')) { continue }
    $jsonPlan = @($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }) -join [Environment]::NewLine
    if ($LASTEXITCODE -or $cliErrors.Count -or $jsonPlan.Trim() -notmatch '^\[') { throw 'CLI dry run' }
    $rows = @($jsonPlan | ConvertFrom-Json | ForEach-Object { $_ })
    foreach ($row in $rows) {
        if ($row.Before -eq $script:D -or $row.After -eq $script:D -or -not $row.Path -or -not $row.Reboot -or $row.Id -notin $script:TwCatalog.Id -or $row.Before -ceq $row.After) { throw 'Incomplete plan' }
    }
}
if ($beforeDryRun -cne (@(Get-TwDataFingerprint) -join ';')) { throw 'Dry run wrote files' }
if ($beforeHash -and $beforeHash -ne (Get-FileHash -LiteralPath $settingsPath -Algorithm SHA256).Hash) { throw 'Dry run changed settings' }
'PASS CLI -DriftCheck and -WhatIf Apply/Recommended/Preset/Revert/All JSON, settings hash, logs, backups and history untouched'

& {
    $hits = @{ Write=0; Batch=0; Calls=0 }
    function Set-TwRegValue { $hits.Write++; throw 'Write attempted' }
    function Set-TwSvcStart { $hits.Write++; throw 'Write attempted' }
    function Set-TwTaskState { $hits.Write++; throw 'Write attempted' }
    function Set-TwAppRegistration { $hits.Write++; throw 'Write attempted' }
    function Get-TwRegValue { 0 }
    function Get-TwSvcStart { 'Manual' }
    function Get-TwTaskState { 'Ready' }
    function Test-TwAppxPresent { $true }
    function Test-TwAvailable { $true }
    function Protect-TwBatch { $hits.Batch++; throw 'Batch reached' }
    function Invoke-TwTweakList { $hits.Write++ }
    # sec.fileext is Basic; the Appx/Svc/Task probe below must be Advanced to stay valid.
    $probe = $valid.Clone(); $probe.Rec = $false; $probe.Level = 'Advanced'
    $probe.Reg = @(New-TwRegistrySpec 'HKCU:\Software\Fixture' 'Flag' 1 0)
    $probe.Svc = @(New-TwServiceSpec 'Fixture' 'Disabled' 'Manual')
    $probe.Task = @('\Fixture'); $probe.Appx = @('Fixture')
    $probe.Apply = { $hits.Write++ }; $probe.Revert = { $hits.Write++ }
    $data = @(Get-TwChangePlan @($probe) $true)
    if (($data.Type -join ',') -ne 'Reg,Svc,Task,Appx' -or $data[0].Before -ne '0' -or $data[0].After -ne '1' -or
        $data[1].After -ne 'Disabled' -or $data[2].After -ne 'Disabled' -or $hits.Write) { throw 'Read-only changes' }
    $probe.Reg[0].N = 'DisableRealtimeMonitoring'
    Assert-TwRejected { Get-TwChangePlan @($probe) $true } 'protected preview'
    Assert-TwRejected { Get-TwChangePlan @($catById['sec.defender']) $false } 'enable-only revert'
    function Get-TwOperations { [pscustomobject]@{ Rows = $data; Tweaks = @($probe); Enable = $true } }
    Assert-TwRejected { Invoke-TwConfirmedPlan @{ Kind='Preset' } @($data[0]) } 'stale plan'
    if ($hits.Batch -or $hits.Write) { throw 'Stale plan side effects' }
    Assert-TwRejected { Invoke-TwConfirmedPlan @{ Kind='Snapshot' } $data } 'backup failure'
    if ($hits.Batch -ne 1 -or $hits.Write) { throw 'Snapshot protection' }
}
& {
    $script:TwSettings.supportReminders=$true
    $script:TwSettings.supportShownCount=0
    $row = [pscustomobject]@{ Type='Reg'; Path='Fixture'; Before='0'; After='1' }
    $item = @{ Id='fixture'; Name='Test' }
    function Write-TwLog {}
    function Send-TwProgress {}
    function Update-TwApplied {}
    function Get-TwOperations { [pscustomobject]@{ Rows=@($row); Tweaks=@($item); Enable=$true } }
    function Invoke-TwTweak { $fixtureResult.Value }
    $fixtureResult = @{ Value=$null }
    foreach ($status in @($true,$false,$null)) {
        $fixtureResult.Value=$status
        $outcome = Invoke-TwConfirmedPlan @{Kind='Apply';Ids=@('fixture')} @($row)
        if ((Test-TwSupportDue $outcome) -ne ($status -eq $true)) { throw 'Support after a failed or skipped operation' }
    }
}
'PASS preview Reg/Svc/Task/Appx, zero setter calls, Guard, stale plan and snapshot batch gates'

& {
    . (Join-Path $app 'ToolsUI.ps1')
    $script:IsAdmin = $true
    $SelfTest = $false
    $counter = @{ Jobs=0; Dialogs=0; Paints=0 }
    function Show-TwPage { $counter.Paints++ }
    function New-TwPreviewWindow {
        $counter.Dialogs++
        $dialog = [pscustomobject]@{}
        $dialog | Add-Member ScriptMethod ShowDialog { $false }
        $dialog
    }
    function Start-TwJob($Title, $Code, $Vars, $OnDone) {
        if ($Code -match 'Protect-TwBatch|Invoke-TwConfirmedPlan|Invoke-TwTweakList') { throw 'Mutation after cancel' }
        $counter.Jobs++
        & $OnDone ([pscustomobject]@{ Request=$Vars.TwRequest; Rows=@([pscustomobject]@{Id='sec.fileext'}) })
    }
    foreach ($kind in 'Apply','Revert','RevertAll','Recommended','Preset','Drift','Snapshot') {
        Start-TwPreview @{ Kind=$kind; Ids=@('sec.fileext'); Batch=$true }
    }
    if ($counter.Jobs -ne 7 -or $counter.Dialogs -ne 7 -or $counter.Paints -ne 7) { throw 'Preview cancellation' }
    $script:IsAdmin = $false
}
'PASS GUI cancellation on seven action paths, no second job'

& {
    $base = Join-Path $PSScriptRoot ('tw-features-' + [guid]::NewGuid().ToString('N'))
    $savedRoot = $script:TwRoot; $savedSettings = $script:TwSettings; $savedCache = $script:TwCache
    $savedCatalog = $script:TwCatalog
    try {
        [void][IO.Directory]::CreateDirectory((Join-Path $base 'config'))
        [void][IO.Directory]::CreateDirectory((Join-Path $base 'backups'))
        & {
            $fixture = Join-Path $base 'release'
            foreach ($dir in 'app','app\lang','config','tools','docs','logs','backups','history','tests') {
                [void][IO.Directory]::CreateDirectory((Join-Path $fixture $dir))
            }
            foreach ($file in 'Start.bat','LICENSE','README.md','CHANGELOG.md','tools/Build-Release.ps1',
                'config/app.json','config/apps.json','config/donate.example.json','config/supporters.example.json','config/ooshutup10-claude.cfg',
                'docs/Myths.md','docs/Windows10.md','docs/screenshot.png') {
                Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $fixture $file)
            }
            $runtime = @(Get-ChildItem -LiteralPath $app -File | Where-Object { $_.Extension -in '.ps1','.xaml' })
            foreach ($file in $runtime) {
                Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $fixture 'app')
            }
            $langRuntime = @(Get-ChildItem -LiteralPath (Join-Path $app 'lang') -File -Filter '*.ps1')
            foreach ($file in $langRuntime) {
                Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $fixture 'app\lang')
            }
            foreach ($file in 'docs/Stage5.md','backups/data','history/data','logs/data','config/settings.json',
                'config/moves.json','tests/Check.ps1','app/private.w11t.json','local.w11t.json','app/unlisted.ps1') {
                [IO.File]::WriteAllText((Join-Path $fixture $file),'private-fixture')
            }
            $build = Join-Path $fixture 'tools\Build-Release.ps1'
            $donate = Join-Path $fixture 'config\donate.json'
            $validLink = '{"type":"link","title":"Fixture","url":"https://example.invalid/support"}'
            $zip = Join-Path $fixture "dist\Win11Tweaker-v$script:TwVersion.zip"
            $sums = Join-Path $fixture 'dist\SHA256SUMS.txt'
            $invalidCard = '[{"type":"card","bank":"test","value":"' + ('1' * 16) + '"}]'
            foreach ($bad in $invalidCard,'broken','[]','[{}]', '[{"type":"phone","bank":"test","value":"+X"}]',
                "[$validLink,{}]",'[{"type":"link","title":"X","url":"http://example.invalid"}]') {
                [IO.File]::WriteAllText($donate,$bad)
                Assert-TwRejected { & $build -IncludeDonate } 'invalid donation config'
                if (Test-Path -LiteralPath $zip) { throw 'Invalid release published' }
            }
            [IO.File]::WriteAllText($donate,"[$validLink]")
            foreach ($include in $true,$false) {
                $lines = if ($include) { & $build -IncludeDonate } else { & $build }
                $report = $lines -join ' '
                if (-not $report.Contains("config/donate.json included: $include") -or $report.Contains('example.invalid')) {
                    throw 'Donation build report'
                }
                $sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
                if ([IO.File]::ReadAllText($sums).Trim() -cne "$sha  $([IO.Path]::GetFileName($zip))" -or
                    @(Get-ChildItem -LiteralPath (Split-Path $zip) -Force).Count -ne 2) { throw 'Release output or SHA256' }
                $archive = [IO.Compression.ZipFile]::OpenRead($zip)
                try {
                    $names = @($archive.Entries.FullName)
                    $expected = @('LICENSE','README.md','Start.bat','CHANGELOG.md','docs/Myths.md','docs/Windows10.md',
                        'docs/screenshot.png','config/donate.example.json','config/supporters.example.json','config/app.json','config/apps.json','config/ooshutup10-claude.cfg')
                    $expected += @($runtime | ForEach-Object { 'app/' + $_.Name })
                    $expected += @($langRuntime | ForEach-Object { 'app/lang/' + $_.Name })
                    if ($include) { $expected += 'config/donate.json' }
                    if (Compare-Object $expected $names -CaseSensitive) { throw 'Unexpected ZIP manifest' }
                    if ($include) {
                        $reader = [IO.StreamReader]::new($archive.GetEntry('config/donate.json').Open())
                        try { if ($reader.ReadToEnd() -cne "[$validLink]") { throw 'Unvalidated ZIP bytes' } }
                        finally { $reader.Dispose() }
                    }
                } finally { $archive.Dispose() }
            }
            'PASS release version, exact ZIP manifest, dist, SHA256, opt-in, invalid and mixed donations'

            # Replace only the modal call in a disposable launcher and fail before Lang.ps1.
            $entry = Join-Path $fixture 'app\Tweaker.ps1'
            $call = "[void][Windows.MessageBox]::Show(`$Message, 'Win11 Tweaker', 'OK', 'Error')"
            $source = [IO.File]::ReadAllText($entry)
            if (-not $source.Contains($call)) { throw 'Missing startup MessageBox' }
            [IO.File]::WriteAllText($entry,$source.Replace($call,'Write-Output "MOCK-BOX $Message"'),[Text.Encoding]::UTF8)
            [IO.File]::WriteAllText((Join-Path $fixture 'app\Core.ps1'),"throw 'fixture-core-failed'",[Text.Encoding]::UTF8)
            foreach ($cli in $false,$true) {
                $flags = @()
                if ($cli) { $flags += '-Status' }
                $ErrorActionPreference = 'Continue'
                $output = (& "$PSHOME\powershell.exe" -NoProfile -NonInteractive -STA -File $entry @flags 2>&1) -join ' '
                $code = $LASTEXITCODE
                $ErrorActionPreference = 'Stop'
                if ($code -ne 1 -or $output -notmatch 'fixture-core-failed' -or
                    ($cli -and $output -match 'MOCK-BOX') -or
                    (-not $cli -and $output -notmatch 'MOCK-BOX .*LanguageMode: \w+')) { throw "Startup fixture CLI=$cli exit=$code $output" }
            }
            'PASS Core throw before Lang, GUI MessageBox mock with LanguageMode and CLI error exit 1'
        }
        $script:TwRoot = $base
        Write-TwJson (Join-Path $base 'config\settings.json') @{ language='en'; checkUpdates='true'; retentionDays=-1 }
        Initialize-TwSettings -DeferVolumes
        if ($script:TwSettings.checkUpdates -or $script:TwSettings.retentionDays) { throw 'Opt-in defaults' }
        & {
            $SelfTest = $false
            $ui = @{ BtnSupport = @{ Visibility='Visible' } }
            $calls = @{ Shown=0 }
            function New-TwSupportWindow($Methods) {
                if (-not $Methods.Count) { throw 'Dialog without methods' }
                $dialog = [pscustomobject]@{}
                $dialog | Add-Member ScriptMethod ShowDialog { $calls.Shown++ }
                return $dialog
            }
            $result = @{ Success=$true; Applied=1; Request=@{ Kind='Apply' } }
            $donatePath = Join-Path $base 'config\donate.json'
            $example = [IO.File]::ReadAllText((Join-Path $root 'config\donate.example.json'))
            foreach ($raw in $null, '', '[]', '{}', 'broken', $example) {
                if ($null -ne $raw) { [IO.File]::WriteAllText($donatePath,$raw) }
                $ui.BtnSupport.Visibility = 'Visible'
                Show-TwSupportReminder $result
                Show-TwSupport
                if ($calls.Shown -or $script:TwSettings.supportShownCount -or $ui.BtnSupport.Visibility -ne 'Collapsed') {
                    throw 'Missing, empty or invalid config displayed support'
                }
            }
            $number = '4' + ('1' * 15)
            $phone = '+7' + ('0' * 10)
            $masked = Format-TwMaskedNumber $number
            if ($masked -cne '•••• 1111' -or (Format-TwMaskedNumber $phone) -cne '•••• 0000' -or
                (Test-TwCardNumber ('0' * 16)) -or (Test-TwCardNumber ('1' * 15))) { throw 'Mask or number length' }
            foreach ($badUrl in 'http://example.org','file:///test','javascript:void(0)','https://','https://user@example.org',
                'https://example.org\invalid','https://example.org bad','//example.org') {
                if (Test-TwHttpsUrl $badUrl) { throw 'Invalid link' }
            }
            $target = 'https://example.org/support'
            Write-TwJson $donatePath @(
                @{ type='card'; bank='Test'; value=($number -replace '(.{4})(?=.)','$1 ') },
                @{ type='phone'; bank='Test'; value=$phone },
                @{ type='link'; title='Example'; url=$target },
                @{ type='card'; bank='Test'; value=('1' * 16) },
                @{ type='phone'; bank='Test'; value=('+1' + ('0' * 10)) },
                @{ type='phone'; bank='Test'; value=($phone + '1') },
                @{ type='phone'; bank='Test'; value=($phone.Substring(1)) },
                @{ type='link'; title='Bad'; url='http://example.org' }
            )
            $methods = @(Get-TwDonationMethods)
            if ($methods.Count -ne 3 -or $methods[0].Number -cne $number -or $methods[1].Number -cne $phone -or
                $methods[2].Url -cne $target) { throw 'Donation method validation' }
            foreach ($kind in 'Revert','RevertAll','Snapshot','Preview') {
                Show-TwSupportReminder @{ Success=$true; Applied=1; Request=@{Kind=$kind} }
            }
            Show-TwSupportReminder @{ Success=$false; Applied=1; Request=@{Kind='Apply'} }
            Show-TwSupportReminder @{ Success=$true; Applied=0; Request=@{Kind='Apply'} }
            $SelfTest = $true
            Show-TwSupportReminder $result
            $SelfTest = $false
            if ($calls.Shown) { throw 'Unexpected automatic support dialog' }
            foreach ($kind in 'Apply','Preset','Recommended','Drift') {
                if (-not (Test-TwSupportDue @{ Success=$true; Applied=1; Request=@{Kind=$kind} })) { throw "First reminder $kind" }
            }
            $script:TwSettings.language = 'kk'
            Show-TwSupportReminder $result
            Show-TwSupportReminder $result
            Initialize-TwSettings -DeferVolumes
            if ($script:TwSettings.language -ne 'kk' -or $calls.Shown -ne 1 -or $script:TwSettings.supportShownCount -ne 1) {
                throw 'First application and saved language'
            }
            $first = [datetime]::ParseExact($script:TwSettings.supportLastUtc,'o',[Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::RoundtripKind)
            if ((Test-TwSupportDue $result $first.AddDays(30).AddTicks(-1)) -or -not (Test-TwSupportDue $result $first.AddDays(30))) {
                throw '30-day boundary'
            }
            Set-TwSupportReminders $false
            Initialize-TwSettings -DeferVolumes
            if ($script:TwSettings.supportReminders -or (Test-TwSupportDue $result $first.AddDays(90))) { throw 'Do not show again' }
            Show-TwSupport
            if ($calls.Shown -ne 2 -or $script:TwSettings.supportShownCount -ne 1) { throw 'Manual support affected quota' }
            Set-TwSupportReminders $true
            foreach ($i in 1..3) {
                $script:TwSettings.supportLastUtc = [datetime]::UtcNow.AddDays(-31).ToString('o')
                Show-TwSupportReminder $result
            }
            Initialize-TwSettings -DeferVolumes
            if ($calls.Shown -ne 4 -or $script:TwSettings.supportShownCount -ne 3 -or (Test-TwSupportDue $result $first.AddDays(365))) {
                throw 'Reminder cap'
            }
            if ([IO.File]::ReadAllText($script:TwSettingsFile).Contains($number)) { throw 'Persisted payment details' }
            $script:TwSettings.language = 'en'
        }
        'PASS no donation config, Luhn, phone, HTTPS, masking, GUI success only, 30 days, max three, manual, opt-out and KK persistence'
        & {
            # Exercise the click events without calling the system browser or clipboard.
            $win = [Windows.Window]::new()
            $win.Resources = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
            $ui = @{ PageTitle=@{}; PageHint=@{}; ContentHost=[Windows.Controls.StackPanel]::new() }
            $script:Bc = [Windows.Media.BrushConverter]::new(); $script:Brushes = @{}
            $guiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null)
            $helpers = 'Get-TwBrush','New-TwButton','New-TwRow','New-TwTextBlock','New-TwThickness','New-TwCard','Add-TwContent','Add-TwHeader'
            foreach ($fn in $guiAst.FindAll({
                param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $helpers
            },$true)) { . ([scriptblock]::Create($fn.Extent.Text)) }
            $events = @{ Opened=0; Copied='' }
            function Start-TwFixtureBrowser($FilePath) { $events.Opened++; $events.Url=$FilePath }
            function Copy-TwSupportNumber($Number) { $events.Copied = $Number }
            Set-Alias -Name Start-Process -Value Start-TwFixtureBrowser -Scope Local
            $config = Join-Path $base 'config\app.json'
            Write-TwJson $config @{owner='example';repo='test'}
            Show-TwAbout
            $links = $ui.ContentHost.Children[0].Children
            if ($events.Opened -or $links[0].Tag -ne 'https://github.com/example/test' -or
                $links[1].Tag -ne 'https://github.com/example/test/issues') { throw 'About destination' }
            $click = [Windows.Controls.Button]::ClickEvent
            $links[1].RaiseEvent([Windows.RoutedEventArgs]::new($click))
            if ($events.Opened -ne 1 -or $events.Url -ne $links[1].Tag) { throw 'Explicit navigation' }
            $dialog = New-TwSupportWindow @(Get-TwDonationMethods)
            $body = $dialog.Content.Children[2].Content
            $row = $body.Children[0].Child.Children[1]
            if ($events.Copied -or $events.Opened -ne 1) { throw 'Support side effects' }
            $row.Children[2].RaiseEvent([Windows.RoutedEventArgs]::new($click))
            if ($events.Copied -cne ('4' + ('1' * 15)) -or $row.Children[0].Text -cne '•••• 1111') { throw 'Masked copy' }
            $body.Children[2].RaiseEvent([Windows.RoutedEventArgs]::new($click))
            if ($events.Opened -ne 2 -or $events.Url -ne 'https://example.org/support') { throw 'Donation link' }
            $never = $dialog.Content.Children[1].Children[1]
            $never.IsChecked = $true
            $never.RaiseEvent([Windows.RoutedEventArgs]::new($click))
            Initialize-TwSettings -DeferVolumes
            if ($script:TwSettings.supportReminders) { throw 'Do not show again checkbox' }
            $script:TwSettings.language = 'en'
            $dialog.Close(); $win.Close()
        }
        'PASS About links, explicit HTTPS click, masked copy and persisted checkbox (WPF with mocks)'
        $script:TwSettings.customTweaks = @('sec.fileext','perf.menudelay')
        $profilePath = Join-Path $base 'profile.w11t.json'
        Export-TwProfile $profilePath @('custom','privacy')
        $profile = Import-TwProfile $profilePath
        if ($profile.mode -ne 'custom' -or $profile.addons[0] -ne 'privacy' -or $profile.tweaks.Count -ne 2) { throw 'Profile round trip' }
        Export-TwProfile $profilePath @('safe')
        $safeProfile = Import-TwProfile $profilePath
        if ($safeProfile.mode -ne 'safe' -or -not $safeProfile.tweaks.Count) { throw 'Named mode round trip' }
        foreach ($item in 'sec.defender','sec.cloud','app.junk','game.powerthrottle','game.vrropt','game.mpo','exp.downloadsgroup','missing') {
            $profile.tweaks = @($item); Write-TwJson $profilePath $profile
            Assert-TwRejected { Import-TwProfile $profilePath } "forbidden $item"
        }
        foreach ($badProfile in @(
            '{"schema":1,"mode":"custom","addons":[],"tweaks":"sec.fileext"}',
            '{"schema":2,"mode":"custom","addons":[],"tweaks":["sec.fileext"]}',
            '{"schema":1,"mode":"custom","addons":[],"tweaks":["sec.fileext","sec.fileext"]}',
            '{"schema":1,"mode":"custom","addons":[],"tweaks":["sec.fileext"],"Apply":"test"}',
            '{"schema":1,"mode":"safe","addons":[],"tweaks":["sec.fileext"]}',
            '{"schema":1,"mode":"custom","addons":[],"tweaks":[{"Id":"sec.fileext"}]}',
            '{"schema":1,"mode":"custom","mode":"safe","addons":[],"tweaks":[]}',
            '{"schema":1,"mode":"unknown","addons":[],"tweaks":["sec.fileext"]}',
            '{"schema":1,"mode":"laptop","addons":["esports"],"tweaks":["sec.fileext"]}'
        )) {
            [IO.File]::WriteAllText($profilePath,$badProfile)
            Assert-TwRejected { Import-TwProfile $profilePath } 'profile schema'
        }
        $profile.tweaks = @('sec.fileext'); Write-TwJson $profilePath $profile
        $tampered = $valid.Clone(); $tampered.Reg = @(@{ P='HKLM:\Software\Policies\Microsoft\Windows\WindowsUpdate'; N='DeferQualityUpdates' })
        $script:TwCatalog = @($savedCatalog | Where-Object { $_.Id -ne $tampered.Id }) + @($tampered)
        Assert-TwRejected { Import-TwProfile $profilePath } 'modified local catalog'
        $script:TwCatalog = $savedCatalog
        'PASS profile round trips, schema, duplicates, forbidden IDs, modes and modified catalog'

        & {
            [void][IO.Directory]::CreateDirectory($script:TwHistoryDir)
            $previous = $script:TwBackupDir
            $warn = [Collections.Generic.List[string]]::new()
            function Write-TwLog($Message,$Level) { if ($Level -eq 'WARN') { $warn.Add($Message) } }
            function New-TwRestorePoint { $true }
            function Test-TwRegKey { $false }
            function Get-TwRegValue { 0 }
            function Get-TwTweakState { 'Off' }
            function Get-TwAppxNames { 'fixture' }
            function Get-TwFixturePower { 'fixture' }
            Set-Alias -Name powercfg.exe -Value Get-TwFixturePower -Scope Local
            try {
                $script:TwBackupDir = Join-Path $base 'batch'
                $one = @($script:TwCatalog | Where-Object { $_.Id -eq 'sec.fileext' })
                foreach ($bad in 'garbage','{','{}','{"Ids":"sec.fileext"}','{"Ids":["sec.fileext",0]}','[{"Ids":["sec.fileext"]}]') {
                    [IO.File]::WriteAllText($script:TwAppliedFile,$bad)
                    $warn.Clear()
                    if (@(Get-TwDrift @{ 'sec.fileext'='Off' }).Count -or
                        $warn -notcontains ((Get-TwText 'drift.invalid') -f 'applied.json')) { throw 'Invalid drift list' }
                    Protect-TwBatch $one
                }
                $snapshots = @(Get-ChildItem -LiteralPath $script:TwBackupDir -File -Filter snapshot.json -Recurse)
                if ($snapshots.Count -ne 6) { throw 'Broken drift file blocked backups' }
                foreach ($file in $snapshots) {
                    if (([IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json).Applied.Count) { throw 'Corrupt IDs leaked' }
                }
            } finally { $script:TwBackupDir = $previous }
        }
        'PASS damaged applied.json warns, empty drift and six batch snapshots'
        Write-TwJson $script:TwAppliedFile @{ Ids=@() }
        Update-TwApplied @('sec.fileext','perf.menudelay','game.mode') $true
        $map = @{ 'sec.fileext'='Partial'; 'perf.menudelay'='Off'; 'game.mode'='NA'; 'game.mpo'='Off' }
        $changed = @(Get-TwDrift $map)
        if ($changed.Count -ne 2 -or 'perf.menudelay' -notin $changed -or 'sec.fileext' -notin $changed) { throw 'Drift filter' }
        Update-TwApplied @('perf.menudelay') $false
        $map['sec.fileext'] = 'On'
        if (@(Get-TwDrift $map).Count) { throw 'Reverted ID is still tracked' }
        & {
            function Test-TwAvailable { $true }
            function Test-TwAppxPresent { $true }
            $t = $catById['app.junk']
            Write-TwJson (Join-Path $script:TwBackupDir ($t.Id + '.json')) @($t.Appx[0])
            if ((Get-TwTweakState $t) -ne 'Off') { throw 'Reinstalled package masked by record' }
            $driftOps = @(Get-TwOperations @{ Kind='Drift'; Ids=@($t.Id) })
            if ($driftOps[0].Rows.Count -ne 1 -or $driftOps[0].Rows[0].Path -ne $t.Appx[0]) { throw 'Drift proposed untracked Appx' }
        }
        $spec = Get-TwDriftTaskSpec
        if ($spec.Arguments -notmatch ' -DriftCheck -NotifyDrift$' -or $spec.Arguments -match '-Apply|-Preset|-Revert' -or
            $spec.Subscription -notmatch 'EventID=19' -or $spec.Subscription -notmatch 'WindowsUpdateClient') { throw 'Event task' }
        & {
            $calls = @{ Added=0; Updated=0; Removed=0; Task=$null }
            $fake = [pscustomobject]@{}
            $fake | Add-Member ScriptMethod Connect {}
            $fake | Add-Member ScriptMethod GetFolder { param($name) $this }
            $fake | Add-Member ScriptMethod GetTasks { param($flags) $calls.Task }
            $fake | Add-Member ScriptMethod NewTask {
                param($flags)
                $items = [pscustomobject]@{ Count=1; Action=@{} }
                $items | Add-Member ScriptMethod Create { param($kind) $this.Action }
                $items | Add-Member ScriptMethod Item { param($index) $this.Action }
                @{ RegistrationInfo=@{}; Settings=@{}; Principal=@{}; Triggers=$items; Actions=$items }
            }
            $fake | Add-Member ScriptMethod RegisterTaskDefinition {
                param($name,$definition,$flags,$sid,$pass,$logon)
                if ($definition.Principal.RunLevel -ne 0 -or $logon -ne 3 -or $pass -or $name -ne $spec.Name -or
                    $definition.RegistrationInfo.Source -cne 'Win11Tweaker.Drift') { throw 'Unexpected task permissions' }
                if ($flags -eq 2 -and -not $calls.Task) { $calls.Added++ }
                elseif ($flags -eq 4 -and $calls.Task) { $calls.Updated++ }
                else { throw 'Unexpected registration flags' }
                $calls.Task = @{ Name=$name; Definition=$definition; Enabled=$true }
            }
            $fake | Add-Member ScriptMethod DeleteTask { param($name,$flags) $calls.Removed++; $calls.Task=$null }
            function New-TwScheduler { $fake }
            Set-TwDriftTask $true; Set-TwDriftTask $true
            $calls.Task.Definition.Actions.Action.Arguments = 'old-path'
            if (-not (Test-TwDriftTask)) { throw 'Moved task ownership' }
            Set-TwDriftTask $false
            if ($calls.Added -ne 1 -or $calls.Removed -ne 1 -or (Test-TwDriftTask)) { throw 'Task opt-in toggle' }
            Set-TwDriftTask $true
            $calls.Task.Definition.Actions.Action.Path = 'old-path'
            $calls.Task.Definition.Actions.Action.Arguments = 'old-path'
            Set-TwDriftTask $true
            $action = $calls.Task.Definition.Actions.Action
            if ($calls.Updated -ne 1 -or $action.Path -ne $spec.Program -or $action.Arguments -ne $spec.Arguments) { throw 'Moved task action' }
            $calls.Task.Definition.RegistrationInfo.Source = 'foreign'
            Assert-TwRejected { Set-TwDriftTask $true } 'foreign update'
            Assert-TwRejected { Set-TwDriftTask $false } 'foreign delete'
            if ($calls.Removed -ne 1 -or $calls.Updated -ne 1) { throw 'Foreign task changed' }
        }
        'PASS applied IDs, partial drift, NA, reinstalled Appx, event 19 and mock scheduler create/relocate/delete, foreign protected'

        & {
            function Get-TwFixtureEvent {
                $obj = [pscustomobject]@{}
                $obj | Add-Member ScriptMethod ToXml { '<Event><EventData><Data Name="Ignored">123</Data><Data Name="BootTime">9876</Data></EventData></Event>' }
                $obj
            }
            function Get-TwFixtureOs { [pscustomobject]@{ TotalVisibleMemorySize=8192L; FreePhysicalMemory=1024L } }
            function Get-TwFixtureProcesses { 'one'; 'two' }
            function Get-TwFixtureServices { [pscustomobject]@{Status='Running'}; [pscustomobject]@{Status='Stopped'} }
            function Get-TwStartupItems { [pscustomobject]@{Enabled=$true}; [pscustomobject]@{Enabled=$false} }
            Set-Alias -Name Get-WinEvent -Value Get-TwFixtureEvent -Scope Local
            Set-Alias -Name Get-CimInstance -Value Get-TwFixtureOs -Scope Local
            Set-Alias -Name Get-Process -Value Get-TwFixtureProcesses -Scope Local
            Set-Alias -Name Get-Service -Value Get-TwFixtureServices -Scope Local
            $tmp = Join-Path $base 'metric-temp'
            [void][IO.Directory]::CreateDirectory($tmp)
            [IO.File]::WriteAllText((Join-Path $tmp 'sentinel.txt'),'sample')
            if ((Get-TwTempBytes $tmp) -ne 6) { throw 'Temp bytes' }
            $oldTemp = $env:TEMP
            try { $env:TEMP = $tmp; $measurement = Get-TwMetrics } finally { $env:TEMP = $oldTemp }
            if ($measurement.BootMs -ne 9876 -or $measurement.RamBytes -ne 7MB -or $measurement.Processes -ne 2 -or
                $measurement.RunningServices -ne 1 -or $measurement.Startup -ne 1 -or $measurement.TempBytes -ne 6) { throw 'Metrics mismatch' }
            if (-not (Test-TwRecentUpdate)) { throw 'Update evidence' }
            Save-TwMetrics $measurement
            $saved = @(Get-TwMetricHistory)
            if ($saved.Count -ne 1 -or $saved[0].BootMs -ne 9876) { throw 'Metrics persistence' }
            function Get-TwFixtureEvent { throw 'Unavailable' }
            if ($null -ne (Get-TwBootMs) -or (Test-TwRecentUpdate)) { throw 'Unavailable event' }
            $measurement.BootMs = $null; $measurement.Processes = 3
            foreach ($loc in 'ru','kk','en') {
                $script:TwSettings.language=$loc
                $md = ConvertTo-TwMetricsMarkdown $saved[0] $measurement
                if (@(Compare-TwMetrics $saved[0] $measurement).Count -ne 6 -or -not $md.Contains((Get-TwText 'metrics.share')) -or
                    -not $md.Contains((Get-TwText 'state.na')) -or $md.Contains($tmp) -or $md -notlike '*| 2 | 3 |*') { throw 'Metric export' }
            }
        }
        'PASS metrics six fields, boot event, unavailable data, Temp, JSON history and RU/KK/EN Markdown'

        & {
            $calls = @{ Count=0; Fail=$false }
            function Invoke-TwFixtureRequest {
                param($Uri,$Method,[switch]$UseBasicParsing,$MaximumRedirection,$TimeoutSec,$UserAgent,$Headers,$ErrorAction)
                $calls.Count++
                if ($Uri -cne 'https://api.github.com/repos/example/test/releases/latest' -or $Method -ne 'Get' -or
                    $MaximumRedirection -ne 0 -or -not $UseBasicParsing -or $TimeoutSec -gt 15) { throw 'Bad request' }
                if ($calls.Fail) { throw 'Simulated offline' }
                [pscustomobject]@{tag_name='v10.10.2'; html_url='https://invalid.example/ignore'}
            }
            Set-Alias -Name Invoke-RestMethod -Value Invoke-TwFixtureRequest -Scope Local
            function Write-TwLog {}
            $config = Join-Path $base 'config\app.json'
            Write-TwJson $config @{owner='example';repo='test'}
            $null = Invoke-TwUpdateCheck
            if ($calls.Count) { throw 'Network without consent' }
            $script:TwSettings.checkUpdates = $true
            foreach ($owner in '<owner>','bad/path','bad@host','..') {
                Write-TwJson $config @{owner=$owner;repo='test'}
                $null = Invoke-TwUpdateCheck
            }
            if ($calls.Count) { throw 'Invalid endpoint' }
            Write-TwJson $config @{owner='example';repo='test'}
            $release = Invoke-TwUpdateCheck; $cached = Invoke-TwUpdateCheck
            if ($calls.Count -ne 1 -or $release.Url -ne 'https://github.com/example/test/releases/tag/v10.10.2' -or
                $cached.Url -ne $release.Url) { throw 'Release cache or URL' }
            foreach ($tag in "v$script:TwVersion","v$script:TwVersion.0",'v0.9.0','v1.4.0-beta',"v$script:TwVersion/../../x",'https://invalid.example') {
                if (Get-TwReleaseInfo 'example/test' $tag) { throw 'Unsafe release link' }
            }
            Write-TwJson (Join-Path $script:TwHistoryDir 'github-check.json') @{ Repo='example/test'; UtcTicks=[datetime]::UtcNow.AddDays(-8).Ticks }
            $calls.Fail = $true
            $null = Invoke-TwUpdateCheck; $null = Invoke-TwUpdateCheck
            if ($calls.Count -ne 2) { throw '7-day retry interval' }
        }
        'PASS GitHub mock only, opt-in, placeholder, endpoint, versions, link, 7-day cooldown and offline failure'

        & {
            function Get-TwRegValue { '237' }
            function Get-TwSvcStart { 'Automatic' }
            function Get-TwTaskState { 'Ready' }
            function Test-TwAvailable { $true }
            function Get-TwTweakState { 'Off' }
            function Write-TwLog {}
            $regItem = $catById['perf.menudelay']
            $svcItem = $catById['svc.diagtrack']
            $taskItem = $savedCatalog | Where-Object { $_.Task.Count -ge 2 } | Select-Object -First 1
            $script:TwCatalog = @($regItem,$svcItem,$taskItem,$catById['sec.defender'])
            $states = @{ 'perf.menudelay'='Off'; 'svc.diagtrack'='Partial'; 'sec.defender'='Off' }
            $states[$taskItem.Id] = 'Partial'
            $taskStates = @{}; $taskStates[$taskItem.Task[0]]='Disabled'; $taskStates[$taskItem.Task[1]]='Ready'
            $script:TwSettings.activePreset = 'gaming'; $script:TwSettings.addonPresets=@('privacy')
            foreach ($stamp in '2000-01-01_00-00-00-001','2001-01-01_00-00-00-001','2002-01-01_00-00-00-001','2003-01-01_00-00-00-001') {
                $dir = Join-Path $script:TwBackupDir $stamp
                [void][IO.Directory]::CreateDirectory($dir)
                Write-TwJson (Join-Path $dir 'tweaks.json') $states
                Write-TwJson (Join-Path $dir 'services.json') @{ DiagTrack='Manual'; dmwappushservice='Automatic' }
                Write-TwJson (Join-Path $dir 'tasks.json') $taskStates
                if ($stamp -notlike '2001-*') { Write-TwSnapshot $dir $script:TwCatalog $states }
                if ($stamp -like '2000-*') { [IO.File]::WriteAllText((Join-Path $dir 'private.txt'),'keep') }
            }
            function Get-TwRegValue { '20' }
            $history = @(Get-TwBackupHistory)
            if ($history.Count -ne 4 -or $history[0].Modes[0] -ne 'gaming' -or -not $history[2].Legacy) { throw 'History index' }
            $ops = @(Get-TwRestoreOperations $history[0].Name)
            $rows = @(Get-TwPlanRows $ops)
            if ($rows.Count -ne 3 -or '237' -notin $rows.After -or 'Manual' -notin $rows.After -or
                'Disabled' -notin $rows.After -or 'sec.defender' -in $rows.Id) { throw "Restore plan $($rows.Type) $($rows.After)" }
            $legacy = @(Get-TwPlanRows @(Get-TwRestoreOperations $history[2].Name))
            if ('Manual' -notin $legacy.After) { throw 'Legacy backup' }
            Assert-TwRejected { Get-TwRestoreOperations '..\outside' } 'path traversal'
            $file = Join-Path $dir 'snapshot.json'
            $json = Read-TwSnapshotFile $dir 'snapshot.json'
            $json.Registry = @{ 'perf.menudelay|HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate|DeferQualityUpdates'=1 }
            Write-TwJson $file $json
            if ('Reg' -in @(Get-TwPlanRows @(Get-TwRestoreOperations $history[0].Name)).Type) { throw 'Untrusted snapshot path' }
            Remove-TwExpiredBackups 0
            if (@(Get-TwBackupHistory).Count -ne 4) { throw 'Default retention removed files' }
            [IO.File]::WriteAllText((Join-Path $history[2].Directory 'appx.txt'),'fixture')
            [IO.File]::WriteAllText((Join-Path $history[2].Directory 'power.txt'),'fixture')
            Remove-TwExpiredBackups 7
            $kept = @(Get-TwBackupHistory)
            if ($kept.Count -ne 2 -or $history[0].Name -notin $kept.Name -or $history[3].Name -notin $kept.Name) { throw 'History retention' }
        }
        'PASS backup modes, exact Reg/Svc/Task plan, legacy, Guard, traversal, retention and newest/foreign file safety'
    } finally {
        $script:TwRoot=$savedRoot; $script:TwSettings=$savedSettings; $script:TwCache=$savedCache; $script:TwCatalog=$savedCatalog
        Set-TwDataPaths $root
        try {
            $resolved = [IO.Path]::GetFullPath($base)
            if ([IO.Path]::GetDirectoryName($resolved) -ne $PSScriptRoot -or
                [IO.Path]::GetFileName($resolved) -notmatch '^tw-features-[a-f0-9]{32}$' -or
                -not (Test-TwPlainFolder $resolved)) { throw 'Unsafe feature fixture teardown' }
            $null = Get-TwTreeStats $resolved
            Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
        } catch { Write-Warning $_.Exception.Message; throw }
    }
}

# Stage 7: Basic/Advanced levels, plain-language what/affects, cleanup summary, smooth wheel scroll, top bar, and -Screenshot isolation.
& {
    $ErrorActionPreference = 'Stop'
    $savedLang = $script:TwSettings.language
    $savedExp = $script:TwSettings.experience
    try {
        # 1. Level on all 127 tweaks + A2 rules + negative Test-TwCatalog checks
        if ($script:TwCatalog.Count -ne 127) { throw "Expected 127 tweaks, got $($script:TwCatalog.Count)" }
        $basicTweaks = @($script:TwCatalog | Where-Object { $_.Level -eq 'Basic' })
        $advTweaks = @($script:TwCatalog | Where-Object { $_.Level -eq 'Advanced' })
        if (($basicTweaks.Count + $advTweaks.Count) -ne 127 -or $basicTweaks.Count -lt 10) { throw 'Invalid Level split' }
        foreach ($t in $basicTweaks) {
            if ($t.Risk -cne 'Safe' -or $t.Appx -or $t.ConfirmOnly -or $t.NoPreset) {
                throw "A2 violation on Basic tweak $($t.Id)"
            }
        }
        $badMissing = $basicTweaks[0].Clone(); $badMissing.Remove('Level')
        if (-not @(Test-TwCatalog @($badMissing)).Count) { throw 'Test-TwCatalog accepted missing Level' }
        $badCaution = ($script:TwCatalog | Where-Object { $_.Risk -eq 'Caution' } | Select-Object -First 1).Clone()
        $badCaution.Level = 'Basic'
        if (-not @(Test-TwCatalog @($badCaution)).Count) { throw 'Test-TwCatalog accepted Basic on Caution tweak' }
        $badExplorer = ($script:TwCatalog | Where-Object { $_.Risk -eq 'Explorer' } | Select-Object -First 1).Clone()
        $badExplorer.Level = 'Basic'
        if (-not @(Test-TwCatalog @($badExplorer)).Count) { throw 'Test-TwCatalog accepted Basic on Explorer tweak' }

        # 2. what/affects across all languages for 127 tweaks + 12 cleanup + 12 repair (<=160 chars, no { placeholders)
        foreach ($loc in @((Get-TwLanguages).Code)) {
            $script:TwSettings.language = $loc
            foreach ($t in $script:TwCatalog) {
                foreach ($sfx in 'what', 'affects') {
                    $val = Get-TwText ($t.Id + '.' + $sfx)
                    if ([string]::IsNullOrWhiteSpace($val) -or $val.Length -gt 160 -or $val -match '[\r\n\{]') {
                        throw "Invalid $loc $($t.Id).$sfx (len=$($val.Length))"
                    }
                }
            }
            foreach ($c in $script:TwCleanup) {
                foreach ($sfx in 'what', 'affects') {
                    $val = Get-TwText ('clean.' + $c.Id + '.' + $sfx)
                    if ([string]::IsNullOrWhiteSpace($val) -or $val.Length -gt 160 -or $val -match '[\r\n\{]') {
                        throw "Invalid $loc clean.$($c.Id).$sfx (len=$($val.Length))"
                    }
                }
            }
            foreach ($r in $script:TwRepairs) {
                foreach ($sfx in 'what', 'affects') {
                    $val = Get-TwText ($r.Id + '.' + $sfx)
                    if ([string]::IsNullOrWhiteSpace($val) -or $val.Length -gt 160 -or $val -match '[\r\n\{]') {
                        throw "Invalid $loc $($r.Id).$sfx (len=$($val.Length))"
                    }
                }
            }
        }
        $script:TwSettings.language = 'en'

        # 3. Basic recommendations subset of Basic + Select-TwTweaks Basic filter
        $basicRec = @($script:TwCatalog | Where-Object { $_.Rec -and $_.Level -eq 'Basic' })
        if (-not $basicRec.Count -or @($basicRec | Where-Object { $_.Level -ne 'Basic' }).Count) { throw 'Basic recommendations violated' }
        $selectAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null).Find({
            param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Select-TwTweaks'
        }, $true)
        & {
            . ([scriptblock]::Create($selectAst.Extent.Text))
            function Get-TwItemState([string]$Id) { 'Off' }
            $onlyBasic = @(Select-TwTweaks -Items $script:TwCatalog -Level 'Basic')
            if ($onlyBasic.Count -ne $basicTweaks.Count -or @($onlyBasic | Where-Object { $_.Level -ne 'Basic' }).Count) {
                throw 'Select-TwTweaks leaked Advanced tweaks in Basic mode'
            }
        }

        # 4. Preset in basic skips Advanced tweaks with zero setter calls
        & {
            . (Join-Path $app 'Changes.ps1')
            $allOff = @{}
            foreach ($t in $script:TwCatalog) { $allOff[$t.Id] = 'Off' }
            $selBasic = Resolve-TwPresetSelection -PresetIds @('universal') -Catalog $script:TwCatalog -StateMap $allOff -Experience 'basic'
            if (-not $selBasic.Tweaks.Count -or -not $selBasic.SkippedAdvanced.Count) { throw 'Basic preset resolution' }
            if (@($selBasic.Tweaks | Where-Object { $_.Level -ne 'Basic' }).Count) { throw 'Basic preset included Advanced' }
            $advCalls = [Collections.Generic.List[string]]::new()
            $catById = @{}
            foreach ($t in $script:TwCatalog) { $catById[$t.Id] = $t }
            function Get-TwTweakState($t) { 'Off' }
            function Test-TwAvailable($t) { $true }
            function Get-TwRegValue($p, $n) { $script:D }
            function Get-TwSvcStart($n) { 'Automatic' }
            function Get-TwTaskState($k) { 'Ready' }
            function Protect-TwBatch {}
            function Invoke-TwTweakList([object[]]$Tweaks, [bool]$Enable) {
                foreach ($tw in $Tweaks) {
                    if ($tw.Level -ne 'Basic') { $advCalls.Add($tw.Id) }
                }
                [pscustomobject]@{ Completed = $Tweaks.Count; Failed = 0 }
            }
            # Even if an Advanced ID is forced into Request.Ids, Experience='basic' must filter it out
            $req = @{ Kind = 'Preset'; Ids = @($selBasic.TweakIds + @('ui.classicmenu', 'svc.diagtrack')); Batch = $true; Experience = 'basic' }
            $ops = @(Get-TwOperations $req)
            $rows = @(Get-TwPlanRows $ops)
            if (@($rows | Where-Object { $catById[$_.Id].Level -ne 'Basic' }).Count) { throw 'Basic preset plan contained Advanced row' }
            $res = Invoke-TwConfirmedPlan $req $rows
            if (-not $res.Success -or $advCalls.Count -ne 0) { throw "Advanced setters invoked in basic: $($advCalls -join ',')" }
        }

        # 5. Proportional wheel scroll handler: Delta 120 -> 48 px, Delta 15 -> 6 px
        & {
            . (Join-Path $app 'ToolsUI.ps1')
            $d120 = Get-TwWheelScrollDelta 120
            $d15 = Get-TwWheelScrollDelta 15
            if ([math]::Abs([math]::Abs($d120) - 48.0) -gt 0.01 -or [math]::Abs([math]::Abs($d15) - 6.0) -gt 0.01) {
                throw "Wheel delta math failed: d120=$d120 d15=$d15"
            }
            $mockSv = [pscustomobject]@{ ScrollableHeight = 500.0; VerticalOffset = 100.0; LastTarget = $null }
            $mockSv | Add-Member -MemberType ScriptMethod -Name ScrollToVerticalOffset -Value { param($v) $this.VerticalOffset = $v; $this.LastTarget = $v }
            $ev1 = [pscustomobject]@{ Delta = -120; Handled = $false }
            Invoke-TwSmoothWheelScroll $mockSv $ev1
            if (-not $ev1.Handled -or [math]::Abs($mockSv.VerticalOffset - 148.0) -gt 0.01) { throw "Scroll -120 failed: $($mockSv.VerticalOffset)" }
            $ev2 = [pscustomobject]@{ Delta = 15; Handled = $false }
            Invoke-TwSmoothWheelScroll $mockSv $ev2
            if (-not $ev2.Handled -or [math]::Abs($mockSv.VerticalOffset - 142.0) -gt 0.01) { throw "Scroll +15 failed: $($mockSv.VerticalOffset)" }
        }

        # 6. Cleanup summary arithmetic and Danger defaults
        & {
            $dangerIds = @('recycle', 'winold', 'shader', 'npm')
            foreach ($did in $dangerIds) {
                $item = $script:TwCleanup | Where-Object { $_.Id -eq $did } | Select-Object -First 1
                if (-not $item -or -not $item.Danger -or $item.Rec) { throw "Danger default violated for $did" }
            }
            $selMap = @{ temp = $true; chrome = $true; recycle = $false; dism = $true }
            $sizeMap = @{ temp = [int64]100MB; chrome = [int64]250MB; recycle = [int64]500MB; dism = [int64]-1 }
            $sum = Get-TwCleanupSummary $script:TwCleanup $selMap $sizeMap
            if ($sum.SelectedCount -ne 3 -or $sum.TotalBytes -ne [int64]350MB -or -not $sum.HasUnknown) {
                throw "Cleanup summary mismatch: count=$($sum.SelectedCount) bytes=$($sum.TotalBytes)"
            }
        }

        # 7. -Screenshot writes ONLY PNGs into target folder and leaves settings/logs/backups/history untouched
        $shotDir = Join-Path $PSScriptRoot ('tw-shots-' + [guid]::NewGuid().ToString('N'))
        $beforeShots = @{}
        foreach ($rel in 'config\settings.json', 'logs', 'backups', 'history') {
            $p = Join-Path $root $rel
            if (Test-Path -LiteralPath $p -PathType Leaf) { $beforeShots[$rel] = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
            elseif (Test-Path -LiteralPath $p -PathType Container) { $beforeShots[$rel] = @(Get-ChildItem -LiteralPath $p -Force | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Length)" }) -join '|' }
            else { $beforeShots[$rel] = '' }
        }
        try {
            $shotOut = & powershell.exe -NoProfile -STA -File (Join-Path $app 'Tweaker.ps1') -SelfTest -Screenshot $shotDir 2>&1
            if ($LASTEXITCODE -ne 0) { throw "Screenshot SelfTest failed: $($shotOut -join '; ')" }
            $allFiles = @(Get-ChildItem -LiteralPath $shotDir -Recurse -File)
            if ($allFiles.Count -lt 20) { throw "Too few screenshots: $($allFiles.Count)" }
            $nonPng = @($allFiles | Where-Object { $_.Extension -ine '.png' })
            if ($nonPng.Count) { throw "Non-PNG files written: $($nonPng.FullName -join ', ')" }
            foreach ($rel in 'config\settings.json', 'logs', 'backups', 'history') {
                $p = Join-Path $root $rel
                $after = if (Test-Path -LiteralPath $p -PathType Leaf) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
                         elseif (Test-Path -LiteralPath $p -PathType Container) { @(Get-ChildItem -LiteralPath $p -Force | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Length)" }) -join '|' }
                         else { '' }
                if ($after -cne $beforeShots[$rel]) { throw "Screenshot mode modified $rel" }
            }
        } finally {
            if (Test-Path -LiteralPath $shotDir) { Remove-Item -LiteralPath $shotDir -Recurse -Force -ErrorAction SilentlyContinue }
        }

        'PASS Stage 7: Level/A2 rules, 150x3 what/affects, basic filter/preset mock, wheel delta, cleanup summary, top bar, -Screenshot isolation'
    } finally {
        $script:TwSettings.language = $savedLang
        $script:TwSettings.experience = $savedExp
    }
}

# Stage 8: Pending draft, single apply, risk confirm, restart aggregator/banner, close prompt, static checks
& {
    $savedLang = $script:TwSettings.language
    $savedExp = $script:TwSettings.experience
    $savedHistDir = $script:TwHistoryDir
    $savedPendFile = $script:TwPendingRestartFile
    $tmpHist = Join-Path $PSScriptRoot ('tw-stage8-' + [guid]::NewGuid().ToString('N'))
    try {
        # 1. Static AST checks: Start-TwPreview excluded from Toggle/Preset/Recommended, kept for RevertAll/Snapshot/Drift/ProfileImport; no auto Restart-TwExplorer in Invoke-TwTweakList
        $guiPath = Join-Path $app 'Tweaker.ps1'
        $guiAst = [System.Management.Automation.Language.Parser]::ParseFile($guiPath, [ref]$null, [ref]$null)
        $toolsAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'ToolsUI.ps1'), [ref]$null, [ref]$null)
        $coreAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Core.ps1'), [ref]$null, [ref]$null)

        foreach ($fnName in 'Invoke-TwToggle', 'Invoke-TwPresetApply', 'Invoke-TwRecommendedPrompt') {
            $fn = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
            if (-not $fn) { throw "Missing function $fnName" }
            $previewCalls = @($fn.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Start-TwPreview' }, $true))
            if ($previewCalls.Count -ne 0) { throw "Start-TwPreview must not be called from $fnName" }
        }
        $backupFn = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-TwBackup' }, $true)
        $connectFn = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Connect-TwControls' }, $true)
        $profileFn = $toolsAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-TwProfileDialog' }, $true)
        if ($backupFn.Extent.Text -notmatch "Start-TwPreview.*RevertAll" -or $backupFn.Extent.Text -notmatch "Start-TwPreview.*Snapshot") {
            throw 'RevertAll and Snapshot must keep Start-TwPreview'
        }
        if ($connectFn.Extent.Text -notmatch "Start-TwPreview.*Drift") { throw 'Drift restore must keep Start-TwPreview' }
        if ($profileFn.Extent.Text -notmatch "Start-TwPreview") { throw 'Profile import must keep Start-TwPreview' }

        $tweakListFn = $coreAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TwTweakList' }, $true)
        $autoExpCalls = @($tweakListFn.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Restart-TwExplorer' }, $true))
        if ($autoExpCalls.Count -ne 0) { throw 'Invoke-TwTweakList must not call Restart-TwExplorer automatically' }

        $guiRaw = [IO.File]::ReadAllText($guiPath)
        if ($guiRaw -notmatch 'PendingRestart\s*=\s*\$pendingRestart') { throw 'Worker status must project PendingRestart' }

        # 2. Load GUI draft/apply/closing functions from Tweaker.ps1 AST in isolated scope with mocks
        & {
            . (Join-Path $app 'ToolsUI.ps1')
            foreach ($fnName in 'Get-TwPendingRestartNeed', 'Set-TwPendingChange', 'Clear-TwPending', 'Sync-TwPendingWithState',
                                'Update-TwApplyBar', 'Invoke-TwToggle', 'Invoke-TwApplyPending', 'Invoke-TwPresetApply',
                                'Invoke-TwRecommendedPrompt', 'Invoke-TwWindowClosing', 'Sync-TwCatalogLanguage') {
                $fn = $guiAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
                if (-not $fn) { throw "Missing $fnName for Stage 8 test" }
                . ([scriptblock]::Create($fn.Extent.Text))
            }

            $counts = @{ Setters = 0; Dialogs = 0; RiskDialogs = 0; Jobs = 0; Preview = 0; ApplyCalls = 0 }
            $logs = [Collections.Generic.List[string]]::new()
            $mockStates = @{
                'sec.fileext' = 'Off'
                'perf.menudelay' = 'On'
                'priv.telemetry' = 'Off'
                'svc.diagtrack' = 'Off'
                'app.junk' = 'Off'
                'perf.power' = 'Off'
                'game.powerthrottle' = 'Off'
            }
            $script:IsAdmin = $true
            $SelfTest = $false
            $MeasureStartup = $false
            $script:Job = $null
            $script:Pending = [ordered]@{}
            $script:PendingExe = $null
            $script:PendingMeta = $null
            $script:PendingExpanded = $false
            $script:CloseAfterApply = $false
            $script:TweakRowControls = @{}
            $script:TwSettings.powerThrottleExe = ''
            $script:TwSettings.experience = 'advanced'
            $script:TwSettings.language = 'ru'

            # Mock lightweight UI objects for ApplyBar visibility checks
            $script:ui = @{
                ApplyBar = [pscustomobject]@{ Visibility = 'Collapsed' }
                ApplyCountText = [pscustomobject]@{ Text = '' }
                ApplyHintText = [pscustomobject]@{ Text = ''; Foreground = $null; Visibility = 'Collapsed' }
                BtnApplyCancel = [pscustomobject]@{ Content = ''; IsEnabled = $true }
                BtnApplyCommit = [pscustomobject]@{ Content = ''; IsEnabled = $true }
                BtnApplyDetails = [pscustomobject]@{ Content = ''; IsEnabled = $true }
                ApplyDetailsWrap = [pscustomobject]@{ Visibility = 'Collapsed' }
                ApplyDetailsList = [pscustomobject]@{ Children = [Collections.ArrayList]::new() }
            }

            function Get-TwBrush([string]$Key) { $Key }
            function Get-TwItemState([string]$Id) { if ($mockStates.ContainsKey($Id)) { return $mockStates[$Id] }; return 'Off' }
            function Update-TwTweakRowVisual([string]$Id) {}
            function Write-TwLog([string]$Message, [string]$Level = 'INFO') { $logs.Add("$Level|$Message") }
            function Set-TwRegValue { $counts.Setters++; throw 'Setter called' }
            function Set-TwSvcStart { $counts.Setters++; throw 'Setter called' }
            function Set-TwTaskState { $counts.Setters++; throw 'Setter called' }
            function Set-TwAppRegistration { $counts.Setters++; throw 'Setter called' }
            function Show-TwMessage([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') { $counts.Dialogs++; return 'No' }
            function Start-TwPreview { $counts.Preview++; throw 'Preview must not be called' }
            function Save-TwPresetSettings {}
            function Show-TwPage([string]$Key) { Update-TwApplyBar }
            $riskDialogResult = @{ Value = $false }
            function New-TwRiskConfirmWindow([object[]]$RiskItems) {
                $counts.RiskDialogs++
                $d = [pscustomobject]@{ Items = $RiskItems }
                $d | Add-Member ScriptMethod ShowDialog { $riskDialogResult.Value }
                return $d
            }
            $lastJobVars = @{ Vars = $null; Code = '' }
            function Start-TwJob([string]$Title, [string]$Code, [hashtable]$Vars = @{}, [scriptblock]$OnDone = $null) {
                $counts.Jobs++
                $lastJobVars.Code = $Code
                $lastJobVars.Vars = $Vars
            }

            # 2a. 3 clicks on different toggles -> 0 setters, 0 dialogs, 3 pending entries
            Invoke-TwToggle ([pscustomobject]@{ Tag = 'sec.fileext'; IsChecked = $true })
            Invoke-TwToggle ([pscustomobject]@{ Tag = 'perf.menudelay'; IsChecked = $false })
            Invoke-TwToggle ([pscustomobject]@{ Tag = 'priv.telemetry'; IsChecked = $true })
            if ($counts.Setters -ne 0 -or $counts.Dialogs -ne 0 -or $counts.Jobs -ne 0 -or $counts.Preview -ne 0 -or $script:Pending.Count -ne 3) {
                throw "3 toggle clicks failed: setters=$($counts.Setters) dialogs=$($counts.Dialogs) pending=$($script:Pending.Count)"
            }
            if ($script:Pending['sec.fileext'] -ne 'On' -or $script:Pending['perf.menudelay'] -ne 'Off' -or $script:Pending['priv.telemetry'] -ne 'On') {
                throw 'Pending target states mismatch'
            }
            if ($ui.ApplyBar.Visibility -ne 'Visible') { throw 'ApplyBar not visible for admin with pending changes' }

            # 2b. Repeated click removes entry
            Invoke-TwToggle ([pscustomobject]@{ Tag = 'sec.fileext'; IsChecked = $false })
            if ($script:Pending.Count -ne 2 -or $script:Pending.Contains('sec.fileext')) {
                throw 'Repeated click did not remove pending entry'
            }

            # 2c. Draft survives Show-TwPage, language switch, basic/advanced switch, and Update-TwState (NA removed with log)
            Invoke-TwToggle ([pscustomobject]@{ Tag = 'svc.diagtrack'; IsChecked = $true })
            Show-TwPage 'overview'
            $script:TwSettings.language = 'en'
            Sync-TwCatalogLanguage
            $script:TwSettings.experience = 'basic'
            Update-TwApplyBar
            if ($script:Pending.Count -ne 3 -or -not $script:Pending.Contains('svc.diagtrack')) {
                throw 'Pending draft lost across page/language/experience switch'
            }
            $mockStates['priv.telemetry'] = 'NA'
            Sync-TwPendingWithState
            if ($script:Pending.Count -ne 2 -or $script:Pending.Contains('priv.telemetry')) {
                throw 'NA tweak was not removed by Sync-TwPendingWithState'
            }
            if (-not ($logs | Where-Object { $_ -like 'WARN|*' })) { throw 'NA tweak removal did not log warning' }

            # 2d. ApplyBar hidden for non-admin
            $script:IsAdmin = $false
            Update-TwApplyBar
            if ($ui.ApplyBar.Visibility -ne 'Collapsed') { throw 'ApplyBar visible for non-admin' }
            $script:IsAdmin = $true
            Update-TwApplyBar
            if ($ui.ApplyBar.Visibility -ne 'Visible') { throw 'ApplyBar did not reappear for admin' }

            # 2e. Safe Apply -> 0 risk dialogs, 1 Start-TwJob
            $counts.RiskDialogs = 0; $counts.Jobs = 0
            $started = Invoke-TwApplyPending
            if (-not $started -or $counts.RiskDialogs -ne 0 -or $counts.Jobs -ne 1) {
                throw "Safe apply failed: started=$started risk=$($counts.RiskDialogs) jobs=$($counts.Jobs)"
            }
            if ($lastJobVars.Vars.TwEnableIds -notcontains 'svc.diagtrack' -or $lastJobVars.Vars.TwDisableIds -notcontains 'perf.menudelay') {
                throw 'Apply job vars missing enable/disable IDs'
            }

            # 2f. Risky draft -> exactly 1 risk dialog; Cancel blocks job, Confirm starts 1 job
            Clear-TwPending
            $script:Pending['app.junk'] = 'On'
            $script:Pending['perf.power'] = 'On'
            $script:Pending['game.powerthrottle'] = 'On'
            $riskyItems = @(Get-TwPendingRiskItems $script:Pending $script:TwCatalog '')
            if ($riskyItems.Count -ne 3) { throw "Expected 3 risky items, got $($riskyItems.Count)" }
            $counts.RiskDialogs = 0; $counts.Jobs = 0
            $riskDialogResult.Value = $false
            $startedCancel = Invoke-TwApplyPending
            if ($startedCancel -or $counts.RiskDialogs -ne 1 -or $counts.Jobs -ne 0) {
                throw "Risk cancel failed: started=$startedCancel risk=$($counts.RiskDialogs) jobs=$($counts.Jobs)"
            }
            $counts.RiskDialogs = 0; $counts.Jobs = 0
            $riskDialogResult.Value = $true
            $startedOk = Invoke-TwApplyPending
            if (-not $startedOk -or $counts.RiskDialogs -ne 1 -or $counts.Jobs -ne 1) {
                throw "Risk confirm failed: started=$startedOk risk=$($counts.RiskDialogs) jobs=$($counts.Jobs)"
            }

            # 2g. Presets and Recommendations populate $script:Pending without preview or YesNo dialogs
            Clear-TwPending
            $mockStates['sec.fileext'] = 'Off'; $mockStates['priv.telemetry'] = 'Off'
            $counts.Dialogs = 0; $counts.Jobs = 0; $counts.Preview = 0
            $script:TwSettings.experience = 'basic'
            $safeSel = Resolve-TwPresetSelection -PresetIds @('safe') -Catalog $script:TwCatalog -StateMap $mockStates -Experience 'basic'
            $pOk = Invoke-TwPresetApply -PresetIds @('safe') -Selection $safeSel
            if (-not $pOk -or $script:Pending.Count -eq 0 -or $counts.Dialogs -ne 0 -or $counts.Jobs -ne 0 -or $counts.Preview -ne 0) {
                throw "Preset staging failed: ok=$pOk pending=$($script:Pending.Count) dialogs=$($counts.Dialogs)"
            }
            if (-not $script:PendingMeta -or $script:PendingMeta.HintKey -ne 'pending.checkHint') { throw 'Preset missing checkHint' }

            Clear-TwPending
            $counts.Dialogs = 0; $counts.Jobs = 0; $counts.Preview = 0
            Invoke-TwRecommendedPrompt ''
            if ($script:Pending.Count -eq 0 -or $counts.Dialogs -ne 0 -or $counts.Jobs -ne 0 -or $counts.Preview -ne 0) {
                throw "Recommended staging failed: pending=$($script:Pending.Count) dialogs=$($counts.Dialogs)"
            }

            # 2h. Window closing with non-empty pending asks once (Cancel / Discard / Apply)
            $unsavedChoice = @{ Value = 'Cancel'; Count = 0 }
            function New-TwUnsavedWindow([int]$Count) {
                $unsavedChoice.Count++
                $d = [pscustomobject]@{ Tag = @{ Result = $unsavedChoice.Value } }
                $d | Add-Member ScriptMethod ShowDialog { $true }
                return $d
            }
            $evCancel = [pscustomobject]@{ Cancel = $false }
            Invoke-TwWindowClosing $evCancel
            if (-not $evCancel.Cancel -or $unsavedChoice.Count -ne 1 -or $script:Pending.Count -eq 0) {
                throw 'Close Cancel failed'
            }
            $unsavedChoice.Value = 'Apply'; $unsavedChoice.Count = 0; $counts.Jobs = 0
            $evApply = [pscustomobject]@{ Cancel = $false }
            Invoke-TwWindowClosing $evApply
            if (-not $evApply.Cancel -or $unsavedChoice.Count -ne 1 -or -not $script:CloseAfterApply -or $counts.Jobs -ne 1) {
                throw 'Close Apply failed'
            }
            $script:CloseAfterApply = $false
            $unsavedChoice.Value = 'Discard'; $unsavedChoice.Count = 0
            $evDiscard = [pscustomobject]@{ Cancel = $false }
            Invoke-TwWindowClosing $evDiscard
            if ($evDiscard.Cancel -or $unsavedChoice.Count -ne 1 -or $script:Pending.Count -ne 0) {
                throw 'Close Discard failed'
            }
            $unsavedChoice.Count = 0
            $evEmpty = [pscustomobject]@{ Cancel = $false }
            Invoke-TwWindowClosing $evEmpty
            if ($evEmpty.Cancel -or $unsavedChoice.Count -ne 0) { throw 'Close with empty pending should not prompt' }
        }

        # 3. Invoke-TwPendingPlan: 1 Protect-TwBatch for N>1 or Appx, 0 for single non-Appx, 1 Invoke-TwTweakList per direction
        & {
            $planHits = @{ Batch = 0; EnCalls = 0; DisCalls = 0 }
            function Get-TwChangePlan([object[]]$Tweaks, [bool]$Enable) {
                foreach ($tw in $Tweaks) {
                    $tp = if ($tw.Appx) { 'Appx' } else { 'Reg' }
                    [pscustomobject]@{ Id = $tw.Id; Type = $tp; Path = 'Fixture'; Before = '0'; After = '1'; Reboot = $tw.Reboot }
                }
            }
            function Protect-TwBatch { $planHits.Batch++ }
            function Invoke-TwTweakList([object[]]$Tweaks, [bool]$Enable) {
                if ($Enable) { $planHits.EnCalls++ } else { $planHits.DisCalls++ }
                [pscustomobject]@{ Count = $Tweaks.Count; Completed = $Tweaks.Count; Failed = 0; FailedNames = @(); Reboot = $false; RestartNeed = 'Explorer' }
            }
            # Multi-tweak (2 enable + 1 disable) -> 1 Protect-TwBatch, 1 enable list, 1 disable list
            $rMulti = Invoke-TwPendingPlan @('sec.fileext', 'priv.telemetry') @('perf.menudelay') ''
            if ($planHits.Batch -ne 1 -or $planHits.EnCalls -ne 1 -or $planHits.DisCalls -ne 1 -or $rMulti.Total -ne 3 -or $rMulti.Applied -ne 3) {
                throw "Invoke-TwPendingPlan multi failed: batch=$($planHits.Batch) en=$($planHits.EnCalls) dis=$($planHits.DisCalls)"
            }
            # Single non-Appx -> 0 Protect-TwBatch
            $planHits.Batch = 0; $planHits.EnCalls = 0; $planHits.DisCalls = 0
            $rSingle = Invoke-TwPendingPlan @('sec.fileext') @() ''
            if ($planHits.Batch -ne 0 -or $planHits.EnCalls -ne 1 -or $planHits.DisCalls -ne 0) {
                throw "Invoke-TwPendingPlan single non-Appx failed: batch=$($planHits.Batch)"
            }
            # Single Appx -> 1 Protect-TwBatch
            $planHits.Batch = 0
            $null = Invoke-TwPendingPlan @('app.junk') @() ''
            if ($planHits.Batch -ne 1) { throw 'Invoke-TwPendingPlan single Appx must call Protect-TwBatch' }
        }

        # 4. Restart aggregator (Reboot > Logoff > Explorer > None) + Invoke-TwTweakList no auto Explorer restart
        & {
            if ((Merge-TwRestartNeed @('None')) -ne 'None') { throw 'Merge None' }
            if ((Merge-TwRestartNeed @('None', 'Explorer')) -ne 'Explorer') { throw 'Merge Explorer' }
            if ((Merge-TwRestartNeed @('Explorer', 'Logoff')) -ne 'Logoff') { throw 'Merge Logoff' }
            if ((Merge-TwRestartNeed @('Explorer', 'Logoff', 'Reboot')) -ne 'Reboot') { throw 'Merge Reboot' }

            function Write-TwLog {}
            function Send-TwProgress {}
            function Update-TwApplied {}
            function Invoke-TwTweak { $true }
            function Restart-TwExplorer { throw 'Auto Restart-TwExplorer forbidden' }

            $tExp = [pscustomobject]@{ Id = 'f.exp'; Name = 'Exp'; Reboot = 'Explorer'; Risk = 'Explorer' }
            $tLog = [pscustomobject]@{ Id = 'f.log'; Name = 'Log'; Reboot = 'Logoff'; Risk = 'Safe' }
            $tReb = [pscustomobject]@{ Id = 'f.reb'; Name = 'Reb'; Reboot = 'Reboot'; Risk = 'Safe' }
            $r1 = Invoke-TwTweakList @($tExp) $true
            $r2 = Invoke-TwTweakList @($tExp, $tLog) $true
            $r3 = Invoke-TwTweakList @($tExp, $tLog, $tReb) $true
            if ($r1.RestartNeed -ne 'Explorer' -or $r2.RestartNeed -ne 'Logoff' -or $r3.RestartNeed -ne 'Reboot') {
                throw "Invoke-TwTweakList RestartNeed mismatch: $($r1.RestartNeed), $($r2.RestartNeed), $($r3.RestartNeed)"
            }
        }

        # 5. Invoke-TwRestartPrompt & pending-restart.json cleared on new LastBootUpTime (isolated temp dir)
        & {
            . (Join-Path $app 'ToolsUI.ps1')
            [void][IO.Directory]::CreateDirectory($tmpHist)
            $script:TwHistoryDir = $tmpHist
            $script:TwPendingRestartFile = Join-Path $tmpHist 'pending-restart.json'
            $SelfTest = $false
            $bootMock = @{ Value = '2026-12-14T10:00:00.0000000Z' }
            $restartCalls = [Collections.Generic.List[string]]::new()
            $dlgChoice = @{ Now = $false }
            function Get-TwLastBootTime { return $bootMock.Value }
            function Invoke-TwRestart([string]$Mode = 'Reboot') { $restartCalls.Add($Mode) }
            function Update-TwRestartBanner {}
            function New-TwRestartWindow([string]$Mode = 'Reboot') {
                $d = [pscustomobject]@{ Mode = $Mode }
                $d | Add-Member ScriptMethod ShowDialog { $dlgChoice.Now }
                return $d
            }

            # Choose Later -> 0 Invoke-TwRestart calls, file written
            $dlgChoice.Now = $false
            $resLater = Invoke-TwRestartPrompt 'Reboot'
            if ($resLater -ne 'Later' -or $restartCalls.Count -ne 0 -or -not (Test-Path -LiteralPath $script:TwPendingRestartFile)) {
                throw "Restart Later failed: res=$resLater calls=$($restartCalls.Count)"
            }
            $savedPr = Get-TwPendingRestart
            if (-not $savedPr -or $savedPr.Mode -ne 'Reboot') { throw 'Get-TwPendingRestart did not return saved Reboot on same boot' }

            # Simulate real reboot (new LastBootUpTime) -> auto-cleared!
            $bootMock.Value = '2026-12-14T12:30:00.0000000Z'
            $afterBoot = Get-TwPendingRestart
            if ($null -ne $afterBoot -or (Test-Path -LiteralPath $script:TwPendingRestartFile)) {
                throw 'pending-restart.json was not cleared after new LastBootUpTime'
            }

            # Choose Now -> Invoke-TwRestart called once
            $dlgChoice.Now = $true
            $resNow = Invoke-TwRestartPrompt 'Reboot'
            $resLogoff = Invoke-TwRestartPrompt 'Logoff'
            if ($resNow -ne 'Now' -or $resLogoff -ne 'Now' -or ($restartCalls -join ',') -ne 'Reboot,Logoff') {
                throw "Restart Now failed: $($restartCalls -join ',')"
            }
        }

        'PASS Stage 8: pending draft, zero setters on toggle, persistence, single apply, risk confirm, restart aggregator, pending-restart.json, close prompt, static checks'
    } finally {
        $script:TwSettings.language = $savedLang
        $script:TwSettings.experience = $savedExp
        $script:TwHistoryDir = $savedHistDir
        $script:TwPendingRestartFile = $savedPendFile
        if (Test-Path -LiteralPath $tmpHist) { Remove-Item -LiteralPath $tmpHist -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# Stage 9: PC Check page (Health.ps1, scoring, cache, boot, disk, anti-cheat, optimizer traces, safe restore)
& {
    $savedLang = $script:TwSettings.language
    $savedExp = $script:TwSettings.experience
    try {
        $script:TwSettings.language = 'en'
        . (Join-Path $app 'Health.ps1')

        # A1. Static read-only guard on app\Health.ps1 (regex + AST CommandAst check)
        $healthPath = Join-Path $app 'Health.ps1'
        $healthSrc = [IO.File]::ReadAllText($healthPath)
        if ($healthSrc -match '\b(Set-|Remove-|Stop-|New-ItemProperty|sc\.exe|reg\.exe|DeleteValue|SetValue)\b') {
            throw "Stage 9 static check: mutating call found in Health.ps1: $($Matches[0])"
        }
        $hTokens = $hErr = $null
        $hAst = [System.Management.Automation.Language.Parser]::ParseFile($healthPath, [ref]$hTokens, [ref]$hErr)
        $mutCmds = @($hAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -and $_ -match '^(Set|Remove|Stop)-|^New-ItemProperty$' })
        if ($mutCmds.Count) { throw "Stage 9 AST check: mutating commands in Health.ps1: $($mutCmds -join ',')" }

        # A2. Score formula: modules without data never lower score
        $m1 = New-TwHealthModule -Id 'boot' -Title 'Boot' -MaxPoints 25 -EarnedPoints 25 -HasData $true
        $m2 = New-TwHealthModule -Id 'disk' -Title 'Disk' -MaxPoints 25 -EarnedPoints 0 -HasData $false
        $m3 = New-TwHealthModule -Id 'anticheat' -Title 'AC' -MaxPoints 20 -EarnedPoints 20 -HasData $true
        $m4 = New-TwHealthModule -Id 'traces' -Title 'Traces' -MaxPoints 30 -EarnedPoints 30 -HasData $true
        $scNoPenalty = Get-TwHealthScore @($m1, $m2, $m3, $m4)
        if ($scNoPenalty.Score -ne 100 -or $scNoPenalty.Possible -ne 75 -or $scNoPenalty.Earned -ne 75 -or $scNoPenalty.Breakdown.Count -ne 4) {
            throw "Score formula penalized missing data: $($scNoPenalty | ConvertTo-Json -Compress)"
        }
        if ($scNoPenalty.VerdictKey -ne 'health.verdict.excellent') { throw "Unexpected verdict: $($scNoPenalty.VerdictKey)" }

        $m4Bad = New-TwHealthModule -Id 'traces' -Title 'Traces' -MaxPoints 30 -EarnedPoints 15 -HasData $true -Findings @([pscustomobject]@{ What = 'X'; Why = 'Y' })
        $scPartial = Get-TwHealthScore @($m1, $m2, $m3, $m4Bad)
        if ($scPartial.Score -ne 80 -or $scPartial.IssuesCount -ne 1 -or $scPartial.VerdictKey -ne 'health.verdict.good') {
            throw "Partial score mismatch: score=$($scPartial.Score) issues=$($scPartial.IssuesCount) key=$($scPartial.VerdictKey)"
        }

        $scNone = Get-TwHealthScore @(
            (New-TwHealthModule -Id 'boot' -Title 'Boot' -MaxPoints 25 -EarnedPoints 0 -HasData $false),
            (New-TwHealthModule -Id 'disk' -Title 'Disk' -MaxPoints 25 -EarnedPoints 0 -HasData $false)
        )
        if ($null -ne $scNone.Score -or $scNone.VerdictKey -ne 'health.verdict.nodata') {
            throw "All-nodata score mismatch: $($scNone.Score) / $($scNone.VerdictKey)"
        }

        # A3. 10-minute cache TTL
        $t0 = [datetime]::new(2026, 12, 15, 10, 0, 0, [DateTimeKind]::Utc)
        $rep = [pscustomobject]@{ CapturedUtc = $t0.ToString('o') }
        if (-not (Test-TwHealthCacheFresh $rep $t0.AddMinutes(9.5))) { throw 'Cache should be fresh at 9.5 min' }
        if (Test-TwHealthCacheFresh $rep $t0.AddMinutes(10.1)) { throw 'Cache should be stale at 10.1 min' }
        if (Test-TwHealthCacheFresh $null $t0) { throw 'Null cache must not be fresh' }

        # A4. Static check: health nav item present and not in $basicHidden
        $twSrc = [IO.File]::ReadAllText((Join-Path $app 'Tweaker.ps1'))
        if ($twSrc -notmatch "@\('nav\.group\.optimize',\s*@\(\s*@\('health',") { throw 'health not first in nav.group.optimize' }
        if ($twSrc -match "\`$basicHidden\s*=\s*@\([^)]*'health'") { throw 'health must be visible in basic mode' }

        # B1. Boot event XML parsing by field name (shuffled order), grouping, top-5, startup match, driver/service no action, access denied, empty
        $xmlBoot100 = '<Event><System><EventID>100</EventID></System><EventData><Data Name="MainPathBootTime">14000</Data><Data Name="BootTime">24800</Data></EventData></Event>'
        $xmlApp1 = '<Event><System><EventID>101</EventID></System><EventData><Data Name="DegradationTime">4000</Data><Data Name="FriendlyName">Discord</Data><Data Name="FileName">Discord.exe</Data></EventData></Event>'
        $xmlApp2 = '<Event><System><EventID>101</EventID></System><EventData><Data Name="FileName">Discord.exe</Data><Data Name="Name">Discord</Data><Data Name="DegradationTime">4400</Data></EventData></Event>'
        $xmlDriver = '<Event><System><EventID>102</EventID></System><EventData><Data Name="Name">nvlddmkm.sys</Data><Data Name="DegradationTime">2500</Data></EventData></Event>'
        $xmlService = '<Event><System><EventID>103</EventID></System><EventData><Data Name="FriendlyName">Print Spooler</Data><Data Name="DegradationTime">1800</Data></EventData></Event>'
        $xml106 = '<Event><System><EventID>106</EventID></System><EventData><Data Name="FileName">Spotify.exe</Data><Data Name="DegradationTime">1500</Data></EventData></Event>'
        $xml109 = '<Event><System><EventID>109</EventID></System><EventData><Data Name="Name">usbxhci.sys</Data><Data Name="DegradationTime">1200</Data></EventData></Event>'
        $xmlSixth = '<Event><System><EventID>101</EventID></System><EventData><Data Name="FriendlyName">SixthApp</Data><Data Name="DegradationTime">900</Data></EventData></Event>'
        $xmlSeventh = '<Event><System><EventID>101</EventID></System><EventData><Data Name="FriendlyName">SecurityHealthSystray</Data><Data Name="DegradationTime">500</Data></EventData></Event>'

        $mockStartup = @(
            [pscustomobject]@{ Kind = 'Run'; Name = 'Discord'; Command = '"C:\Users\Test\AppData\Local\Discord\Discord.exe"'; Scope = 'User'; Approved = 'HKCU:\Run'; Enabled = $true }
            [pscustomobject]@{ Kind = 'Run'; Name = 'SecurityHealth'; Command = 'C:\Windows\System32\SecurityHealthSystray.exe'; Scope = 'All'; Approved = 'HKLM:\Run'; Enabled = $true }
        )
        $bootRes = Get-TwBootDiagnosis -EventXmls @($xmlBoot100, $xmlApp1, $xmlApp2, $xmlDriver, $xmlService, $xml106, $xml109, $xmlSixth, $xmlSeventh) -StartupItems $mockStartup -TweakStates @{ 'perf.startupdelay' = 'Off' }
        if (-not $bootRes.HasData) { throw 'Boot diagnosis should have data' }
        $slowItems = @($bootRes.Findings | Where-Object { $_.PSObject.Properties['AvgMs'] })
        if ($slowItems.Count -ne 5) { throw "Expected top-5 boot slowdowns, got $($slowItems.Count)" }
        if ($slowItems[0].AvgMs -ne 4200 -or $slowItems[0].Count -ne 2 -or $slowItems[0].ActionKind -ne 'DisableStartup') {
            throw "Top-1 Discord mismatch: avg=$($slowItems[0].AvgMs) count=$($slowItems[0].Count) act=$($slowItems[0].ActionKind)"
        }
        $drvFinding = $slowItems | Where-Object { $_.Kind -eq 'Driver' } | Select-Object -First 1
        $svcFinding = $slowItems | Where-Object { $_.Kind -eq 'Service' } | Select-Object -First 1
        if (-not $drvFinding -or $drvFinding.ActionKind -ne '' -or -not $svcFinding -or $svcFinding.ActionKind -ne '') {
            throw 'Driver and service findings must not have actions'
        }
        $delayFix = $bootRes.Findings | Where-Object { $_.ActionKind -eq 'StageTweaks' } | Select-Object -First 1
        if (-not $delayFix -or $delayFix.ActionData -notcontains 'perf.startupdelay') { throw 'Expected perf.startupdelay draft fix' }

        # Protected startup item must never offer DisableStartup
        $bootProt = Get-TwBootDiagnosis -EventXmls @($xmlSeventh) -StartupItems $mockStartup
        if ($bootProt.Findings.Count -ne 1 -or $bootProt.Findings[0].ActionKind -ne '') { throw 'Protected startup item offered action' }

        # Access denied -> HasData = $false, no penalty
        $bootDenied = Get-TwBootDiagnosis -AccessDenied
        if ($bootDenied.HasData -or $bootDenied.Summary -ne (Get-TwText 'health.boot.noAccess')) { throw 'Boot access denied mismatch' }
        $scDenied = Get-TwHealthScore @($bootDenied, $m3)
        if ($scDenied.Score -ne 100) { throw 'Access-denied boot module lowered score' }

        # Empty log -> HasData = $true, full points, empty message
        $bootEmpty = Get-TwBootDiagnosis -EventXmls @() -StartupItems @()
        if (-not $bootEmpty.HasData -or $bootEmpty.EarnedPoints -ne 25 -or $bootEmpty.Summary -ne (Get-TwText 'health.boot.empty')) {
            throw "Empty boot log mismatch: has=$($bootEmpty.HasData) pts=$($bootEmpty.EarnedPoints) sum=$($bootEmpty.Summary)"
        }

        # C1. Disk without StorageReliabilityCounter -> honest "no details", no false penalty
        $dNoCounter = [pscustomobject]@{ FriendlyName = 'USB SSD'; MediaType = 'SSD'; HealthStatus = 'Healthy'; HasCounter = $false }
        $sysOk = @{ Drive = 'C:'; FreeBytes = [int64]150GB; TotalBytes = [int64]500GB }
        $diskNoDet = Get-TwDiskDiagnosis -Disks @($dNoCounter) -SystemDrive $sysOk
        if (-not $diskNoDet.HasData -or $diskNoDet.EarnedPoints -ne 25 -or $diskNoDet.Findings.Count -ne 0 -or
            $diskNoDet.Rows[0].Meaning -ne (Get-TwText 'health.disk.noDetails')) {
            throw "Disk without counter mismatch: pts=$($diskNoDet.EarnedPoints) meaning=$($diskNoDet.Rows[0].Meaning)"
        }

        # C2. Threshold verdicts: wear 85%, read errors, temp 65C, and healthy SSD
        $dWear = [pscustomobject]@{ FriendlyName = 'NVMe0'; MediaType = 'SSD'; HealthStatus = 'Healthy'; Wear = 85; Temperature = 42; ReadErrorsTotal = 0; WriteErrorsTotal = 0; PowerOnHours = 4200; HasCounter = $true }
        $diskWear = Get-TwDiskDiagnosis -Disks @($dWear) -SystemDrive $sysOk
        if ($diskWear.Findings.Count -ne 1 -or $diskWear.EarnedPoints -ne 17 -or $diskWear.Findings[0].Severity -ne 'Warn') {
            throw "Disk wear 85% mismatch: pts=$($diskWear.EarnedPoints) count=$($diskWear.Findings.Count)"
        }
        $dErr = [pscustomobject]@{ FriendlyName = 'HDD1'; MediaType = 'HDD'; HealthStatus = 'Healthy'; Wear = $null; Temperature = 38; ReadErrorsTotal = 3; WriteErrorsTotal = 0; PowerOnHours = 12000; HasCounter = $true }
        $diskErr = Get-TwDiskDiagnosis -Disks @($dErr) -SystemDrive $sysOk
        if ($diskErr.Findings.Count -ne 1 -or $diskErr.EarnedPoints -ne 5 -or $diskErr.Findings[0].Severity -ne 'Danger') {
            throw "Disk read errors mismatch: pts=$($diskErr.EarnedPoints) sev=$($diskErr.Findings[0].Severity)"
        }
        $dTemp = [pscustomobject]@{ FriendlyName = 'NVMeHot'; MediaType = 'SSD'; HealthStatus = 'Healthy'; Wear = 12; Temperature = 65; ReadErrorsTotal = 0; WriteErrorsTotal = 0; PowerOnHours = 500; HasCounter = $true }
        $diskTemp = Get-TwDiskDiagnosis -Disks @($dTemp) -SystemDrive $sysOk
        if ($diskTemp.Findings.Count -ne 1 -or $diskTemp.EarnedPoints -ne 20) { throw "Disk temp mismatch: pts=$($diskTemp.EarnedPoints)" }

        # C3. Low free space (< 10%) -> OpenCleanup action with Get-TwCleanupSummary estimate
        $dOk = [pscustomobject]@{ FriendlyName = 'NVMeOK'; MediaType = 'SSD'; HealthStatus = 'Healthy'; Wear = 10; Temperature = 36; ReadErrorsTotal = 0; WriteErrorsTotal = 0; PowerOnHours = 800; HasCounter = $true }
        $sysLow = @{ Drive = 'C:'; FreeBytes = [int64]30GB; TotalBytes = [int64]500GB }
        $clSum = Get-TwCleanupSummary $script:TwCleanup @{ temp = $true; chrome = $true } @{ temp = [int64]1GB; chrome = [int64]2GB }
        $diskLow = Get-TwDiskDiagnosis -Disks @($dOk) -SystemDrive $sysLow -CleanupSummary $clSum
        $lowFinding = $diskLow.Findings | Where-Object { $_.ActionKind -eq 'OpenCleanup' } | Select-Object -First 1
        if (-not $lowFinding -or $diskLow.EarnedPoints -ne 15 -or $lowFinding.Why -notmatch '3\.0|3,0') {
            throw "Low disk space finding mismatch: pts=$($diskLow.EarnedPoints) why=$($lowFinding.Why)"
        }

        # C4. No disks & no volume -> HasData = $false
        $diskEmpty = Get-TwDiskDiagnosis -Disks @() -SystemDrive @{ Drive = 'C:'; FreeBytes = 0; TotalBytes = 0 }
        if ($diskEmpty.HasData) { throw 'Empty disk diagnosis must have HasData = false' }

        # D1. Anti-cheat module without admin rights: honest NeedAdmin state, no false penalty
        foreach ($grp in $script:TwAntiCheatGroups) {
            foreach ($sn in $grp.Services) {
                if ($script:TwGuardServices -notcontains $sn) { throw "Anti-cheat service $sn missing from TwGuardServices" }
            }
        }
        $acNoAdmin = Get-TwAntiCheatDiagnosis -Snapshot ([pscustomobject]@{
            IsAdmin = $false; SecureBoot = 'NeedAdmin'; Tpm = 'NeedAdmin'; Vbs = 'On'; Hvci = 'On'; Dep = 'On'; DepDetail = 'OptIn'; Defender = 'On'
            Services = @{ FACEIT = 'Absent'; FACEITService = 'Absent'; vgc = 'Absent'; vgk = 'Absent'; EasyAntiCheat = 'Absent'; EasyAntiCheat_EOS = 'Absent'; BEService = 'Absent' }
        })
        if (-not $acNoAdmin.HasData -or $acNoAdmin.EarnedPoints -ne 20 -or $acNoAdmin.Findings.Count -ne 0) {
            throw "Anti-cheat non-admin penalized score: has=$($acNoAdmin.HasData) pts=$($acNoAdmin.EarnedPoints)"
        }
        $sbRow = $acNoAdmin.Rows | Where-Object { $_.Component -eq 'Secure Boot' } | Select-Object -First 1
        $tpmRow = $acNoAdmin.Rows | Where-Object { $_.Component -eq 'TPM 2.0' } | Select-Object -First 1
        if ($sbRow.State -ne (Get-TwText 'admin.required') -or $tpmRow.State -ne (Get-TwText 'admin.required')) {
            throw 'Anti-cheat non-admin did not report admin.required'
        }
        if ($acNoAdmin.Links.Count -ne 3) { throw 'Expected 3 official anti-cheat links' }
        foreach ($lk in $acNoAdmin.Links) {
            if (-not (Test-TwHttpsUrl $lk.Url)) { throw "Non-HTTPS anti-cheat link: $($lk.Url)" }
        }

        # D2. All unknown / NeedAdmin -> HasData = $false
        $acAllUnknown = Get-TwAntiCheatDiagnosis -Snapshot ([pscustomobject]@{
            IsAdmin = $false; SecureBoot = 'NeedAdmin'; Tpm = 'NeedAdmin'; Vbs = 'Unknown'; Hvci = 'Unknown'; Dep = 'Unknown'; Defender = 'Unknown'; Services = @{}
        })
        if ($acAllUnknown.HasData) { throw 'All-unknown anti-cheat must have HasData = false' }

        # D3. Disabled components: BIOS/Windows Security explanations, no auto changes for SB/HVCI, sec.defender draft for Defender
        $acOff = Get-TwAntiCheatDiagnosis -Snapshot ([pscustomobject]@{
            IsAdmin = $true; SecureBoot = 'Off'; Tpm = 'Ready'; Vbs = 'On'; Hvci = 'Off'; Dep = 'On'; DepDetail = 'OptIn'; Defender = 'Off'
            Services = @{ vgc = 'Manual'; vgk = 'System' }
        })
        $sbFind = $acOff.Findings | Where-Object { $_.What -like '*Secure Boot*' } | Select-Object -First 1
        $hvciFind = $acOff.Findings | Where-Object { $_.What -like '*HVCI*' } | Select-Object -First 1
        $defFind = $acOff.Findings | Where-Object { $_.ActionKind -eq 'StageTweaks' } | Select-Object -First 1
        if (-not $sbFind -or $sbFind.ActionKind -ne '' -or -not $hvciFind -or $hvciFind.ActionKind -ne '') {
            throw 'Secure Boot / HVCI must explain without auto action'
        }
        if (-not $defFind -or $defFind.ActionData -notcontains 'sec.defender') { throw 'Defender off should stage sec.defender' }
        $vanRow = $acOff.Rows | Where-Object { $_.Component -eq 'Riot Vanguard' } | Select-Object -First 1
        if (-not $vanRow -or $vanRow.State -ne (Get-TwText 'installed')) { throw 'Vanguard service not shown as installed' }

        # E1. Foreign optimizer traces on fixtures + exclusion of our own catalog & allowed WU policies + drift
        $regBad = @{
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU\NoAutoUpdate' = 1
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware' = 1
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System\EnableSmartScreen' = 0
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\ExcludeWUDriversInQualityUpdate' = 1
        }
        $svcBad = @{
            wuauserv = 'Disabled'; BITS = 'Manual'; DoSvc = 'AutoDelayed'
            WinDefend = 'Automatic'; SecurityHealthService = 'Manual'; wscsvc = 'AutoDelayed'
            mpssvc = 'Automatic'; BFE = 'Automatic'; AppXSvc = 'Manual'; ClipSVC = 'Manual'; InstallService = 'Manual'
        }
        $trFound = Get-TwOptimizerTraces -RegistryFixture $regBad -ServiceFixture $svcBad -StorePresent $false -DriftIds @('sec.fileext')
        if (-not $trFound.HasData -or $trFound.EarnedPoints -ne 0) {
            throw "Expected 0 pts for 3 foreign groups + missing Store, got $($trFound.EarnedPoints)"
        }
        if ($trFound.RestoreItems.Count -ne 4) {
            throw "Expected 4 restorable items (3 policies + wuauserv), got $($trFound.RestoreItems.Count)"
        }
        $storeFind = $trFound.Findings | Where-Object { $_.Group -eq 'storeApp' } | Select-Object -First 1
        if (-not $storeFind -or $storeFind.ActionKind -ne 'Link' -or -not (Test-TwHttpsUrl $storeFind.ActionData)) {
            throw 'Missing Store must offer HTTPS Microsoft guide link only'
        }
        $driftFind = $trFound.Findings | Where-Object { $_.Group -eq 'drift' } | Select-Object -First 1
        if (-not $driftFind -or $driftFind.ActionKind -ne 'StageTweaks' -or $driftFind.ActionData -notcontains 'sec.fileext') {
            throw 'Drift finding should stage drifted tweaks into draft'
        }

        # Clean system with ONLY our allowed WU policy & catalog tweaks -> 0 foreign traces, 30/30!
        $regOwnOnly = @{
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\ExcludeWUDriversInQualityUpdate' = 1
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection\AllowTelemetry' = 0
        }
        $svcClean = @{
            wuauserv = 'Manual'; BITS = 'Manual'; DoSvc = 'AutoDelayed'
            WinDefend = 'Automatic'; SecurityHealthService = 'Manual'; wscsvc = 'AutoDelayed'
            mpssvc = 'Automatic'; BFE = 'Automatic'; AppXSvc = 'Manual'; ClipSVC = 'Manual'; InstallService = 'Manual'
        }
        $trClean = Get-TwOptimizerTraces -RegistryFixture $regOwnOnly -ServiceFixture $svcClean -StorePresent $true -DriftIds @()
        if ($trClean.EarnedPoints -ne 30 -or $trClean.Findings.Count -ne 0 -or $trClean.RestoreItems.Count -ne 0) {
            throw "Own catalog / allowed WU policies triggered foreign trace: pts=$($trClean.EarnedPoints) findings=$($trClean.Findings.Count)"
        }

        # E2. Changes.ps1 RestoreDefaults: strict allowlist guard, preview with 0 mutations, Protect-TwBatch mandatory
        & {
            . (Join-Path $app 'Changes.ps1')
            Assert-TwRejected { Test-TwRestoreDefaultItem ([pscustomobject]@{ Kind = 'DeletePolicy'; Path = 'HKCU:\Software\Evil'; Name = 'X' }) } 'non-allowlisted policy'
            Assert-TwRejected { Test-TwRestoreDefaultItem ([pscustomobject]@{ Kind = 'DeletePolicy'; Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'ExcludeWUDriversInQualityUpdate' }) } 'allowed WU policy'
            Assert-TwRejected { Test-TwRestoreDefaultItem ([pscustomobject]@{ Kind = 'RestoreService'; Name = 'Spooler'; Target = 'Manual' }) } 'non-guarded service'
            Assert-TwRejected { Test-TwRestoreDefaultItem ([pscustomobject]@{ Kind = 'RestoreService'; Name = 'wuauserv'; Target = 'Disabled' }) } 'Disabled target'
            Assert-TwRejected { Test-TwRestoreDefaultItem ([pscustomobject]@{ Kind = 'RestoreService'; Name = 'wuauserv'; Target = 'Automatic' }) } 'wrong default start type'

            $restoreState = @{ Batch = 0; Applied = [Collections.Generic.List[string]]::new() }
            function Get-TwRegValue([string]$Path, [string]$Name) {
                if ($Path -eq 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -and $Name -eq 'NoAutoUpdate') { return 1 }
                return $script:D
            }
            function Get-TwSvcStart([string]$Name) {
                if ($Name -eq 'wuauserv') { return 'Disabled' }
                return 'Manual'
            }
            function Set-TwRegValue { throw 'Set-TwRegValue must not be called' }
            function Set-TwSvcStart { throw 'Set-TwSvcStart must not be called' }
            function Protect-TwBatch { $restoreState.Batch++ }
            function Invoke-TwRestoreDefaultItem($Item) {
                $null = Test-TwRestoreDefaultItem $Item
                $restoreState.Applied.Add("$($Item.Kind):$($Item.Name)")
                return $true
            }

            $req = @{
                Kind  = 'RestoreDefaults'
                Batch = $true
                Items = @(
                    [pscustomobject]@{ Kind = 'DeletePolicy'; Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; Name = 'NoAutoUpdate' }
                    [pscustomobject]@{ Kind = 'RestoreService'; Name = 'wuauserv'; Target = 'Manual' }
                )
            }
            $ops = @(Get-TwOperations $req)
            $rows = @(Get-TwPlanRows $ops)
            if ($rows.Count -ne 2 -or $restoreState.Batch -ne 0 -or $restoreState.Applied.Count -ne 0) {
                throw "RestoreDefaults preview mutated or wrong rows: rows=$($rows.Count) applied=$($restoreState.Applied.Count)"
            }
            if ($rows[0].Type -ne 'Policy' -or $rows[0].After -ne $script:D -or $rows[1].Type -ne 'Svc' -or $rows[1].After -ne 'Manual') {
                throw "RestoreDefaults preview row values wrong: $($rows | ConvertTo-Json -Compress)"
            }
            # Stale/tampered approved plan must be rejected
            Assert-TwRejected { Invoke-TwConfirmedPlan $req @($rows[0]) } 'stale RestoreDefaults plan'
            # Confirmed plan MUST call Protect-TwBatch and apply both items
            $res = Invoke-TwConfirmedPlan $req $rows
            if (-not $res.Success -or $res.Applied -ne 2 -or $res.RestartNeed -ne 'Reboot' -or $restoreState.Batch -ne 1 -or $restoreState.Applied.Count -ne 2) {
                throw "RestoreDefaults confirmed plan failed: ok=$($res.Success) applied=$($res.Applied) batch=$($restoreState.Batch)"
            }
        }

        # E3. "Fix" action stages tweaks into draft with 0 setter calls; "Restore defaults" routes through Start-TwPreview
        & {
            $script:IsAdmin = $true
            $script:Pending = [ordered]@{}
            $script:PendingExe = $null
            $script:PendingMeta = $null
            $script:PendingExpanded = $false
            $script:State = @{ Tweaks = @{ 'perf.startupdelay' = 'Off'; 'sec.defender' = 'Off' } }
            function Get-TwItemState([string]$Id) { $script:State.Tweaks[$Id] }
            function Update-TwApplyBar {}
            function Set-TwPendingChange([string]$Id, [string]$Target) { $script:Pending[$Id] = $Target }
            function Set-TwRegValue { throw 'Setter called during Health Fix' }
            function Set-TwSvcStart { throw 'Setter called during Health Fix' }
            function Invoke-TwTweak { throw 'Invoke-TwTweak called during Health Fix' }
            function Invoke-TwPendingPlan { throw 'Invoke-TwPendingPlan called during Health Fix' }
            # Extract and run Add-TwHealthFixToDraft from Tweaker.ps1 AST
            $twTokens = $twErr = $null
            $twAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$twTokens, [ref]$twErr)
            $fnAdd = $twAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Add-TwHealthFixToDraft' }, $true)
            if (-not $fnAdd) { throw 'Add-TwHealthFixToDraft not found in Tweaker.ps1' }
            . ([scriptblock]::Create($fnAdd.Extent.Text))
            $added = Add-TwHealthFixToDraft @('perf.startupdelay', 'sec.defender')
            if ($added -ne 2 -or $script:Pending.Count -ne 2 -or $script:Pending['perf.startupdelay'] -ne 'On' -or $script:Pending['sec.defender'] -ne 'On') {
                throw "Add-TwHealthFixToDraft failed: added=$added count=$($script:Pending.Count)"
            }
            if ($twSrc -notmatch "Start-TwPreview @\{ Kind = 'RestoreDefaults'") {
                throw 'Restore defaults button must route through Start-TwPreview'
            }
        }

        'PASS Stage 9 (Parts A-E): Health.ps1 static read-only, score, cache, nav, boot XML, disk SMART, anti-cheat, foreign traces, RestoreDefaults + Protect-TwBatch, Fix draft'
    } finally {
        $script:TwSettings.language = $savedLang
        $script:TwSettings.experience = $savedExp
    }
}

# Stage 10: Modular Lang (8 languages), lazy load, culture detection, tr-TR safety, themes + WCAG contrast, simple preset + ui.textscale.
& {
    $ErrorActionPreference = 'Stop'
    $savedLang = $script:TwSettings.language
    $savedTheme = $script:TwSettings.theme
    $savedStrict = $script:TwLangStrict
    $savedCulture = [Threading.Thread]::CurrentThread.CurrentCulture
    try {
        # 1. All 8 languages registered in $script:TwLanguages and no hardcoded language lists in app\
        $langs = @(Get-TwLanguages)
        $codes = @($langs.Code)
        if ($codes.Count -ne 8) { throw "Expected 8 languages, got $($codes.Count)" }
        foreach ($req in 'ru','en','kk','es','pt-BR','de','tr','zh-CN') {
            if ($req -cnotin $codes) { throw "Missing language $req" }
        }
        $zhInfo = Get-TwLanguageInfo 'zh-CN'
        if (-not $zhInfo -or $zhInfo.Font -notlike '*Microsoft YaHei UI*') { throw 'zh-CN font missing YaHei UI' }
        foreach ($appFile in Get-ChildItem -LiteralPath $app -Filter '*.ps1' -File) {
            $src = [IO.File]::ReadAllText($appFile.FullName)
            if ($src -match "ValidateSet\('ru'|'ru',\s*'en',\s*'kk'|'ru','en','kk'") {
                throw "Hardcoded language list in $($appFile.Name)"
            }
        }

        # 2. Lazy loading: only en + selected loaded; missing key falls back to en when non-strict, throws when strict
        Reset-TwLanguageCache
        $script:TwLangStrict = $false
        $script:TwSettings.language = 'de'
        $null = Get-TwText 'nav.settings'
        $loaded = @($script:TwStrings.Keys | Sort-Object)
        if (($loaded -join ',') -cne 'de,en') { throw "Lazy load failed: $($loaded -join ',')" }
        $script:TwStrings['de'].Remove('nav.settings')
        $fallbackVal = Get-TwText 'nav.settings'
        if ($fallbackVal -cne $script:TwStrings['en']['nav.settings']) { throw 'Fallback to en failed' }
        $script:TwLangStrict = $true
        Assert-TwRejected { $null = Get-TwText 'nav.settings' } 'strict missing key'
        Reset-TwLanguageCache
        Test-TwLanguage

        # 3. Get-TwDefaultLanguage for all 10.3 cultures
        $cultureCases = @{
            'es-ES' = 'es'; 'es-MX' = 'es'; 'es' = 'es'
            'pt-BR' = 'pt-BR'; 'pt-PT' = 'pt-BR'; 'pt' = 'pt-BR'
            'de-DE' = 'de'; 'de-AT' = 'de'; 'de' = 'de'
            'tr-TR' = 'tr'; 'tr' = 'tr'
            'zh-CN' = 'zh-CN'; 'zh-SG' = 'zh-CN'; 'zh-Hans' = 'zh-CN'; 'zh-Hans-CN' = 'zh-CN'
            'zh-TW' = 'en'; 'zh-Hant-TW' = 'en'
            'ru-RU' = 'ru'; 'kk-KZ' = 'kk'; 'KK-latn-KZ' = 'kk'; 'fr-FR' = 'en'; '' = 'en'
        }
        foreach ($ck in $cultureCases.Keys) {
            $got = Get-TwDefaultLanguage $ck
            if ($got -cne $cultureCases[$ck]) { throw "Get-TwDefaultLanguage '$ck' expected '$($cultureCases[$ck])', got '$got'" }
        }

        # 4. Turkish-I (tr-TR) culture safety: catalog, presets, Guard, Get-TwText, profiles
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
        $script:TwSettings.language = 'tr'
        . (Join-Path $app 'Catalog.ps1')
        . (Join-Path $app 'Presets.ps1')
        if (@(Test-TwCatalog $script:TwCatalog).Count) { throw 'tr-TR Test-TwCatalog failed' }
        if (@(Test-TwPresets $script:TwPresets $script:TwCatalog).Count) { throw 'tr-TR Test-TwPresets failed' }
        if (-not (Test-TwProtectedValue 'HKLM:\SYSTEM\CurrentControlSet\Services\WinDefend' 'Start')) { throw 'tr-TR Guard failed' }
        if (-not (Get-TwText 'nav.settings')) { throw 'tr-TR Get-TwText failed' }
        if ((Get-TwDefaultLanguage 'tr-TR') -cne 'tr' -or (Get-TwDefaultLanguage 'en-US') -cne 'en') { throw 'tr-TR Get-TwDefaultLanguage failed' }
        $trFile = Join-Path $env:TEMP ('tw-tr-' + [guid]::NewGuid().ToString('N') + '.w11t.json')
        try {
            Export-TwProfile $trFile @('simple')
            $trBack = Import-TwProfile $trFile
            if ($trBack.mode -cne 'simple') { throw 'tr-TR Profile round-trip failed' }
        } finally { if (Test-Path -LiteralPath $trFile) { Remove-Item -LiteralPath $trFile -Force } }
        [Threading.Thread]::CurrentThread.CurrentCulture = $savedCulture

        # 5. Theme resolution, palette parity and WCAG >= 4.5:1 contrast check for light palette
        if ((Resolve-TwEffectiveTheme 'system' $true $false) -cne 'light') { throw 'Theme system light' }
        if ((Resolve-TwEffectiveTheme 'system' $false $false) -cne 'dark') { throw 'Theme system dark' }
        if ((Resolve-TwEffectiveTheme 'dark' $true $false) -cne 'dark') { throw 'Theme dark override' }
        if ((Resolve-TwEffectiveTheme 'light' $false $false) -cne 'light') { throw 'Theme light override' }
        if ((Resolve-TwEffectiveTheme 'light' $true $true) -cne 'highcontrast') { throw 'Theme highcontrast' }
        $palDark = Get-TwThemePalette 'dark'
        $palLight = Get-TwThemePalette 'light'
        if ((($palDark.Keys | Sort-Object) -join ',') -cne (($palLight.Keys | Sort-Object) -join ',')) { throw 'Theme palette key mismatch' }
        if ($palLight['BgBase'] -cne '#F3F3F3' -or $palLight['Card'] -cne '#FFFFFF' -or $palLight['Accent'] -cne '#005FB8') { throw 'Light palette spec mismatch' }
        function Get-TwContrastRatio([string]$HexA, [string]$HexB) {
            $lum = {
                param([string]$h)
                $r = [Convert]::ToInt32($h.Substring(1,2), 16) / 255.0
                $g = [Convert]::ToInt32($h.Substring(3,2), 16) / 255.0
                $b = [Convert]::ToInt32($h.Substring(5,2), 16) / 255.0
                $lin = { param($c) if ($c -le 0.03928) { $c / 12.92 } else { [math]::Pow(($c + 0.055) / 1.055, 2.4) } }
                0.2126 * (& $lin $r) + 0.7152 * (& $lin $g) + 0.0722 * (& $lin $b)
            }
            $l1 = & $lum $HexA; $l2 = & $lum $HexB
            $hi = [math]::Max($l1, $l2); $lo = [math]::Min($l1, $l2)
            return ($hi + 0.05) / ($lo + 0.05)
        }
        foreach ($pair in @(
            @('TextPrimary','BgBase'), @('TextPrimary','Card'), @('TextSecondary','Card'),
            @('TextSecondary','BgBase'), @('Muted','BgBase'), @('Accent','Card'),
            @('Accent','BgBase'), @('OnPrimary','PrimaryBg'), @('Danger','DangerBg'),
            @('Warning','WarningBg'), @('Success','Card')
        )) {
            $cr = Get-TwContrastRatio $palLight[$pair[0]] $palLight[$pair[1]]
            if ($cr -lt 4.5) { throw "Light theme contrast < 4.5: $($pair[0])/$($pair[1]) = $([math]::Round($cr, 2))" }
        }

        # 6. Preset simple and tweak ui.textscale validity
        $ts = $script:TwCatalog | Where-Object { $_.Id -ceq 'ui.textscale' } | Select-Object -First 1
        if (-not $ts -or $ts.Level -cne 'Basic' -or $ts.Risk -cne 'Safe' -or $ts.Reboot -cne 'Logoff' -or
            $ts.Reg.Count -ne 1 -or $ts.Reg[0].P -cne 'HKCU:\Software\Microsoft\Accessibility' -or
            $ts.Reg[0].N -cne 'TextScaleFactor' -or $ts.Reg[0].On -ne 125 -or $ts.Reg[0].Off -cne $script:D) {
            throw 'Invalid ui.textscale spec'
        }
        $sp = Get-TwPreset 'simple'
        if (-not $sp -or 'ui.textscale' -cnotin $sp.Tweaks) { throw 'Invalid simple preset' }
        $catMap = @{}; foreach ($t in $script:TwCatalog) { $catMap[$t.Id] = $t }
        foreach ($tid in $sp.Tweaks) {
            $item = $catMap[$tid]
            if (-not $item -or $item.Level -cne 'Basic' -or $item.Risk -cne 'Safe') { throw "simple preset non-basic/non-safe: $tid" }
        }

        'PASS Stage 10: 8 languages, lazy load, no hardcoded lists, cultures, tr-TR safety, themes + WCAG >= 4.5:1, simple preset + ui.textscale'
    } finally {
        [Threading.Thread]::CurrentThread.CurrentCulture = $savedCulture
        $script:TwSettings.language = $savedLang
        $script:TwSettings.theme = $savedTheme
        $script:TwLangStrict = $savedStrict
    }
}

# Stage 11 checks: winget opt-in & catalog, mocked install, mixed draft, emergency undo AST, result card PNG, supporters & one-time star prompt
& {
    . (Join-Path $app 'Apps.ps1')
    . (Join-Path $app 'History.ps1')
    . (Join-Path $app 'Metrics.ps1')
    . (Join-Path $app 'Support.ps1')
    . (Join-Path $app 'ToolsUI.ps1')
    $savedRoot = $script:TwRoot
    $savedLang = $script:TwSettings.language
    $stage11Base = Join-Path $env:TEMP ('tw-s11-' + [guid]::NewGuid().ToString('N'))
    try {
        [void][IO.Directory]::CreateDirectory((Join-Path $stage11Base 'config'))

        # 1. Opt-in default is false on fresh settings
        $script:TwRoot = $stage11Base
        Initialize-TwSettings -DeferVolumes
        if ($script:TwSettings.wingetEnabled -isnot [bool] -or $script:TwSettings.wingetEnabled -ne $false) { throw 'wingetEnabled must default to false' }
        $script:TwRoot = $savedRoot

        # 2. Curated apps.json catalog: >= 35 exact IDs across all 7 groups, translated what in all languages, arbitrary IDs rejected
        $appsCatalog = @(Get-TwAppCatalog)
        if ($appsCatalog.Count -lt 35) { throw "apps.json too small: $($appsCatalog.Count)" }
        $groupsPresent = @($appsCatalog | ForEach-Object { $_.Group } | Select-Object -Unique)
        foreach ($g in $script:TwAppGroups) {
            if ($g -cnotin $groupsPresent) { throw "Missing app group in apps.json: $g" }
        }
        foreach ($a in $appsCatalog) {
            if (-not (Test-TwAppIdAllowed $a.Id $appsCatalog)) { throw "Allowed app rejected: $($a.Id)" }
            if (-not $a.What) { throw "Missing description for app: $($a.Id)" }
        }
        foreach ($badId in '', 'NotAnApp', 'Evil.Package; calc.exe', 'Microsoft.NonExistent.Fake', '../evil') {
            if (Test-TwAppIdAllowed $badId $appsCatalog) { throw "Arbitrary winget ID accepted: $badId" }
        }

        # 3. Mocked Invoke-TwWingetInstallBatch: 0 real winget calls, arbitrary ID throws before invoking
        & {
            $mockCalls = [Collections.Generic.List[string]]::new()
            function Invoke-TwWingetInstall {
                param([Parameter(Mandatory = $true)][string]$Id, [object[]]$Catalog = $null)
                if (-not (Test-TwAppIdAllowed $Id $Catalog)) { throw "Rejected: $Id" }
                $mockCalls.Add($Id)
                return [pscustomobject]@{ Id = $Id; Success = $true; ExitCode = 0; Output = 'mocked' }
            }
            $pickIds = @($appsCatalog[0].Id, $appsCatalog[1].Id)
            $batchRes = Invoke-TwWingetInstallBatch -Ids $pickIds -Catalog $appsCatalog
            if (-not $batchRes.Success -or $batchRes.Installed -ne 2 -or $batchRes.Total -ne 2 -or $mockCalls.Count -ne 2) {
                throw 'Mocked winget batch install failed'
            }
            Assert-TwRejected { $null = Invoke-TwWingetInstallBatch -Ids @('Arbitrary.NotInCatalog') -Catalog $appsCatalog } 'arbitrary winget ID'
            if ($mockCalls.Count -ne 2) { throw 'Arbitrary ID reached mock installer' }
        }

        # 4. Missing winget Store URL is valid HTTPS
        if (-not (Test-TwHttpsUrl $script:TwWingetStoreUrl)) { throw 'Invalid winget Store URL' }

        # 5. Emergency Undo script: valid PS AST, only allowlisted commands, guarded/unknown entries stripped
        $snapDir = Join-Path $stage11Base '2026-12-15_12-00-00-000'
        [void][IO.Directory]::CreateDirectory($snapDir)
        $regTweak = $script:TwCatalog | Where-Object { $_.Reg -and $_.Reg.Count -gt 0 -and -not $_.EnableOnly -and $_.Reg[0].T -eq 'DWord' -and $_.Reg[0].Off -is [int] } | Select-Object -First 1
        $svcTweak = $script:TwCatalog | Where-Object { $_.Svc -and $_.Svc.Count -gt 0 -and -not $_.EnableOnly } | Select-Object -First 1
        $regKey = "$($regTweak.Id)|$($regTweak.Reg[0].P)|$($regTweak.Reg[0].N)"
        $snapPayload = [ordered]@{
            Schema = 1; Modes = @('safe'); Applied = @($regTweak.Id)
            Registry = [ordered]@{
                $regKey = $regTweak.Reg[0].Off
                'evil.guard|HKLM:\SYSTEM\CurrentControlSet\Services\WinDefend|Start' = 4
                'evil.path|HKCU:\Software\EvilInject|Payload' = 'calc.exe'
            }
            Removed = @{}; Power = $null; AC = @{}; Custom = @()
        }
        Write-TwJson (Join-Path $snapDir 'snapshot.json') $snapPayload
        $svcPayload = [ordered]@{
            ($svcTweak.Svc[0].N) = 'Manual'
            'wuauserv' = 'Disabled'
            'WinDefend' = 'Disabled'
        }
        Write-TwJson (Join-Path $snapDir 'services.json') $svcPayload
        $undoPath = Join-Path $stage11Base 'Win11Tweaker-Undo.ps1'
        $savedUndo = Save-TwEmergencyUndo -Destination $undoPath -SnapshotDir $snapDir -Catalog $script:TwCatalog
        if (-not [IO.File]::Exists($undoPath) -or $savedUndo.RegistryCount -ne 1 -or $savedUndo.ServiceCount -ne 1) {
            throw "Emergency undo counts unexpected: reg=$($savedUndo.RegistryCount) svc=$($savedUndo.ServiceCount)"
        }
        $undoText = [IO.File]::ReadAllText($undoPath)
        if ($undoText -match 'WinDefend|wuauserv|EvilInject|Invoke-Expression|DownloadString|DownloadFile|Invoke-WebRequest') {
            throw 'Emergency undo leaked protected or forbidden token'
        }
        if ($undoText -notmatch 'IsInRole' -or $undoText -notmatch 'Read-Host') {
            throw 'Emergency undo missing admin check or confirmation'
        }
        $undoErrors = $null
        $undoAst = [System.Management.Automation.Language.Parser]::ParseFile($undoPath, [ref]$null, [ref]$undoErrors)
        if ($undoErrors.Count -gt 0) { throw "Emergency undo parse error: $($undoErrors[0].Message)" }
        $allowedCmds = @('Set-ItemProperty', 'Remove-ItemProperty', 'Set-Service', 'Write-Host', 'Read-Host', 'Test-Path', 'New-Item')
        foreach ($cmdAst in $undoAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $cmdName = $cmdAst.GetCommandName()
            if ($cmdName -cnotin $allowedCmds) { throw "Forbidden command in emergency undo: $cmdName" }
            if ($cmdName -ceq 'New-Item') {
                # Only registry keys, only as a constant literal path, never files, links or -Value.
                $keyArg = $cmdAst.CommandElements[2]
                if ($cmdAst.CommandElements[1].Extent.Text -cne '-Path' -or
                    $keyArg -isnot [Management.Automation.Language.StringConstantExpressionAst] -or
                    $keyArg.Value -notmatch '\AHK(CU|LM):\\' -or $cmdAst.Extent.Text -match '-(ItemType|Value|Target)\b') {
                    throw "Emergency undo New-Item outside registry: $($cmdAst.Extent.Text)"
                }
            }
        }
        if ($undoText -notmatch 'New-Item -Path') { throw 'Emergency undo does not recreate missing registry keys' }

        # 6. Result Card PNG 1200x630: valid PNG header, exact dimensions, zero PII
        $mBefore = [pscustomobject]@{ CapturedUtc='2026-12-15T10:00:00.000Z'; BootMs=24000; RamBytes=[long]6GB; Processes=180; RunningServices=95; Startup=12; TempBytes=[long]850MB }
        $mAfter  = [pscustomobject]@{ CapturedUtc='2026-12-15T10:30:00.000Z'; BootMs=16500; RamBytes=[long]4GB; Processes=142; RunningServices=82; Startup=5;  TempBytes=[long]40MB }
        $pngPath = Join-Path $stage11Base 'result-card.png'
        $cardInfo = Save-TwResultCardPng $mBefore $mAfter $pngPath
        $pngBytes = [IO.File]::ReadAllBytes($pngPath)
        if ($pngBytes.Length -lt 1000 -or $pngBytes[0] -ne 0x89 -or $pngBytes[1] -ne 0x50 -or $pngBytes[2] -ne 0x4E -or $pngBytes[3] -ne 0x47) {
            throw 'Invalid result card PNG header'
        }
        $w = ([int]$pngBytes[16] -shl 24) -bor ([int]$pngBytes[17] -shl 16) -bor ([int]$pngBytes[18] -shl 8) -bor [int]$pngBytes[19]
        $h = ([int]$pngBytes[20] -shl 24) -bor ([int]$pngBytes[21] -shl 16) -bor ([int]$pngBytes[22] -shl 8) -bor [int]$pngBytes[23]
        if ($w -ne 1200 -or $h -ne 630) { throw "Unexpected result card dimensions: ${w}x${h}" }
        $cardJoined = $cardInfo.Texts -join ' '
        foreach ($pii in @($env:COMPUTERNAME, $env:USERNAME, 'C:\Users')) {
            if ($pii -and $cardJoined.IndexOf($pii, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                throw "PII leaked into result card: $pii"
            }
        }

        # 7. Supporters list: absent -> empty/hidden; present -> filtered valid names only
        $missingSup = Join-Path $stage11Base 'config\supporters.json'
        if (@(Get-TwSupporters -Path $missingSup).Count -ne 0) { throw 'Missing supporters.json should return empty' }
        [IO.File]::WriteAllText($missingSup, '["Alice", "  Bob  ", "alice", "", "Bad\nName"]')
        $gotSup = @(Get-TwSupporters -Path $missingSup)
        if ($gotSup.Count -ne 2 -or $gotSup[0] -cne 'Alice' -or $gotSup[1] -cne 'Bob') { throw "Supporters parsing failed: $($gotSup -join ',')" }

        # 8. One-time GitHub Star prompt
        $script:TwRoot = $stage11Base
        $script:TwSettingsFile = Join-Path $stage11Base 'config\settings.json'
        $script:TwSettings.starPromptDismissed = $false
        $script:StarPromptPending = $false
        if (Test-TwStarPromptDue @{ Success = $false; Applied = 1 }) { throw 'Star prompt due on failure' }
        if (Test-TwStarPromptDue @{ Success = $true; Applied = 0 }) { throw 'Star prompt due on 0 applied' }
        if (-not (Test-TwStarPromptDue @{ Success = $true; Applied = 1 })) { throw 'Star prompt not due on first success' }
        $SelfTest = $false
        Set-TwStarPromptDismissed
        if (Test-TwStarPromptDue @{ Success = $true; Applied = 1 }) { throw 'Star prompt due after dismiss' }
        Initialize-TwSettings -DeferVolumes
        if (-not $script:TwSettings.starPromptDismissed -or (Test-TwStarPromptDue @{ Success = $true; Applied = 1 })) {
            throw 'Star prompt did not persist dismissal'
        }

        'PASS Stage 11: winget opt-in & curated catalog, mocked batch install, emergency undo AST/Guard, result card 1200x630 PNG no PII, supporters, one-time star prompt'
    } finally {
        $script:TwRoot = $savedRoot
        $script:TwSettings.language = $savedLang
        $script:TwSettings.starPromptDismissed = $false
        $script:StarPromptPending = $false
        if (Test-Path -LiteralPath $stage11Base) { Remove-Item -LiteralPath $stage11Base -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# Stage 12 checks: battery mode task scheduler mock, foreign protection, hidden on PC, powercfg mock, GPU driver check, v3.0.2
& {
    . (Join-Path $app 'Options.ps1')
    . (Join-Path $app 'Health.ps1')
    . (Join-Path $app 'Support.ps1')
    . (Join-Path $app 'ToolsUI.ps1')
    . (Join-Path $app 'Version.ps1')
    if ($script:TwVersion -cne '3.0.2') { throw "Expected version 3.0.2, got $script:TwVersion" }

    # 1. Locale-agnostic powercfg /list parser (EN + RU)
    $rawSchemes = @"
Existing Power Schemes (* Active)
-----------------------------------
Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced) *
GUID схемы питания: a1841308-3541-4fab-bc81-f71556f20b4a  (Экономия энергии)
GUID схемы питания: 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c  (Высокая производительность)
"@
    $parsedSchemes = @(ConvertFrom-TwPowerSchemeList $rawSchemes)
    if ($parsedSchemes.Count -ne 3 -or -not $parsedSchemes[0].Active -or $parsedSchemes[1].Guid -cne 'a1841308-3541-4fab-bc81-f71556f20b4a') {
        throw 'powercfg /list parser failed'
    }

    # 2. Power task spec: Kernel-Power EventID 105, non-elevated current user, -ApplyPowerMode only
    $pSpec = Get-TwPowerTaskSpec
    if ($pSpec.Source -cne 'Win11Tweaker.PowerMode' -or $pSpec.Subscription -notmatch 'Microsoft-Windows-Kernel-Power' -or
        $pSpec.Subscription -notmatch 'EventID=105' -or $pSpec.Arguments -notmatch '-ApplyPowerMode') {
        throw 'Invalid power task spec'
    }

    # 3. Mock Task Scheduler: create, verify non-elevated RunLevel=0, delete, foreign task protection
    & {
        $store = @{}
        $mockFolder = [pscustomobject]@{ _store = $store }
        $mockFolder | Add-Member ScriptMethod GetTasks { param($f) @($this._store.Values) }
        $mockFolder | Add-Member ScriptMethod DeleteTask { param($name, $f) $this._store.Remove($name) }
        $mockFolder | Add-Member ScriptMethod RegisterTaskDefinition {
            param($name, $def, $flags, $user, $pw, $logon)
            $this._store[$name] = [pscustomobject]@{ Name = $name; Definition = $def; Enabled = $true; Flags = $flags; Logon = $logon }
        }
        $mockSvc = [pscustomobject]@{ _folder = $mockFolder }
        $mockSvc | Add-Member ScriptMethod Connect {}
        $mockSvc | Add-Member ScriptMethod GetFolder { param($p) $this._folder }
        $mockSvc | Add-Member ScriptMethod NewTask {
            param($f)
            $actions = [pscustomobject]@{ _list = [Collections.Generic.List[object]]::new() }
            $actions | Add-Member ScriptProperty Count { $this._list.Count }
            $actions | Add-Member ScriptMethod Create { param($t) $a = [pscustomobject]@{ Path=''; Arguments='' }; $this._list.Add($a); return $a }
            $actions | Add-Member ScriptMethod Item { param($idx) $this._list[$idx - 1] }
            $triggers = [pscustomobject]@{ _list = [Collections.Generic.List[object]]::new() }
            $triggers | Add-Member ScriptMethod Create { param($t) $tr = [pscustomobject]@{ Subscription=''; Delay='' }; $this._list.Add($tr); return $tr }
            [pscustomobject]@{
                RegistrationInfo = [pscustomobject]@{ Source=''; Description='' }
                Settings = [pscustomobject]@{ ExecutionTimeLimit=''; DisallowStartIfOnBatteries=$true; StopIfGoingOnBatteries=$true }
                Principal = [pscustomobject]@{ UserId=''; LogonType=0; RunLevel=1 }
                Triggers = $triggers
                Actions = $actions
            }
        }
        function New-TwScheduler { return $mockSvc }

        if (Test-TwPowerTask) { throw 'Power task should not exist initially' }
        Set-TwPowerTask $true
        if (-not (Test-TwPowerTask)) { throw 'Power task was not created' }
        $reg = $store[$pSpec.Name]
        if ($reg.Definition.Principal.RunLevel -ne 0 -or $reg.Definition.Principal.LogonType -ne 3 -or
            $reg.Definition.RegistrationInfo.Source -cne 'Win11Tweaker.PowerMode') {
            throw 'Power task principal or source invalid (must be non-elevated current user)'
        }
        Set-TwPowerTask $false
        if (Test-TwPowerTask) { throw 'Power task was not deleted' }

        # Foreign task with same name must never be overwritten or deleted
        $foreignDef = [pscustomobject]@{ RegistrationInfo = [pscustomobject]@{ Source = 'Foreign.App' } }
        $store[$pSpec.Name] = [pscustomobject]@{ Name = $pSpec.Name; Definition = $foreignDef; Enabled = $true }
        Assert-TwRejected { $null = Test-TwPowerTask } 'foreign power task test'
        Assert-TwRejected { Set-TwPowerTask $true } 'foreign power task create'
        Assert-TwRejected { Set-TwPowerTask $false } 'foreign power task delete'
        if (-not $store.ContainsKey($pSpec.Name) -or $store[$pSpec.Name].Definition.RegistrationInfo.Source -cne 'Foreign.App') {
            throw 'Foreign power task was modified or deleted'
        }
    }

    # 4. Invoke-TwApplyPowerMode with mocked Invoke-TwPowerCfgSetActive (battery, AC, opt-in off, missing event/battery)
    & {
        $appliedGuids = [Collections.Generic.List[string]]::new()
        function Invoke-TwPowerCfgSetActive([string]$Guid) { $appliedGuids.Add($Guid); return $true }
        function Get-TwPowerOnBattery { return $null }
        $oldEn = $script:TwSettings.batteryModeEnabled
        $oldBat = $script:TwSettings.batterySchemeGuid
        $oldAc = $script:TwSettings.acSchemeGuid
        try {
            $batGuid = 'a1841308-3541-4fab-bc81-f71556f20b4a'
            $acGuid  = '381b4222-f694-41f0-9685-ff5bb260df2e'
            $script:TwSettings.batteryModeEnabled = $false
            $script:TwSettings.batterySchemeGuid = $batGuid
            $script:TwSettings.acSchemeGuid = $acGuid
            if ($null -ne (Invoke-TwApplyPowerMode -OnBattery $true) -or $appliedGuids.Count -ne 0) { throw 'Disabled battery mode invoked powercfg' }

            $script:TwSettings.batteryModeEnabled = $true
            $rBat = Invoke-TwApplyPowerMode -OnBattery $true
            $rAc  = Invoke-TwApplyPowerMode -OnBattery $false
            $rNull = Invoke-TwApplyPowerMode
            if (-not $rBat.Applied -or $rBat.Guid -cne $batGuid -or -not $rAc.Applied -or $rAc.Guid -cne $acGuid -or
                $null -ne $rNull -or $appliedGuids.Count -ne 2) {
                throw 'Invoke-TwApplyPowerMode dispatch mismatch'
            }
        } finally {
            $script:TwSettings.batteryModeEnabled = $oldEn
            $script:TwSettings.batterySchemeGuid = $oldBat
            $script:TwSettings.acSchemeGuid = $oldAc
        }
    }

    # 5. Desktop (DeviceType=PC) hides Battery mode in Show-TwSettings; Laptop shows it
    & {
        $SelfTest = $true
        $win = [Windows.Window]::new()
        $win.Resources = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
        $ui = @{ PageTitle = [Windows.Controls.TextBlock]::new(); PageHint = [Windows.Controls.TextBlock]::new(); ContentHost = [Windows.Controls.StackPanel]::new() }
        $script:Bc = [Windows.Media.BrushConverter]::new(); $script:Brushes = @{}
        $script:DonationMethods = @(); $script:Release = $null; $script:IsAdmin = $false
        $guiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $app 'Tweaker.ps1'), [ref]$null, [ref]$null)
        $helpers = 'Get-TwBrush','New-TwButton','New-TwRow','New-TwTextBlock','New-TwThickness','New-TwCard','Add-TwContent','Add-TwHeader','Set-TwAutomationName'
        foreach ($fn in $guiAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $helpers }, $true)) {
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $hdrText = Get-TwText 'settings.powerModeHeader'
        $script:State = @{ Sys = @{ DeviceType = 'PC' } }
        $ui.ContentHost.Children.Clear()
        Show-TwSettings
        $pcHasPower = @($ui.ContentHost.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -ceq $hdrText }).Count -gt 0
        if ($pcHasPower) { throw 'Battery mode shown on desktop PC' }

        $script:State = @{ Sys = @{ DeviceType = 'Laptop' } }
        $ui.ContentHost.Children.Clear()
        Show-TwSettings
        $lapHasPower = @($ui.ContentHost.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -ceq $hdrText }).Count -gt 0
        if (-not $lapHasPower) { throw 'Battery mode hidden on Laptop' }
    }

    # 6. GPU Driver diagnosis: outdated (>12m), fresh (<12m), unknown date (0 penalty), HTTPS-only vendor links
    $refNow = [datetime]::new(2026, 12, 15, 0, 0, 0, [DateTimeKind]::Utc)
    foreach ($k in 'NvidiaDrivers', 'AmdDrivers', 'IntelDrivers') {
        if (-not (Test-TwHttpsUrl $script:TwHealthLinks[$k])) { throw "Non-HTTPS GPU link: $k" }
    }
    $gpuOld = Get-TwGpuDriverDiagnosis -Now $refNow -Controllers @(
        [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4060'; DriverVersion = '31.0.15.3623'; DriverDate = [datetime]::new(2025, 1, 10, 0, 0, 0, [DateTimeKind]::Utc) }
    )
    if ($gpuOld.Findings.Count -ne 1 -or $gpuOld.EarnedPoints -ge 10 -or $gpuOld.Findings[0].ActionKind -cne 'Link' -or
        $gpuOld.Findings[0].ActionData -cne $script:TwHealthLinks.NvidiaDrivers) {
        throw 'Outdated NVIDIA GPU diagnosis failed'
    }
    $gpuAmdOld = Get-TwGpuDriverDiagnosis -Now $refNow -Controllers @(
        [pscustomobject]@{ Name = 'AMD Radeon RX 7800 XT'; DriverVersion = '31.0.22000.1'; DriverDate = '20240501000000.000000-000' }
    )
    if ($gpuAmdOld.Findings.Count -ne 1 -or $gpuAmdOld.Findings[0].ActionData -cne $script:TwHealthLinks.AmdDrivers) {
        throw 'Outdated AMD GPU DMTF date diagnosis failed'
    }
    $gpuIntelOld = Get-TwGpuDriverDiagnosis -Now $refNow -Controllers @(
        [pscustomobject]@{ Name = 'Intel Iris Xe Graphics'; DriverVersion = '31.0.101.4000'; DriverDate = '20240115000000.000000-000' }
    )
    if ($gpuIntelOld.Findings.Count -ne 1 -or $gpuIntelOld.Findings[0].ActionData -cne $script:TwHealthLinks.IntelDrivers) {
        throw 'Outdated Intel GPU diagnosis failed'
    }
    $gpuFresh = Get-TwGpuDriverDiagnosis -Now $refNow -Controllers @(
        [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4060'; DriverVersion = '32.0.15.6614'; DriverDate = [datetime]::new(2026, 10, 1, 0, 0, 0, [DateTimeKind]::Utc) }
    )
    if ($gpuFresh.Findings.Count -ne 0 -or $gpuFresh.EarnedPoints -ne 10) { throw 'Fresh GPU diagnosis failed' }

    $gpuUnknown = Get-TwGpuDriverDiagnosis -Now $refNow -Controllers @(
        [pscustomobject]@{ Name = 'Generic GPU'; DriverVersion = '1.0'; DriverDate = $null }
    )
    if ($gpuUnknown.Findings.Count -ne 0 -or $gpuUnknown.EarnedPoints -ne 10) { throw 'Unknown GPU driver date must have 0 penalty' }

    'PASS Stage 12: battery mode mock scheduler/foreign protection/desktop hidden/powercfg dispatch, GPU driver check (>12m, fresh, unknown=0 penalty, HTTPS links), v3.0.2'
}
