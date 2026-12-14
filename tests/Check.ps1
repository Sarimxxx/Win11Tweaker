#requires -Version 5.1
# No changes to services, Windows settings, application state or files.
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
    . (Join-Path $app 'Cleanup.ps1')
    . (Join-Path $app 'Mover.ps1')
    $errors = @(Test-TwCatalog $script:TwCatalog)
    if ($errors.Count) { throw ($errors -join ', ') }
    foreach ($group in @($script:TwCatalog, $script:TwMoves, $script:TwCleanup)) {
        if (@($group | Group-Object { $_.Id } | Where-Object Count -gt 1).Count) { throw "Duplicate IDs $($group.Id -join ',')" }
        if (@($group | Where-Object { -not $_.Name -or -not $_.Desc -or ($_.Danger -and $_.Rec) }).Count) { throw 'Invalid entry' }
    }
    "PASS $language ($($script:TwCatalog.Count) tweaks, $($script:TwCleanup.Count) cleanup, $($script:TwMoves.Count) moves)"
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
              'game.windowed', 'ui.recommended', 'ui.endtask', 'exp.home', 'exp.gallery', 'priv.copilot', 'priv.recall'
    foreach ($build in 19045, 22631, 26100) {
        $win10 = $build -eq 19045
        $fixture = @{ Os = if ($win10) { 'Win10' } else { 'Win11' }; Build = $build }
        . (Join-Path $app 'Catalog.ps1')
        $issues = @(Test-TwCatalog $script:TwCatalog)
        if ($issues.Count -or $script:TwCatalog.Count -ne 84) { throw "Catalog $build $issues" }
        $byId = @{}
        $na = 0
        foreach ($t in $script:TwCatalog) {
            $byId[$t.Id] = $t
            $expectedNA = ($win10 -and $t.Id -in $only11) -or ($build -lt 26100 -and $t.Id -eq 'priv.recall')
            # Isolate the platform decision from the host's installed apps, services and drivers.
            $probe = $t.Clone()
            foreach ($field in 'Svc', 'Reg', 'Task', 'Appx', 'Available') { $probe.Remove($field) }
            $probe.Test = { $true }
            if ($expectedNA) { $na++; $probe.Available = { $calls.Probes++; $true } }
            $calls = @{ Probes = 0 }
            $expected = if ($expectedNA) { 'NA' } else { 'On' }
            if ((Get-TwTweakState $probe) -ne $expected -or $calls.Probes) { throw "$build $($t.Id) platform gate" }
        }
        foreach ($id in 'ui.classicmenu', 'ui.widgets', 'priv.copilot', 'priv.recall', 'exp.home', 'exp.gallery', 'ui.left') {
            $state = Get-TwTweakState $byId[$id]
            if (($state -eq 'NA') -ne ($win10 -or ($id -eq 'priv.recall' -and $build -lt 26100))) { throw "$build $id state" }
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
        "PASS $($fixture.Os) $build ($na platform NA, $(84 - $na) eligible, variants and boundaries)"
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
'PASS protected registry, services, tasks and enable-only actions'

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
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
[xml]$xml = Get-Content -LiteralPath (Join-Path $app 'UI.xaml') -Raw -Encoding UTF8
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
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
