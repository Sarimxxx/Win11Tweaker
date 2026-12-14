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
        if ($token.Value -notmatch '^(?:\$[a-z]+ = |if \(\$Tw|\.(?: )?\(Join-Path \$TwAppDir|Protect-TwBatch |Set-TwStartupItem )') { continue }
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

$bad = @{ Id = 'fixture'; Name = 'fixture'; Cat = 'test' }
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
foreach ($name in 'NavList', 'ContentHost', 'LanguageButton', 'LogBox', 'BtnApplyRec', 'BtnRevertAll') {
    if (-not $window.FindName($name)) { throw $name }
}
$window.Close()
'PASS WPF window loaded without display'

# Keep the status check in this process so no machine details reach the job log.
$statusJson = & (Join-Path $app 'Tweaker.ps1') -Status -Json -Language en
if ($LASTEXITCODE -ne 0) { throw 'Status failed' }
$statusObject = $statusJson | ConvertFrom-Json -ErrorAction Stop
if ($statusObject.Language -ne 'en' -or $statusObject.Tweaks.Count -ne $script:TwCatalog.Count -or
    $statusObject.Moves.Count -ne $script:TwMoves.Count -or $statusObject.Guard.Count -lt 1) {
    throw 'Status schema or language mismatch'
}
"PASS CLI $($statusObject.Language) ($($statusObject.Tweaks.Count) tweaks, $($statusObject.Moves.Count) moves, $($statusObject.Guard.Count) guard)"
