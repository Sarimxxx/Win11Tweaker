#requires -Version 5.1
<#
    Win11 Tweaker. Without arguments opens WPF.
    Read only: -SelfTest [-MeasureStartup | -VisibleStartup | -Screenshot <dir>], -Status [-Json] or -ListPresets [-Json].
    Preview only: -WhatIf [-Json] with -Apply, -Preset or -Revert.
    Changes: -RestorePoint -Backup -Apply Recommended -Preset gaming[,privacy] -Revert All
             -Cleanup id,id -Move id,id -Oosu
    Overrides for this invocation: -Language <code> -TargetDrive X -Log <path>
#>
param(
    [switch]$DriftCheck, [switch]$NotifyDrift, [switch]$ApplyPowerMode, [switch]$WhatIf, [switch]$MeasureStartup, [switch]$VisibleStartup, [switch]$Status, [switch]$Json, [switch]$SelfTest, [switch]$ListPresets, [switch]$RestorePoint, [switch]$Backup, [switch]$Oosu,
    [string]$Apply, [string]$Preset, [string]$Revert, [string]$Cleanup, [string]$Move, [string]$Log, [string]$Screenshot,
    [string]$Language, [ValidatePattern('^[a-zA-Z]:?$')][string]$TargetDrive
)

$ErrorActionPreference = 'Continue'
$AppDir = $PSScriptRoot
if ($VisibleStartup) { $MeasureStartup = $true }
$changes = [bool]($Apply -or $Preset -or $Revert -or $Cleanup -or $Move -or $Oosu -or $RestorePoint -or $Backup)
$readOnly = [bool]($DriftCheck -or $NotifyDrift -or $ApplyPowerMode -or $WhatIf -or $Status -or $SelfTest -or $Json -or $MeasureStartup -or $ListPresets -or $Screenshot)
$startGui = -not $args.Count -and -not $changes -and
    ((-not $readOnly) -or ($MeasureStartup -and $SelfTest -and -not $Screenshot -and -not $WhatIf -and -not $DriftCheck -and -not $NotifyDrift -and -not $Status -and -not $Json -and -not $ListPresets))

# This path must work even when Core and the language table cannot be loaded.
function Show-TwStartupError([string]$Message) {
    try {
        Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
        [void][Windows.MessageBox]::Show($Message, 'Win11 Tweaker', 'OK', 'Error')
    } catch {
        # A restricted session can reject .NET method calls, including MessageBox.Show.
        try { $Message -split "`n" | Out-GridView -Title 'Win11 Tweaker' -Wait -ErrorAction Stop }
        catch { Write-Error $Message -ErrorAction Continue }
    }
}

try {
$ErrorActionPreference = 'Stop'
$script:StartupWatch = [Diagnostics.Stopwatch]::StartNew()
# Paint the actual main window before loading any catalogs, translations or discovery code.
if ($startGui) {
    $null = [Reflection.Assembly]::Load('PresentationFramework, Version=4.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35')
    $win = [Windows.Window]::new()
    $win.Width = 1240; $win.Height = 800; $win.WindowStartupLocation = 'CenterScreen'
    $win.Background = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(28, 28, 28))
    $mark = [Windows.Shapes.Path]::new()
    $mark.HorizontalAlignment = 'Center'; $mark.VerticalAlignment = 'Center'
    $mark.Fill = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(76, 194, 255))
    $mark.Data = [Windows.Media.Geometry]::Parse('F1 M0,4 H48 V7 H0 Z M0,20 H48 V23 H0 Z M0,36 H48 V39 H0 Z M9,0 H16 V11 H9 Z M32,16 H39 V27 H32 Z M19,32 H26 V43 H19 Z')
    # A minimal template paints the logo without initializing the entire control theme.
    $win.OverridesDefaultStyle = $true
    $shellTemplate = [Windows.Controls.ControlTemplate]::new([Windows.Window])
    $shellTemplate.VisualTree = [Windows.FrameworkElementFactory]::new([Windows.Controls.ContentPresenter])
    $win.Template = $shellTemplate
    $splash = [Windows.Controls.Border]::new()
    $splash.Background = $win.Background; $splash.Child = $mark
    $win.Content = $splash
    if ($MeasureStartup -and -not $VisibleStartup) {
        $win.IsEnabled = $false; $win.Opacity = 0; $win.ShowActivated = $false; $win.ShowInTaskbar = $false
    }
    # Return to this script scope after the first frame. Jobs and handlers must outlive that event.
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $win.Add_Closed({ $script:WindowClosed = $true; $frame.Continue = $false })
    $win.Add_ContentRendered({
        if ($null -eq $script:RenderedMs) {
            $script:RenderedMs = $script:StartupWatch.ElapsedMilliseconds
            $frame.Continue = $false
        }
    })
    $shellMs = $script:StartupWatch.ElapsedMilliseconds
    $win.Show()
    $showMs = $script:StartupWatch.ElapsedMilliseconds - $shellMs
    [Windows.Threading.Dispatcher]::PushFrame($frame)
    if ($script:WindowClosed) { return }
    if ($VisibleStartup -and (-not $win.IsVisible -or $win.Opacity -ne 1 -or $mark.ActualWidth -le 0)) {
        $win.Close()
        throw 'Visible startup frame missing'
    }
}
$ErrorActionPreference = 'Continue'
# CLI and the non-timing SelfTest run synchronously. For GUI startup the first
# refresh reads settings while the UI thread builds the WPF resource dictionary.
if (-not $startGui) {
    if ($ApplyPowerMode) {
        try {
            . (Join-Path $AppDir 'Core.ps1')
            Initialize-TwSettings -DeferVolumes
            . (Join-Path $AppDir 'Options.ps1')
            $null = Invoke-TwApplyPowerMode
            exit 0
        } catch { exit 1 }
    }
    try {
        . (Join-Path $AppDir 'Core.ps1')
        $script:IsAdmin = Test-TwAdmin
        Initialize-TwSettings -Writable:(-not $args.Count -and -not $readOnly -and (-not $changes -or $script:IsAdmin))
        Set-TwLaunchOptions $Language $TargetDrive
        if ($args.Count) { throw ((Get-TwText 'cli.unknown') -f ($args -join ', ')) }
        . (Join-Path $AppDir 'Catalog.ps1')
        $issues = @(Test-TwCatalog $script:TwCatalog)
        if ($issues.Count) { throw ($issues -join [Environment]::NewLine) }
        Sync-TwCustomTweaks $script:TwCatalog
        . (Join-Path $AppDir 'Presets.ps1')
        $presetIssues = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
        if ($presetIssues.Count) { throw ($presetIssues -join [Environment]::NewLine) }
        . (Join-Path $AppDir 'Cleanup.ps1')
        . (Join-Path $AppDir 'Mover.ps1')
        . (Join-Path $AppDir 'Repair.ps1')
        . (Join-Path $AppDir 'Apps.ps1')
    } catch {
        Write-Error ("{0} [{1}]" -f $_.Exception.Message, $_.ScriptStackTrace)
        exit 1
    }
}

function Resolve-TwIds([string]$Spec, [object[]]$Items) {
    if ($Spec -eq 'Recommended') { return @($Items | Where-Object { $_.Rec } | ForEach-Object { $_.Id }) }
    if ($Spec -eq 'All') { return @($Items | ForEach-Object { $_.Id }) }
    $ids = @($Spec -split '[,; ]+' | Where-Object { $_ } | Select-Object -Unique)
    foreach ($id in $ids) {
        if ($id -notin @($Items | ForEach-Object { $_.Id })) { throw ((Get-TwText 'cli.unknown') -f $id) }
    }
    return $ids
}

function Get-TwStateLabel([string]$Code) {
    switch ($Code) {
        'On' { Get-TwText 'state.on' }
        'Partial' { Get-TwText 'state.partial' }
        'Off' { Get-TwText 'state.off' }
        'Moved' { Get-TwText 'state.moved' }
        'OnSource' { Get-TwText 'state.source' }
        'Absent' { Get-TwText 'state.absent' }
        default { Get-TwText 'state.na' }
    }
}

function Show-TwStatus {
    Initialize-TwStateCache
    $rows = @(foreach ($t in $script:TwCatalog) {
        [pscustomobject]@{ Id = $t.Id; Rec = [bool]$t.Rec; State = (Get-TwTweakState $t); Name = $t.Name }
    })
    $moves = @(foreach ($m in $script:TwMoves) {
        [pscustomobject]@{ Id = $m.Id; State = (Get-TwMoveState $m); Name = $m.Name }
    })
    $guard = @(Get-TwGuardStatus)
    $free = [IO.DriveInfo]::new($env:SystemDrive).AvailableFreeSpace
    if ($Json) {
        [pscustomobject]@{
            System = Get-TwSystemInfo; Tweaks = $rows; Moves = $moves; Guard = $guard; SystemDrive = $env:SystemDrive
            TargetDrive = $script:TwSettings.targetDrive; FreeSystem = $free; Language = $script:TwSettings.language
        } | ConvertTo-Json -Depth 4
        return
    }
    '{0} · {1}' -f (Get-TwText 'cli.lang'), $script:TwSettings.language.ToUpperInvariant()
    $recCol = @{ Label = (Get-TwText 'cli.rec'); Expression = { if ($_.Rec) { Get-TwText 'cli.yes' } else { Get-TwText 'cli.no' } } }
    $nameCol = @{ Label = (Get-TwText 'cli.name'); Expression = { $_.Name } }
    $stateCol = @{ Label = (Get-TwText 'cli.state'); Expression = { Get-TwStateLabel $_.State } }
    $detailCol = @{ Label = (Get-TwText 'cli.details'); Expression = { $_.Detail } }
    $rows | Format-Table Id, $recCol, $stateCol, $nameCol -AutoSize | Out-String -Width 250
    $moves | Format-Table Id, $stateCol, $nameCol -AutoSize | Out-String -Width 200
    $guard | Format-Table $nameCol, $detailCol -AutoSize | Out-String -Width 200
    $rec = @($rows | Where-Object { $_.Rec -and $_.State -ne 'NA' })
    (Get-TwText 'overview.recs') -f @($rec | Where-Object State -eq 'On').Count, $rec.Count
    (Get-TwText 'cli.free') -f $env:SystemDrive, (Format-TwSize $free)
}

function Show-TwPresetList {
    Initialize-TwStateCache
    $rows = @(foreach ($p in $script:TwPresets) {
        $res = Resolve-TwPresetSelection -PresetIds @($p.Id) -Catalog $script:TwCatalog
        [pscustomobject]@{
            Id = $p.Id
            Name = (Get-TwText $p.Name)
            Tweaks = $res.TotalCount
            Available = $res.AvailableCount
        }
    })
    if ($Json) {
        $rows | ConvertTo-Json -Depth 4
        return
    }
    $nameCol = @{ Label = (Get-TwText 'cli.name'); Expression = { $_.Name } }
    $cntCol = @{ Label = (Get-TwText 'cli.presetCount'); Expression = { $_.Tweaks } }
    $availCol = @{ Label = (Get-TwText 'cli.presetAvailable'); Expression = { $_.Available } }
    $rows | Format-Table Id, $nameCol, $cntCol, $availCol -AutoSize | Out-String -Width 220
}

if ($DriftCheck -or $NotifyDrift) {
    if (-not $DriftCheck -or $changes -or $WhatIf -or $Status -or $ListPresets -or $SelfTest -or $MeasureStartup -or $Screenshot) {
        Write-Error (Get-TwText 'cli.readonly'); exit 2
    }
    $tracked = @(Get-TwAppliedIds)
    $map = @{}
    foreach ($t in $script:TwCatalog) { if ($tracked -contains $t.Id) { $map[$t.Id] = Get-TwTweakState $t } }
    $drift = @(Get-TwDrift $map)
    if ($Json) { ConvertTo-Json -InputObject $drift }
    else { $drift }
    if ($NotifyDrift -and $drift.Count) {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show(((Get-TwText 'drift.notify') -f $drift.Count), (Get-TwText 'window.title'), 'OK', 'Information')
    }
    exit 0
}

if ($WhatIf) {
    $actions = @(@($Apply, $Preset, $Revert) | Where-Object { $_ })
    if ($actions.Count -ne 1 -or $Status -or $SelfTest -or $MeasureStartup -or $ListPresets -or $Screenshot -or
        $Cleanup -or $Move -or $Backup -or $RestorePoint -or $Oosu) {
        Write-Error (Get-TwText 'cli.readonly'); exit 2
    }
    try {
        $ErrorActionPreference = 'Stop'
        . (Join-Path $AppDir 'Changes.ps1')
        if ($Preset) {
            $selection = Resolve-TwPresetSelection -PresetIds @($Preset -split '[,; ]+') -Catalog $script:TwCatalog
            if ($selection.Conflicts.Count) { throw ($selection.Conflicts.Message -join ' ') }
            if (-not $selection.TweakIds.Count) { throw (Get-TwText 'cli.presetEmpty') }
            $request = @{ Kind = 'Preset'; Ids = $selection.TweakIds }
        } elseif ($Revert) {
            $request = @{ Kind = $(if ($Revert -eq 'All') { 'RevertAll' } else { 'Revert' }); Ids = @(Resolve-TwIds $Revert $script:TwCatalog) }
        } else {
            $request = @{ Kind = $(if ($Apply -eq 'Recommended') { 'Recommended' } else { 'Apply' }); Ids = @(Resolve-TwIds $Apply $script:TwCatalog) }
        }
        $rows = @(Get-TwPlanRows @(Get-TwOperations $request))
        foreach ($row in $rows) {
            $row.Before = Format-TwPlanValue $row.Before
            $row.After = Format-TwPlanValue $row.After -After
        }
        if ($Json) { ConvertTo-Json -InputObject $rows -Depth 4 }
        elseif ($rows.Count) { $rows | Format-Table Id,Type,Path,Before,After,Reboot -AutoSize -Wrap | Out-String -Width 300 }
        else { Get-TwText 'plan.empty' }
        exit 0
    } catch { Write-Error $_.Exception.Message -ErrorAction Continue; exit 1 }
}

if ($readOnly) {
    if (($MeasureStartup -and (-not $SelfTest -or $Status -or $ListPresets -or $Screenshot)) -or
        ($Screenshot -and (-not $SelfTest -or $Status -or $ListPresets -or $MeasureStartup -or $Json)) -or $changes -or
        ($Json -and -not ($Status -or $ListPresets)) -or ($Json -and $SelfTest)) {
        Write-Error (Get-TwText 'cli.readonly'); exit 2
    }
    if ($ListPresets) { Show-TwPresetList }
    if ($Status) { Show-TwStatus }
    if (-not $SelfTest) { exit 0 }
    # Both timing modes run the read-only status worker and close after a second full refresh.
    $script:IsAdmin = $false
    $ErrorActionPreference = 'Stop'
}

if ($changes) {
    if (-not $script:IsAdmin) { Write-Error (Get-TwText 'admin.required'); exit 2 }
    if (-not $Log) { $Log = Join-Path $script:TwLogDir ('run-' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log') }
    Set-TwLog -File $Log
    $code = 0
    try {
        $applyItems = @()
        $presetItems = @()
        $presetIds = @()
        $undoItems = @()
        if ($Apply) {
            $ids = @(Resolve-TwIds $Apply $script:TwCatalog)
            $applyItems = @($script:TwCatalog | Where-Object { $ids -contains $_.Id })
            $manual = @($applyItems | Where-Object { $_.ConfirmOnly -or $_.Appx })
            if ($manual.Count) { throw ((Get-TwText 'cli.manual') -f ($manual.Id -join ', ')) }
        }
        if ($Preset) {
            Initialize-TwStateCache
            $presetIds = @($Preset -split '[,; ]+' | Where-Object { $_ } | Select-Object -Unique)
            $resolvedPreset = Resolve-TwPresetSelection -PresetIds $presetIds -Catalog $script:TwCatalog
            if ($resolvedPreset.Conflicts.Count) {
                throw ((Get-TwText 'cli.presetConflict') -f (($resolvedPreset.Conflicts | ForEach-Object { $_.Message }) -join ' '))
            }
            $presetItems = @($resolvedPreset.Tweaks)
            if (-not $presetItems.Count) { throw (Get-TwText 'cli.presetEmpty') }
            $manualPreset = @($presetItems | Where-Object { $_.ConfirmOnly -or $_.Appx })
            if ($manualPreset.Count) { throw ((Get-TwText 'cli.manual') -f ($manualPreset.Id -join ', ')) }
        }
        if ($Revert -and $Revert -ne 'All') {
            $ids = @(Resolve-TwIds $Revert $script:TwCatalog)
            $undoItems = @($script:TwCatalog | Where-Object { $ids -contains $_.Id })
            if ($undoItems | Where-Object { $_.EnableOnly }) { throw (Get-TwText 'guard.enableOnly') }
        }
        if ($Cleanup) { $cleanIds = @(Resolve-TwIds $Cleanup $script:TwCleanup) }
        if ($Move) { $moveIds = @(Resolve-TwIds $Move $script:TwMoves) }
        Write-TwLog ((Get-TwText 'cli.start') -f ($PSBoundParameters.Keys -join ', ')) 'STEP'
        if ($Oosu -and -not (Get-TwOosuExe)) { throw ((Get-TwText 'oosu.missing') -f $script:TwOosuSite) }
        if ($Cleanup -or $Oosu) {
            Add-Type -AssemblyName PresentationFramework
            if ($Cleanup) {
                $names = @($script:TwCleanup | Where-Object { $cleanIds -contains $_.Id } | ForEach-Object { $_.Name })
                $prompt = (Get-TwText 'clean.ask') + [Environment]::NewLine + ($names -join [Environment]::NewLine)
                if ([Windows.MessageBox]::Show($prompt, 'Win11 Tweaker', 'YesNo', 'Warning', 'No') -ne 'Yes') { exit 2 }
            }
            if ($Oosu -and [Windows.MessageBox]::Show((Get-TwText 'oosu.ask'), 'Win11 Tweaker', 'YesNo', 'Warning', 'No') -ne 'Yes') { exit 2 }
        }
        if ($RestorePoint -and -not (New-TwRestorePoint)) { throw (Get-TwText 'batch.cancel') }
        if ($Backup) { $null = New-TwBackup $script:TwCatalog }
        if ($Apply -eq 'Recommended' -or $Preset -or $Revert -eq 'All' -or ($applyItems.Count + $undoItems.Count) -gt 1 -or
            $Oosu -or $moveIds.Count -gt 1 -or $cleanIds.Count -gt 1) {
            Protect-TwBatch $script:TwCatalog -RestoreDone:$RestorePoint -BackupDone:$Backup
        }
        if ($Oosu -and -not (Invoke-TwOosu)) { $code = 1 }
        if ($Apply) {
            $result = if ($Apply -eq 'Recommended') { Invoke-TwRecommended $script:TwCatalog }
                      else { Invoke-TwTweakList $applyItems $true }
            if ($result.Failed) { $code = 1 }
        }
        if ($Preset) {
            $result = Invoke-TwTweakList @($presetItems | Where-Object { (Get-TwTweakState $_) -in 'Off','Partial' }) $true
            if ($result.Failed) { $code = 1 }
            $script:TwSettings.activePreset = $presetIds[0].ToLowerInvariant()
            $script:TwSettings.addonPresets = @($presetIds | Select-Object -Skip 1 | ForEach-Object { $_.ToLowerInvariant() })
            try { Save-TwSettings } catch {}
        }
        if ($Revert) {
            $result = if ($Revert -eq 'All') { Invoke-TwRevertAll $script:TwCatalog }
                      else { Invoke-TwTweakList $undoItems $false }
            if ($result.Failed) { $code = 1 }
        }
        if ($Cleanup) { $null = Invoke-TwCleanup $cleanIds }
        if ($Move -and -not (Invoke-TwMoves $moveIds)) { $code = 1 }
        Write-TwLog ((Get-TwText 'cli.free') -f $env:SystemDrive, (Format-TwSize (Get-TwFreeSpace))) 'OK'
    } catch { Write-TwLog $_.Exception.Message 'ERR'; $code = 1 }
    Write-TwLog '##END'
    exit $code
}

# ================================================================== GUI
$script:Queue     = [Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:Job       = $null
$script:State     = $null
$script:Page      = 'presets'
$script:SelectedPreset = ''
$script:SelectedAddons = @()
$script:PresetUiInit   = $false
$script:WizardShown    = $false
$script:CleanSize = @{}
$script:CleanSizeAt = [datetime]::MinValue
$script:CleanCalcSeq = 0
$script:CleanSizeInFlight = $false
$script:CleanFooterText = $null
$script:CleanFooterRun = $null
$script:MoveSize  = @{}
$script:CleanSel  = @{}
$script:MoveSel   = @{}
$script:RepairResults = @{}
$script:JobCancel = $null
$script:FilterImpact = 'All'
$script:FilterRisk   = 'All'
$script:FilterOs     = 'All'
$script:FilterReboot = 'All'
$script:SortOrder    = 'Default'
$script:Pending      = [ordered]@{}
$script:PendingApps  = [ordered]@{}
$script:InstalledAppIds = @{}
$script:InstalledAppsLoaded = $false
$script:StarPromptPending = $false
$script:PendingExe   = $null
$script:PendingMeta  = $null
$script:PendingExpanded = $false
$script:TweakRowControls = @{}
$script:LastApplyResult = $null
$script:PendingRestart = $null
$script:CloseAfterApply = $false
$script:HealthReport = $null
$script:HealthFormulaExpanded = $false
$script:ActiveTheme = 'dark'

# ------------------------------------------------------------ помощники UI
function Set-TwAutomationName($Element, [string]$Name) {
    if ($null -eq $Element -or -not $Name) { return }
    [Windows.Automation.AutomationProperties]::SetName($Element, $Name)
}

function Enable-TwSwitchKeys($Control) {
    if ($null -eq $Control) { return }
    $Control.Add_PreviewKeyDown({
        param($sender, $e)
        if ($e.Key -eq [Windows.Input.Key]::Return -and $sender.IsEnabled) {
            $e.Handled = $true
            $peer = [Windows.Automation.Peers.CheckBoxAutomationPeer]::new($sender)
            $pat = $peer.GetPattern([Windows.Automation.Peers.PatternInterface]::Toggle)
            if ($pat) { $pat.Toggle() }
        }
    })
}

function Enable-TwDialogEsc($Dialog) {
    if ($null -eq $Dialog) { return }
    $Dialog.Add_PreviewKeyDown({
        param($sender, $e)
        if ($e.Key -eq [Windows.Input.Key]::Escape) {
            $e.Handled = $true
            $sender.Close()
        }
    })
}

function Set-TwTheme([string]$ThemeSetting = '', [switch]$NoRedraw, [switch]$ForceHighContrast) {
    if (-not $ThemeSetting -and $script:TwSettings -and $script:TwSettings.Contains('theme')) {
        $ThemeSetting = [string]$script:TwSettings.theme
    }
    if (-not $ThemeSetting) { $ThemeSetting = 'system' }
    $isHc = [bool]$ForceHighContrast -or [Windows.SystemParameters]::HighContrast
    $effective = Resolve-TwEffectiveTheme $ThemeSetting $null $isHc
    $script:ActiveTheme = $effective
    if ($script:Brushes) { $script:Brushes.Clear() }
    if ($win -and $win.Resources) {
        if ($effective -ceq 'highcontrast') {
            $hcMap = [ordered]@{
                BgBase           = [Windows.SystemColors]::WindowBrush
                BgChrome         = [Windows.SystemColors]::ControlBrush
                Card             = [Windows.SystemColors]::WindowBrush
                CardHover        = [Windows.SystemColors]::ControlBrush
                SurfaceSecondary = [Windows.SystemColors]::ControlBrush
                SurfaceHover     = [Windows.SystemColors]::ControlLightBrush
                SurfaceMuted     = [Windows.SystemColors]::WindowBrush
                SurfaceSelected  = [Windows.SystemColors]::HighlightBrush
                SurfacePressed   = [Windows.SystemColors]::ControlDarkBrush
                Line             = [Windows.SystemColors]::WindowFrameBrush
                TextPrimary      = [Windows.SystemColors]::WindowTextBrush
                TextSecondary    = [Windows.SystemColors]::ControlTextBrush
                Muted            = [Windows.SystemColors]::GrayTextBrush
                Accent           = [Windows.SystemColors]::HighlightBrush
                PrimaryBg        = [Windows.SystemColors]::HighlightBrush
                PrimaryHover     = [Windows.SystemColors]::HighlightBrush
                PrimaryPressed   = [Windows.SystemColors]::HighlightBrush
                OnPrimary        = [Windows.SystemColors]::HighlightTextBrush
                Danger           = [Windows.SystemColors]::HotTrackBrush
                DangerBg         = [Windows.SystemColors]::ControlBrush
                DangerHover      = [Windows.SystemColors]::ControlDarkBrush
                DangerPressed    = [Windows.SystemColors]::ControlDarkBrush
                Warning          = [Windows.SystemColors]::WindowTextBrush
                WarningBg        = [Windows.SystemColors]::ControlBrush
                WarningBorder    = [Windows.SystemColors]::WindowFrameBrush
                Success          = [Windows.SystemColors]::WindowTextBrush
            }
            foreach ($k in $hcMap.Keys) { $win.Resources[$k] = $hcMap[$k] }
        } else {
            $pal = Get-TwThemePalette $effective
            $bc = if ($script:Bc) { $script:Bc } else { [Windows.Media.BrushConverter]::new() }
            foreach ($k in $pal.Keys) {
                $b = $bc.ConvertFromString($pal[$k])
                $b.Freeze()
                $win.Resources[$k] = $b
            }
        }
        $win.Background = Get-TwBrush 'BgBase'
        $win.Foreground = Get-TwBrush 'TextPrimary'
        if ($script:Workspace) { $script:Workspace.Background = Get-TwBrush 'BgBase' }
    }
    if (-not $NoRedraw -and $ui -and $ui.ContentHost) {
        Update-TwDriftBanner
        Update-TwRestartBanner
        Update-TwApplyBar
        if ($script:LastApplyResult) { Show-TwResultBanner $script:LastApplyResult }
        Show-TwPage $script:Page
    }
}

function Get-TwBrush([string]$Key) {
    if ($win -and $win.Resources -and $Key -notlike '#*') {
        $res = $win.TryFindResource($Key)
        if ($res -is [Windows.Media.Brush]) { return $res }
    }
    if (-not $script:Brushes.ContainsKey($Key)) {
        $solid = $script:Bc.ConvertFromString($Key)
        $solid.Freeze()
        $script:Brushes[$Key] = $solid
    }
    $script:Brushes[$Key]
}
function New-TwThickness([double]$L, [double]$T, [double]$R, [double]$B) { [Windows.Thickness]::new($L, $T, $R, $B) }

function New-TwTextBlock([string]$Text, [double]$Size = 14, [string]$Color = 'TextPrimary', [string]$Weight = 'Normal', [switch]$NoWrap) {
    $t = [Windows.Controls.TextBlock]::new()
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-TwBrush $Color
    $t.FontWeight = [Windows.FontWeights]::$Weight
    if ($NoWrap) { $t.TextTrimming = 'CharacterEllipsis' } else { $t.TextWrapping = 'Wrap' }
    return $t
}
function New-TwIcon([char]$Glyph, [double]$Size = 16, [string]$Color = 'TextSecondary') {
    $ic = [Windows.Controls.TextBlock]::new()
    $ic.Text = [string]$Glyph
    $ic.FontFamily = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
    $ic.FontSize = $Size
    $ic.Foreground = Get-TwBrush $Color
    $ic.VerticalAlignment = 'Center'
    return $ic
}
function New-TwCard([string]$Bg = 'Card') {
    $b = [Windows.Controls.Border]::new()
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = [Windows.CornerRadius]::new(8)
    $b.Padding = New-TwThickness 16 12 16 12; $b.Margin = New-TwThickness 0 0 0 8
    $b.BorderBrush = Get-TwBrush 'Line'; $b.BorderThickness = New-TwThickness 1 1 1 1
    return $b
}
function New-TwBadge([string]$Text, [string]$Bg = 'SurfaceSecondary', [string]$Fg = 'TextSecondary') {
    $b = [Windows.Controls.Border]::new()
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = [Windows.CornerRadius]::new(4)
    $b.Padding = New-TwThickness 8 2 8 2; $b.Margin = New-TwThickness 8 0 0 0; $b.VerticalAlignment = 'Center'
    $b.Child = New-TwTextBlock $Text 11.5 $Fg 'SemiBold' -NoWrap
    return $b
}
function New-TwButton([string]$Text, [string]$Style = 'Btn') {
    $b = [Windows.Controls.Button]::new()
    $b.Content = $Text; $b.Style = $win.FindResource($Style)
    return $b
}
function New-TwRow([object[]]$Children) {
    $p = [Windows.Controls.WrapPanel]::new()
    $p.Orientation = 'Horizontal'; $p.Margin = New-TwThickness 0 4 0 12
    foreach ($c in $Children) { [void]$p.Children.Add($c) }
    return $p
}
function New-TwGrid3 {
    $g = [Windows.Controls.Grid]::new()
    foreach ($w in @([Windows.GridLength]::Auto, ([Windows.GridLength]::new(1, 'Star')), [Windows.GridLength]::Auto)) {
        $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = $w; [void]$g.ColumnDefinitions.Add($cd)
    }
    return $g
}
function Add-TwContent($Element) { [void]$ui.ContentHost.Children.Add($Element) }
function Add-TwHeader([string]$Text) { $t = New-TwTextBlock $Text 18 'TextPrimary' 'SemiBold'; $t.Margin = New-TwThickness 0 20 0 8; Add-TwContent $t }
function Set-TwLogExpanded([bool]$Expanded) {
    if (-not $ui -or -not $ui.LogBox) { return }
    $ui.LogBox.Visibility = if ($Expanded) { 'Visible' } else { 'Collapsed' }
    if ($ui.BtnToggleLog) {
        $ui.BtnToggleLog.Content = if ($Expanded) { Get-TwText 'tools.logHide' } else { Get-TwText 'tools.logShow' }
    }
}

function New-TwMessageWindow([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    $dlg = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dlg.Owner = $win; $dlg.WindowStartupLocation = 'CenterOwner' }
    else { $dlg.WindowStartupLocation = 'CenterScreen' }
    $dlg.Title = 'Win11 Tweaker'
    $dlg.Background = Get-TwBrush 'BgBase'; $dlg.Foreground = Get-TwBrush 'TextPrimary'
    $langFont = Get-TwLanguageInfo $script:TwSettings.language
    $dlg.FontFamily = [Windows.Media.FontFamily]::new($(if ($langFont -and $langFont.Font) { $langFont.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dlg.FontSize = 14; $dlg.Width = 500; $dlg.MinWidth = 380; $dlg.SizeToContent = 'Height'
    $dlg.MaxHeight = [math]::Min(540, [Windows.SystemParameters]::WorkArea.Height)
    $dlg.ResizeMode = 'NoResize'; $dlg.ShowInTaskbar = $false
    if ($win -and $win.Resources) { $dlg.Resources = $win.Resources }
    Enable-TwDialogEsc $dlg
    $dlg.Tag = @{ Result = $(if ($Buttons -eq 'YesNo') { 'No' } else { 'OK' }) }

    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 16
    $btnRow = [Windows.Controls.StackPanel]::new()
    $btnRow.Orientation = 'Horizontal'; $btnRow.HorizontalAlignment = 'Right'; $btnRow.Margin = New-TwThickness 0 16 0 0
    if ($Buttons -eq 'YesNo') {
        $bNo = New-TwButton (Get-TwText 'dialog.no') 'Btn'
        $bNo.IsCancel = $true; $bNo.IsDefault = $true
        $bNo.Add_Click({ param($s,$e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'No'; $w.Close() })
        $bYes = New-TwButton (Get-TwText 'dialog.yes') $(if ($Icon -eq 'Warning') { 'BtnDanger' } else { 'BtnAccent' })
        $bYes.Add_Click({ param($s,$e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'Yes'; $w.Close() })
        [void]$btnRow.Children.Add($bNo); [void]$btnRow.Children.Add($bYes)
    } else {
        $bOk = New-TwButton (Get-TwText 'dialog.ok') 'BtnAccent'
        $bOk.IsDefault = $true; $bOk.IsCancel = $true
        $bOk.Add_Click({ param($s,$e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'OK'; $w.Close() })
        [void]$btnRow.Children.Add($bOk)
    }
    [Windows.Controls.DockPanel]::SetDock($btnRow, 'Bottom'); [void]$dock.Children.Add($btnRow)

    $bodyGrid = [Windows.Controls.Grid]::new()
    $c0 = [Windows.Controls.ColumnDefinition]::new(); $c0.Width = [Windows.GridLength]::Auto
    $c1 = [Windows.Controls.ColumnDefinition]::new(); $c1.Width = [Windows.GridLength]::new(1, 'Star')
    [void]$bodyGrid.ColumnDefinitions.Add($c0); [void]$bodyGrid.ColumnDefinitions.Add($c1)
    $glyph = switch ($Icon) {
        'Warning'  { [char]0xE7BA }
        'Error'    { [char]0xEA39 }
        'Question' { [char]0xE897 }
        default    { [char]0xE946 }
    }
    $gColor = switch ($Icon) {
        'Warning' { 'Warning' }
        'Error'   { 'Danger' }
        default   { 'Accent' }
    }
    $ic = New-TwIcon $glyph 22 $gColor; $ic.VerticalAlignment = 'Top'; $ic.Margin = New-TwThickness 0 2 14 0
    [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$bodyGrid.Children.Add($ic)
    $sv = [Windows.Controls.ScrollViewer]::new(); $sv.MaxHeight = 360; $sv.VerticalScrollBarVisibility = 'Auto'
    if (Get-Command Enable-TwSmoothScroll -ErrorAction SilentlyContinue) { Enable-TwSmoothScroll $sv }
    $sv.Content = New-TwTextBlock $Text 14 'TextPrimary'
    [Windows.Controls.Grid]::SetColumn($sv, 1); [void]$bodyGrid.Children.Add($sv)
    [void]$dock.Children.Add($bodyGrid)
    $dlg.Content = $dock
    return $dlg
}

function Show-TwMessage([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    if ($win -and $win.Resources -and $script:TwStrings) {
        $dlg = New-TwMessageWindow $Text $Buttons $Icon
        [void]$dlg.ShowDialog()
        return [string]$dlg.Tag.Result
    }
    if ($Buttons -eq 'YesNo') { return [string][Windows.MessageBox]::Show($win, $Text, 'Win11 Tweaker', $Buttons, $Icon, 'No') }
    return [string][Windows.MessageBox]::Show($win, $Text, 'Win11 Tweaker', $Buttons, $Icon)
}

# ------------------------------------------------------------ фоновые задания
function Set-TwBusy([bool]$Busy, [string]$Text = '', [bool]$Cancellable = $false) {
    $ui.LanguageButton.IsEnabled = -not $Busy
    $ui.BtnRefresh.IsEnabled = -not $Busy
    $ui.DriftRestore.IsEnabled = (-not $Busy) -and $script:IsAdmin
    $ui.ContentHost.IsEnabled = (-not $Busy) -and [bool]$script:State
    if ($ui.BtnApplyCancel) { $ui.BtnApplyCancel.IsEnabled = (-not $Busy) -and $script:IsAdmin }
    if ($ui.BtnApplyCommit) { $ui.BtnApplyCommit.IsEnabled = (-not $Busy) -and $script:IsAdmin -and ($script:Pending.Count -gt 0) }
    if ($ui.BtnApplyDetails) { $ui.BtnApplyDetails.IsEnabled = -not $Busy }
    if ($ui.BtnRestartNow) { $ui.BtnRestartNow.IsEnabled = -not $Busy }
    if ($ui.BtnResultExplorer) { $ui.BtnResultExplorer.IsEnabled = -not $Busy }
    if ($ui.BtnCancelJob) {
        $ui.BtnCancelJob.Visibility = if ($Busy -and $Cancellable) { 'Visible' } else { 'Collapsed' }
        $ui.BtnCancelJob.IsEnabled = ($Busy -and $Cancellable)
    }
    if ($Busy) { $ui.StatusText.Text = "$Text…"; $ui.Progress.IsIndeterminate = $true }
    else { $ui.StatusText.Text = (Get-TwText 'ready'); $ui.Progress.IsIndeterminate = $false; $ui.Progress.Value = 0 }
}

function Start-TwJob([string]$Title, [string]$Code, [hashtable]$Vars = @{}, [scriptblock]$OnDone = $null, [switch]$Cancellable) {
    if ($script:Job) { [void](Show-TwMessage (Get-TwText 'tools.wait')); return }
    if ($script:JobCancel) { try { $script:JobCancel.Dispose() } catch {}; $script:JobCancel = $null }
    $script:JobCancel = [System.Threading.CancellationTokenSource]::new()
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('TwQueue', $script:Queue)
    $rs.SessionStateProxy.SetVariable('TwSessionSettings', $script:TwSettings)
    $rs.SessionStateProxy.SetVariable('TwSessionRoot', $script:TwDataRoot)
    $rs.SessionStateProxy.SetVariable('TwAppDir', $AppDir)
    $rs.SessionStateProxy.SetVariable('TwCancelToken', $script:JobCancel.Token)
    if (-not $SelfTest) { $rs.SessionStateProxy.SetVariable('TwLogPath', $script:GuiLog) }
    $rs.SessionStateProxy.SetVariable('TwSystemInfo', $script:TwSystemInfo)
    foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $boot = @'
$clock = [Diagnostics.Stopwatch]::StartNew()
if ($TwRefresh) {
    . (Join-Path $TwAppDir 'Refresh.ps1')
    $inventoryReader = Start-TwStateReaders
}
. (Join-Path $TwAppDir 'Core.ps1')
if ($TwStartup) {
    $coreMs = $clock.ElapsedMilliseconds
    Initialize-TwSettings -DeferVolumes:(-not $TwStartup.Drive) -Writable:$TwStartup.Writable
    Set-TwLaunchOptions $TwStartup.Language $TwStartup.Drive
    if ($TwStartup.Writable) { $TwLogPath = Join-Path $script:TwLogDir ('gui-' + (Get-Date -Format 'yyyy-MM-dd') + '.log') }
    # Publish a separate settings dictionary. Catalog filtering changes the worker copy.
    $copy = [ordered]@{}
    foreach ($key in $script:TwSettings.Keys) { $copy[$key] = $script:TwSettings[$key] }
    $TwStartup.Ready = @{ Settings=$copy; Root=$script:TwDataRoot; Log=$TwLogPath; Core=$coreMs; Init=$clock.ElapsedMilliseconds-$coreMs }
} else {
    $script:TwSettings = [ordered]@{}
    foreach ($key in $TwSessionSettings.Keys) { $script:TwSettings[$key] = $TwSessionSettings[$key] }
    if ($TwRequest.Exe) { $script:TwSettings.powerThrottleExe = $TwRequest.Exe }
    Set-TwDataPaths $TwSessionRoot
}
. (Join-Path $TwAppDir 'Catalog.ps1')
Sync-TwCustomTweaks $script:TwCatalog
. (Join-Path $TwAppDir 'Presets.ps1')
if (-not $TwRefresh) {
    . (Join-Path $TwAppDir 'Repair.ps1')
    . (Join-Path $TwAppDir 'Changes.ps1')
    . (Join-Path $TwAppDir 'History.ps1')
    . (Join-Path $TwAppDir 'Metrics.ps1')
    . (Join-Path $TwAppDir 'Profiles.ps1')
    . (Join-Path $TwAppDir 'Options.ps1')
    . (Join-Path $TwAppDir 'Health.ps1')
    . (Join-Path $TwAppDir 'Apps.ps1')
}
. (Join-Path $TwAppDir 'Cleanup.ps1')
. (Join-Path $TwAppDir 'Mover.ps1')
Set-TwLog -File $TwLogPath -Queue $TwQueue
$issues = @(Test-TwCatalog $script:TwCatalog)
if ($issues.Count) { throw ($issues -join ', ') }
$presetIssues = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
if ($presetIssues.Count) { throw ($presetIssues -join ', ') }
'@
    $boot += [Environment]::NewLine
    $end = ' } finally { if ($inventoryReader) { $inventoryReader.PS.Dispose() } }'
    $null = $ps.AddScript('try { ' + $boot + $Code + [Environment]::NewLine + $end, $false)
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); OnDone = $OnDone; Title = $Title }
    if ($ui) { Set-TwBusy $true $Title ([bool]$Cancellable) }
}

$script:StatusCode = @'
$times = [ordered]@{ Boot = $clock.ElapsedMilliseconds }
$clock.Restart()
$tw = @{}
Initialize-TwStateCache
$volumes = @(Get-TwTargetVolumes)
$times.DrivesSvc = $clock.ElapsedMilliseconds; $clock.Restart()
# Read the two Defender providers directly. Only Apply loads the management cmdlets.
$ns = 'root\Microsoft\Windows\Defender'
$script:TwCache.Defender = Get-CimInstance -Namespace $ns -ClassName MSFT_MpComputerStatus -Property RealTimeProtectionEnabled,BehaviorMonitorEnabled -ErrorAction SilentlyContinue
$script:TwCache.DefenderReady = $null -ne $script:TwCache.Defender.RealTimeProtectionEnabled
$script:TwCache.Cloud = (Get-CimInstance -Namespace $ns -ClassName MSFT_MpPreference -Property MAPSReporting -ErrorAction SilentlyContinue).MAPSReporting
$script:TwCache.CloudReady = $null -ne $script:TwCache.Cloud
$times.Defender = $clock.ElapsedMilliseconds; $clock.Restart()
$sysInfo = Get-TwSystemInfo
$gamingApps = @(Get-TwGamingSignals)
$suggestion = Get-TwPresetSuggestion -SystemInfo $sysInfo -GamingApps $gamingApps
$times.Hardware = $clock.ElapsedMilliseconds; $clock.Restart()
foreach ($item in $script:TwCatalog) {
    if (-not ($item.Appx -or $item.Task -or $item.EnableOnly -or $item.Id -eq 'perf.bgsmart')) {
        $tw[$item.Id] = Get-TwTweakState $item
    }
}
$times.BaseTweaks = $clock.ElapsedMilliseconds; $clock.Restart()
$inventory = $inventoryReader.PS.EndInvoke($inventoryReader.Pending)[0]
if (-not $inventory) { throw ($inventoryReader.PS.Streams.Error -join ', ') }
foreach ($key in $inventory.Cache.Keys) { $script:TwCache[$key] = $inventory.Cache[$key] }
foreach ($key in $inventory.Times.Keys) { $times[$key] = $inventory.Times[$key] }
$times.Wait = $clock.ElapsedMilliseconds; $clock.Restart()
$target = Get-TwTargetDrive $volumes $script:TwSettings.targetDrive
$script:TwSettings.targetDrive = $target
Sync-TwCustomTweaks $script:TwCatalog
foreach ($t in $script:TwCatalog) {
    if (-not $tw.ContainsKey($t.Id)) {
        $startMs = $clock.ElapsedMilliseconds
        $tw[$t.Id] = Get-TwTweakState $t
        $elapsed = $clock.ElapsedMilliseconds - $startMs
        if ($elapsed -gt 50) { $times[$t.Id] = $elapsed }
    }
}
$times.Tweaks = $clock.ElapsedMilliseconds; $clock.Restart()
$mv = @{}; foreach ($m in $script:TwMoves) { $mv[$m.Id] = Get-TwMoveState $m }
$vol = [IO.DriveInfo]::new($env:SystemDrive)
$times.Moves = $clock.ElapsedMilliseconds; $clock.Restart()
$guard = @(Get-TwGuardStatus)
$times.Guard = $clock.ElapsedMilliseconds; $clock.Restart()
$startup = @(Get-TwStartupItems)
$times.Startup = $clock.ElapsedMilliseconds
$drift = @(Get-TwDrift $tw)
$updated = $drift.Count -gt 0 -and (Test-TwRecentUpdate)
$pendingRestart = Get-TwPendingRestart
# Do not send script blocks tied to the worker runspace back to WPF.
$display = foreach ($item in $script:TwCatalog) {
    [pscustomobject]@{
        Id = $item.Id; Cat = $item.Cat; Name = $item.Name; Desc = $item.Desc; Why = $item.Why; Tags = $item.Tags
        Rec = $item.Rec; Risk = $item.Risk; Reboot = $item.Reboot; Impact = $item.Impact
        Os = $item.Os; MinBuild = $item.MinBuild; MaxBuild = $item.MaxBuild
        NoPreset = [bool]$item.NoPreset; EnableOnly = [bool]$item.EnableOnly; ConfirmOnly = [bool]$item.ConfirmOnly; Appx = $item.Appx
        Level = $item.Level; What = $item.What; Affects = $item.Affects
    }
}
[pscustomobject]@{
    Catalog = $display; Categories = $script:TwCategories
    Tweaks = $tw; Moves = $mv; Guard = $guard; Startup = $startup; Timings = $times
    FreeSystem = $vol.AvailableFreeSpace; SizeSystem = $vol.TotalSize
    Volumes = $volumes; Target = $target; Sys = $sysInfo
    GamingApps = $gamingApps; Suggestion = $suggestion; Drift = $drift; Updated = $updated; PendingRestart = $pendingRestart
}
'@

function Update-TwMoveNavigation {
    foreach ($nav in $ui.NavList.Items) {
        if ($nav.Tag -ne 'move') { continue }
        $nav.IsEnabled = $script:TwVolumes.Count -gt 0
        $nav.Opacity = if ($nav.IsEnabled) { 1.0 } else { 0.55 }
        $nav.ToolTip = if ($nav.IsEnabled) { $null } else { Get-TwText 'move.none' }
        [Windows.Controls.ToolTipService]::SetShowOnDisabled($nav, $true)
    }
}

function Update-TwState($Startup = $null) {
    $title = if (-not $Startup) { Get-TwText 'tools.loading' }
    Start-TwJob $title $script:StatusCode @{ TwRefresh = $true; TwStartup = $Startup } {
        param($r)
        if (-not $r -or -not $r.Sys) {
            if ($MeasureStartup) { $win.Close() }
            return
        }
        $pageWatch = [Diagnostics.Stopwatch]::StartNew()
        $script:TwCatalog = $r.Catalog
        Sync-TwCustomTweaks $script:TwCatalog
        $script:TwCategories = $r.Categories
        $script:TwSystemInfo = $r.Sys
        $script:State = $r
        $script:TwVolumes = @($r.Volumes)
        Update-TwMoveNavigation
        $target = $r.Target
        if ($target -ne $script:TwSettings.targetDrive) {
            $script:TwSettings.targetDrive = $target
            $script:MoveSel = @{}
            if (-not $SelfTest) {
                try { Save-TwSettings } catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
            }
        }
        Update-TwDisk
        Update-TwDriftBanner
        $script:PendingRestart = if ($r.PSObject.Properties['PendingRestart']) { $r.PendingRestart } else { $null }
        Update-TwRestartBanner
        Sync-TwPendingWithState
        Set-TwBusy $false
        Show-TwPage $script:Page
        $initial = $script:StartupWatch.IsRunning
        if ($initial) {
            $script:StartupWatch.Stop()
            $script:State.Timings['Shell'] = $shellMs
            $script:State.Timings['Show'] = $showMs
            $script:State.Timings['WorkerStart'] = $script:WorkerMs
            $script:State.Timings['Layout'] = $script:LayoutMs - $script:WorkerMs
            $script:State.Timings['Core'] = $ready.Core
            $script:State.Timings['Settings'] = $ready.Init
            $script:State.Timings['Job'] = $script:JobMs - $script:WorkerMs
            $script:State.Timings['Modules'] = $script:ModulesMs - $script:ControlsMs
            $script:State.Timings['Theme'] = $script:ThemeMs - $script:JobMs
            $script:State.Timings['Controls'] = $script:ControlsMs - $script:ThemeMs
            $script:State.Timings['Nav'] = $script:NavMs - $script:ModulesMs
            $script:State.Timings['Arrange'] = $script:LayoutMs - $script:NavMs
        }
        $script:State.Timings['Page'] = $pageWatch.ElapsedMilliseconds
        $blocks = foreach ($pair in $script:State.Timings.GetEnumerator()) { "$($pair.Key)=$($pair.Value)" }
        $script:RefreshText = (Get-TwText 'tools.refreshMs') -f ($blocks -join ' ')
        if (-not $SelfTest) { Write-TwLog $script:RefreshText }
        if ($initial) {
            Write-TwLog ((Get-TwText 'tools.stateTime') -f $script:StartupWatch.ElapsedMilliseconds)
            if ($MeasureStartup) {
                $script:InitialRefreshText = $script:RefreshText
                $script:RefreshWatch = [Diagnostics.Stopwatch]::StartNew()
                Update-TwState
                return
            }
        } elseif ($MeasureStartup) {
            $script:RefreshWatch.Stop()
            $win.Close()
            return
        }
        if (-not $SelfTest -and -not $MeasureStartup -and -not $script:WizardShown -and -not $script:TwSettings.wizardCompleted) {
            $script:WizardShown = $true
            Show-TwWizard
        }
        if (-not $SelfTest -and -not $script:MaintenanceStarted -and -not $script:Job) {
            $script:MaintenanceStarted = $true
            Start-TwMaintenance
        }
    }
}

function Update-TwDisk {
    if (-not $script:State) { return }
    $f = $script:State.FreeSystem; $s = $script:State.SizeSystem
    $ui.DiskText.Text = (Get-TwText 'tools.capacity') -f (Format-TwSize $f), (Format-TwSize $s)
    if ($s -gt 0) { $ui.DiskBar.Value = [math]::Round(100 * ($s - $f) / $s) }
}

function Get-TwItemState([string]$Id) { if ($script:State) { return $script:State.Tweaks[$Id] } return $null }

# ------------------------------------------------------------ страницы
function New-TwWhyToolTip($Item) {
    $tip = [Windows.Controls.ToolTip]::new()
    $sp = [Windows.Controls.StackPanel]::new()
    $sp.MaxWidth = 460
    $whyLine = '{0} {1}' -f (Get-TwText 'filter.whyPrefix'), ([string]$Item.Why)
    [void]$sp.Children.Add((New-TwTextBlock $whyLine 12.5 'TextPrimary'))
    if ($Item.PSObject.Properties['Impact'] -or ($Item -is [hashtable] -and $Item.ContainsKey('Impact'))) {
        if ($Item.Impact -and $Item.Risk -and $Item.Os -and $Item.Reboot) {
            $meta = '{0}  ·  {1}: {2}  ·  {3}: {4}  ·  OS: {5}' -f $Item.Id,
                (Get-TwText 'filter.impactLabel'), (Get-TwText ('impact.' + $Item.Impact)),
                (Get-TwText 'filter.riskLabel'), (Get-TwText ('risk.' + $Item.Risk)), $Item.Os
            $mt = New-TwTextBlock $meta 11.5 'Muted'
            $mt.Margin = New-TwThickness 0 4 0 0
            [void]$sp.Children.Add($mt)
        }
    }
    $tip.Content = $sp
    return $tip
}

function Set-TwElementWhy($Element, $Item) {
    if (-not $Element -or -not $Item -or -not $Item.Why) { return }
    $Element.ToolTip = New-TwWhyToolTip $Item
    [Windows.Controls.ToolTipService]::SetShowOnDisabled($Element, $true)
    [Windows.Controls.ToolTipService]::SetShowDuration($Element, 20000)
}

function Select-TwThrottleExe([switch]$Preview) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = (Get-TwText 'plan.exe') + '|*.exe'
    $dlg.Title = Get-TwText 'game.powerthrottle.pickTitle'
    if ($script:TwSettings.powerThrottleExe -and (Test-Path -LiteralPath $script:TwSettings.powerThrottleExe -PathType Leaf)) {
        $dlg.InitialDirectory = Split-Path -Parent $script:TwSettings.powerThrottleExe
        $dlg.FileName = Split-Path -Leaf $script:TwSettings.powerThrottleExe
    }
    if ($dlg.ShowDialog($win) -ne $true -or -not $dlg.FileName) { return $false }
    if ($Preview) { return $dlg.FileName }
    $script:TwSettings.powerThrottleExe = $dlg.FileName
    if (-not $SelfTest) {
        try { Save-TwSettings } catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
    }
    return $true
}

function New-TwDetailsToggle([string]$DescText, [string]$WhyText = '', [string]$TechId = '') {
    $wrap = [Windows.Controls.StackPanel]::new()
    $wrap.Margin = New-TwThickness 0 4 0 0
    $btn = [Windows.Controls.Button]::new()
    $btn.Content = Get-TwText 'ui.moreDetails'
    $btn.Foreground = Get-TwBrush 'Accent'
    $btn.Background = [Windows.Media.Brushes]::Transparent
    $btn.BorderThickness = New-TwThickness 0 0 0 0
    $btn.Padding = New-TwThickness 0 2 0 2
    $btn.FontSize = 12
    $btn.HorizontalAlignment = 'Left'
    $btn.Cursor = [Windows.Input.Cursors]::Hand

    $box = [Windows.Controls.Border]::new()
    $box.Background = Get-TwBrush 'SurfaceMuted'
    $box.BorderBrush = Get-TwBrush 'Line'
    $box.BorderThickness = New-TwThickness 1 1 1 1
    $box.CornerRadius = [Windows.CornerRadius]::new(4)
    $box.Padding = New-TwThickness 12 8 12 8
    $box.Margin = New-TwThickness 0 6 0 0
    $box.Visibility = 'Collapsed'
    $sp = [Windows.Controls.StackPanel]::new()
    if ($DescText) { [void]$sp.Children.Add((New-TwTextBlock $DescText 12 'TextSecondary')) }
    if ($WhyText) {
        $wt = New-TwTextBlock $WhyText 12 'Muted'
        if ($DescText) { $wt.Margin = New-TwThickness 0 4 0 0 }
        [void]$sp.Children.Add($wt)
    }
    if ($TechId) {
        $it = New-TwTextBlock $TechId 11.5 'Muted'
        $it.Margin = New-TwThickness 0 4 0 0
        [void]$sp.Children.Add($it)
    }
    $box.Child = $sp
    $btn.Tag = $box
    $btn.Add_Click({
        param($s, $e)
        $target = $s.Tag
        if ($target.Visibility -eq 'Visible') {
            $target.Visibility = 'Collapsed'
            $s.Content = Get-TwText 'ui.moreDetails'
        } else {
            $target.Visibility = 'Visible'
            $s.Content = Get-TwText 'ui.hideDetails'
        }
    })
    [void]$wrap.Children.Add($btn)
    [void]$wrap.Children.Add($box)
    return $wrap
}

function Get-TwPendingRestartNeed {
    if (-not $script:Pending -or -not $script:Pending.Count -or -not $script:TwCatalog) { return 'None' }
    $byId = @{}
    foreach ($it in $script:TwCatalog) { $byId[$it.Id] = $it }
    $needs = @(foreach ($id in $script:Pending.Keys) {
        if ($byId.ContainsKey($id) -and $byId[$id].Reboot) { [string]$byId[$id].Reboot }
    })
    return (Merge-TwRestartNeed $needs)
}

function Set-TwPendingChange([string]$Id, [string]$Target) {
    if (-not $Id) { return }
    $cur = Get-TwItemState $Id
    if ($cur -eq 'NA') {
        if ($script:Pending.Contains($Id)) { $script:Pending.Remove($Id) }
        return
    }
    if ($Target -eq $cur) {
        if ($script:Pending.Contains($Id)) { $script:Pending.Remove($Id) }
    } elseif ($Target -in 'On', 'Off') {
        $script:Pending[$Id] = $Target
    }
    if (-not $script:Pending.Contains('game.powerthrottle')) { $script:PendingExe = $null }
    if (-not $script:Pending.Count) {
        $script:PendingMeta = $null
        $script:PendingExpanded = $false
    }
}

function Clear-TwPending {
    $ids = if ($script:Pending) { @($script:Pending.Keys) } else { @() }
    if ($script:Pending) { $script:Pending.Clear() }
    if ($script:PendingApps) { $script:PendingApps.Clear() }
    $script:PendingExe = $null
    $script:PendingMeta = $null
    $script:PendingExpanded = $false
    foreach ($id in $ids) { Update-TwTweakRowVisual $id }
    Update-TwApplyBar
    if ($script:Page -eq 'software') { Show-TwPage 'software' }
}

function Sync-TwPendingWithState {
    if (-not $script:Pending -or -not $script:Pending.Count) { Update-TwApplyBar; return }
    $byId = @{}
    foreach ($it in @($script:TwCatalog)) { $byId[$it.Id] = $it }
    foreach ($id in @($script:Pending.Keys)) {
        $st = Get-TwItemState $id
        if (-not $byId.ContainsKey($id) -or $st -eq 'NA') {
            $label = if ($byId.ContainsKey($id) -and $byId[$id].Name) { $byId[$id].Name } else { $id }
            $script:Pending.Remove($id)
            Write-TwLog ((Get-TwText 'pending.removedNa') -f $label) 'WARN'
        } elseif ($st -eq $script:Pending[$id]) {
            $script:Pending.Remove($id)
        }
    }
    if (-not $script:Pending.Contains('game.powerthrottle')) { $script:PendingExe = $null }
    if (-not $script:Pending.Count) {
        $script:PendingMeta = $null
        $script:PendingExpanded = $false
    }
    Update-TwApplyBar
}

function Update-TwTweakRowVisual([string]$Id) {
    if (-not $script:TweakRowControls -or -not $script:TweakRowControls.ContainsKey($Id)) { return }
    $row = $script:TweakRowControls[$Id]
    $state = Get-TwItemState $Id
    $isPending = $script:Pending.Contains($Id)
    $card = $row.Card
    $st = $row.Status
    $cb = $row.Switch
    $swBorder = $row.SwitchBorder
    if ($isPending) {
        $target = [string]$script:Pending[$Id]
        $cb.IsChecked = ($target -eq 'On')
        $st.Text = Get-TwText $(if ($target -eq 'On') { 'pending.willEnable' } else { 'pending.willDisable' })
        $st.Foreground = Get-TwBrush 'Accent'
        $st.FontWeight = [Windows.FontWeights]::SemiBold
        $swBorder.BorderBrush = Get-TwBrush 'Accent'
        $card.Background = Get-TwBrush 'SurfaceSelected'
        if (-not $row.Flat) { $card.BorderBrush = Get-TwBrush 'Accent' }
    } else {
        switch ($state) {
            'On'      { $cb.IsChecked = $true; $st.Text = Get-TwText 'state.on'; $st.Foreground = Get-TwBrush 'TextSecondary' }
            'Partial' { $cb.IsChecked = $null; $st.Text = Get-TwText 'state.partial'; $st.Foreground = Get-TwBrush 'Warning' }
            'Off'     { $cb.IsChecked = $false; $st.Text = Get-TwText 'state.off'; $st.Foreground = Get-TwBrush 'Muted' }
            'NA'      { $cb.IsChecked = $false; $st.Text = Get-TwText 'state.na'; $st.Foreground = Get-TwBrush 'Muted' }
            default   { $cb.IsChecked = $false; $st.Text = '…'; $st.Foreground = Get-TwBrush 'Muted' }
        }
        $st.FontWeight = [Windows.FontWeights]::Normal
        $swBorder.BorderBrush = [Windows.Media.Brushes]::Transparent
        $card.Background = if ($row.Flat) { [Windows.Media.Brushes]::Transparent } else { Get-TwBrush 'Card' }
        $card.BorderBrush = Get-TwBrush 'Line'
    }
    if ($row.Item -and $cb) {
        Set-TwAutomationName $cb "$($row.Item.Name) — $($st.Text)"
    }
}

function Update-TwApplyBar {
    if (-not $ui -or -not $ui.ApplyBar) { return }
    $tweakCount = if ($script:Pending) { $script:Pending.Count } else { 0 }
    $appCount = if ($script:PendingApps) { $script:PendingApps.Count } else { 0 }
    $totalCount = $tweakCount + $appCount
    if ($totalCount -eq 0 -or ($tweakCount -gt 0 -and -not $script:IsAdmin -and $appCount -eq 0)) {
        $ui.ApplyBar.Visibility = 'Collapsed'
        if ($ui.ApplyDetailsWrap) { $ui.ApplyDetailsWrap.Visibility = 'Collapsed' }
        return
    }
    $ui.ApplyBar.Visibility = 'Visible'
    $countParts = [Collections.Generic.List[string]]::new()
    if ($tweakCount -gt 0) { $countParts.Add(((Get-TwText 'pending.count') -f $tweakCount)) }
    if ($appCount -gt 0) { $countParts.Add(((Get-TwText 'pending.appsCount') -f $appCount)) }
    $ui.ApplyCountText.Text = $countParts -join '  ·  '
    $ui.BtnApplyCancel.Content = Get-TwText 'pending.cancelAll'
    $ui.BtnApplyCommit.Content = (Get-TwText 'pending.applyBtn') -f $totalCount
    $canCommit = (-not [bool]$script:Job) -and ($tweakCount -eq 0 -or $script:IsAdmin)
    $ui.BtnApplyCommit.IsEnabled = $canCommit
    $ui.BtnApplyCancel.IsEnabled = (-not [bool]$script:Job)
    $ui.BtnApplyDetails.Content = Get-TwText $(if ($script:PendingExpanded) { 'pending.hideDetails' } else { 'pending.showDetails' })

    $need = Get-TwPendingRestartNeed
    $hintParts = [Collections.Generic.List[string]]::new()
    switch ($need) {
        'Reboot'   { $hintParts.Add((Get-TwText 'pending.needReboot')) }
        'Logoff'   { $hintParts.Add((Get-TwText 'pending.needLogoff')) }
        'Explorer' { $hintParts.Add((Get-TwText 'pending.needExplorer')) }
    }
    if ($script:PendingMeta -and $script:PendingMeta.HintKey) {
        $hintParts.Add((Get-TwText ([string]$script:PendingMeta.HintKey)))
    } elseif ($script:PendingMeta -and $script:PendingMeta.HintText) {
        $hintParts.Add([string]$script:PendingMeta.HintText)
    }
    if ($hintParts.Count -gt 0) {
        $ui.ApplyHintText.Text = $hintParts -join '  ·  '
        $ui.ApplyHintText.Foreground = if ($need -ne 'None') { Get-TwBrush 'Warning' } else { Get-TwBrush 'TextSecondary' }
        $ui.ApplyHintText.Visibility = 'Visible'
    } else {
        $ui.ApplyHintText.Text = ''
        $ui.ApplyHintText.Visibility = 'Collapsed'
    }

    if ($script:PendingExpanded) {
        $ui.ApplyDetailsList.Children.Clear()
        $byId = @{}
        foreach ($it in @($script:TwCatalog)) { $byId[$it.Id] = $it }
        $enLabel = Get-TwText 'pending.actionEnable'
        $disLabel = Get-TwText 'pending.actionDisable'
        foreach ($id in $script:Pending.Keys) {
            $tName = if ($byId.ContainsKey($id) -and $byId[$id].Name) { $byId[$id].Name } else { $id }
            $act = if ($script:Pending[$id] -eq 'On') { $enLabel } else { $disLabel }
            $row = [Windows.Controls.DockPanel]::new(); $row.Margin = New-TwThickness 0 2 0 2
            $actBadge = New-TwBadge $act 'SurfaceSecondary' $(if ($script:Pending[$id] -eq 'On') { 'Accent' } else { 'TextSecondary' })
            [Windows.Controls.DockPanel]::SetDock($actBadge, 'Right')
            [void]$row.Children.Add($actBadge)
            [void]$row.Children.Add((New-TwTextBlock $tName 12.5 'TextPrimary'))
            [void]$ui.ApplyDetailsList.Children.Add($row)
        }
        if ($appCount -gt 0) {
            $appHdr = New-TwTextBlock ((Get-TwText 'pending.appsSection') -f $appCount) 12.5 'Accent' 'SemiBold'
            $appHdr.Margin = New-TwThickness 0 $(if ($tweakCount -gt 0) { 8 } else { 2 }) 0 4
            [void]$ui.ApplyDetailsList.Children.Add($appHdr)
            foreach ($aid in $script:PendingApps.Keys) {
                $appObj = $script:PendingApps[$aid]
                $aName = if ($appObj -and $appObj.Name) { $appObj.Name } else { [string]$aid }
                $row = [Windows.Controls.DockPanel]::new(); $row.Margin = New-TwThickness 0 2 0 2
                $idBadge = New-TwBadge ([string]$aid) 'SurfaceSecondary' 'TextSecondary'
                [Windows.Controls.DockPanel]::SetDock($idBadge, 'Right')
                [void]$row.Children.Add($idBadge)
                [void]$row.Children.Add((New-TwTextBlock $aName 12.5 'TextPrimary'))
                [void]$ui.ApplyDetailsList.Children.Add($row)
            }
        }
        if ($script:PendingMeta -and $script:PendingMeta.Skipped -and $script:PendingMeta.Skipped.Count -gt 0) {
            $skipNames = @($script:PendingMeta.Skipped | ForEach-Object { if ($_.Name) { $_.Name } else { [string]$_ } })
            $skipHdr = New-TwTextBlock (((Get-TwText 'preset.skippedHeader') -f $skipNames.Count) + ': ' + ($skipNames -join ', ')) 12 'Muted'
            $skipHdr.Margin = New-TwThickness 0 6 0 0
            [void]$ui.ApplyDetailsList.Children.Add($skipHdr)
        }
        $ui.ApplyDetailsWrap.Visibility = 'Visible'
    } else {
        $ui.ApplyDetailsWrap.Visibility = 'Collapsed'
    }
}

function New-TwTweakRow($t, [switch]$Flat, [switch]$LastRow) {
    $state = Get-TwItemState $t.Id
    if ($Flat) {
        $card = [Windows.Controls.Border]::new()
        $card.Background = [Windows.Media.Brushes]::Transparent
        $card.Padding = New-TwThickness 16 12 16 12
        $card.BorderBrush = Get-TwBrush 'Line'
        $card.BorderThickness = if ($LastRow) { New-TwThickness 0 0 0 0 } else { New-TwThickness 0 0 0 1 }
    } else {
        $card = New-TwCard
    }
    $g = New-TwGrid3
    $isBasic = Test-TwBasicMode
    if (-not $isBasic) { Set-TwElementWhy $card $t }

    $txt = [Windows.Controls.StackPanel]::new()
    $titleRow = [Windows.Controls.WrapPanel]::new()
    $name = New-TwTextBlock $t.Name 14 'TextPrimary' 'SemiBold'
    [void]$titleRow.Children.Add($name)

    $badges = New-Object System.Collections.Generic.List[object]
    switch ($t.Reboot) {
        'Logoff'   { $badges.Add((New-TwBadge (Get-TwText 'badge.logoff') 'SurfaceSecondary' 'TextSecondary')) }
        'Reboot'   { $badges.Add((New-TwBadge (Get-TwText 'badge.restart') 'SurfaceSecondary' 'TextSecondary')) }
        'Explorer' { $badges.Add((New-TwBadge (Get-TwText 'badge.explorer') 'SurfaceSecondary' 'TextSecondary')) }
    }
    if ($badges.Count -lt 2) {
        if ($t.Risk -eq 'Security') { $badges.Add((New-TwBadge (Get-TwText 'badge.sec') 'SurfaceSecondary' 'TextSecondary')) }
        elseif ($t.Risk -eq 'Caution') { $badges.Add((New-TwBadge (Get-TwText 'badge.caution') 'WarningBg' 'Warning')) }
        elseif ($t.Level -eq 'Advanced' -and -not $isBasic) { $badges.Add((New-TwBadge (Get-TwText 'badge.advanced') 'SurfaceSecondary' 'TextSecondary')) }
        elseif ($t.Rec -and $badges.Count -eq 0) { $badges.Add((New-TwBadge (Get-TwText 'badge.rec') 'SurfaceSecondary' 'TextSecondary')) }
    }
    foreach ($bg in $badges) { [void]$titleRow.Children.Add($bg) }
    [void]$txt.Children.Add($titleRow)

    $whatText = if ($t.What) { $t.What } else { $t.Desc }
    $shownExe = if ($script:PendingExe) { $script:PendingExe } else { $script:TwSettings.powerThrottleExe }
    if ($t.Id -eq 'game.powerthrottle' -and $shownExe) {
        $whatText += '  [' + (Split-Path -Leaf $shownExe) + ']'
    }
    $whatTb = New-TwTextBlock $whatText 13.5 'TextSecondary'; $whatTb.Margin = New-TwThickness 0 4 0 0
    [void]$txt.Children.Add($whatTb)
    if ($t.Affects) {
        $affTb = New-TwTextBlock $t.Affects 12 'Muted'; $affTb.Margin = New-TwThickness 0 2 0 0
        [void]$txt.Children.Add($affTb)
    }
    [void]$txt.Children.Add((New-TwDetailsToggle $t.Desc $t.Why $t.Id))
    [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)

    $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.Margin = New-TwThickness 16 0 0 0; $right.VerticalAlignment = 'Center'
    if ($t.Id -eq 'game.powerthrottle') {
        $btnExe = New-TwButton (Get-TwText 'game.powerthrottle.pick') 'Btn'
        $btnExe.Padding = New-TwThickness 10 4 10 4; $btnExe.FontSize = 12; $btnExe.Margin = New-TwThickness 0 0 12 0; $btnExe.IsEnabled = $script:IsAdmin
        $btnExe.Add_Click({
            if (Select-TwThrottleExe) { Update-TwState }
        })
        [void]$right.Children.Add($btnExe)
    }
    $st = switch ($state) {
        'On'      { New-TwTextBlock (Get-TwText 'state.on') 12 'TextSecondary' -NoWrap }
        'Partial' { New-TwTextBlock (Get-TwText 'state.partial') 12 'Warning' -NoWrap }
        'Off'     { New-TwTextBlock (Get-TwText 'state.off') 12 'Muted' -NoWrap }
        'NA'      { New-TwTextBlock (Get-TwText 'state.na') 12 'Muted' -NoWrap }
        default   { New-TwTextBlock '…' 12 'Muted' -NoWrap }
    }
    $st.Margin = New-TwThickness 0 0 12 0; $st.MinWidth = 76; $st.TextAlignment = 'Right'; $st.VerticalAlignment = 'Center'
    [void]$right.Children.Add($st)

    $cb = New-Object Windows.Controls.CheckBox
    $cb.Style = $win.FindResource('Switch'); $cb.VerticalAlignment = 'Center'; $cb.Tag = $t.Id
    Enable-TwSwitchKeys $cb
    Set-TwAutomationName $cb "$($t.Name) — $($st.Text)"
    switch ($state) {
        'On'      { $cb.IsChecked = $true }
        'Partial' { $cb.IsChecked = $null }
        'Off'     { $cb.IsChecked = $false }
        default   { $cb.IsChecked = $false; $cb.IsEnabled = $false }
    }
    if (-not $script:IsAdmin -or ($t.EnableOnly -and $state -eq 'On')) { $cb.IsEnabled = $false }
    $cb.Add_Click({ param($s, $e) try { Invoke-TwToggle $s } catch { Write-TwLog "UI: $($_.Exception.Message)" 'ERR' } })
    $swBorder = [Windows.Controls.Border]::new()
    $swBorder.CornerRadius = [Windows.CornerRadius]::new(13)
    $swBorder.BorderThickness = New-TwThickness 1.5 1.5 1.5 1.5
    $swBorder.Padding = New-TwThickness 2 2 2 2
    $swBorder.BorderBrush = [Windows.Media.Brushes]::Transparent
    $swBorder.VerticalAlignment = 'Center'
    $swBorder.Child = $cb
    [void]$right.Children.Add($swBorder)

    [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
    $card.Child = $g
    $script:TweakRowControls[$t.Id] = @{ Card = $card; Status = $st; Switch = $cb; SwitchBorder = $swBorder; Flat = [bool]$Flat; LastRow = [bool]$LastRow; Item = $t }
    Update-TwTweakRowVisual $t.Id
    return $card
}

function Add-TwTweakList([object[]]$Items) {
    if ($Items.Count -gt 10) {
        $container = New-TwCard 'Card'
        $container.Padding = New-TwThickness 0 0 0 0
        $stack = [Windows.Controls.StackPanel]::new()
        for ($i = 0; $i -lt $Items.Count; $i++) {
            [void]$stack.Children.Add((New-TwTweakRow $Items[$i] -Flat -LastRow:($i -eq ($Items.Count - 1))))
        }
        $container.Child = $stack
        Add-TwContent $container
    } else {
        foreach ($t in $Items) { Add-TwContent (New-TwTweakRow $t) }
    }
}

function Invoke-TwToggle($cb) {
    if (-not $script:IsAdmin) { return }
    $t = $script:TwCatalog | Where-Object { $_.Id -eq $cb.Tag } | Select-Object -First 1
    if (-not $t) { return }
    $cur = Get-TwItemState $t.Id
    if ($cur -eq 'NA') { return }
    if ($script:Pending.Contains($t.Id)) {
        $script:Pending.Remove($t.Id)
        if ($t.Id -eq 'game.powerthrottle') { $script:PendingExe = $null }
        if (-not $script:Pending.Count) {
            $script:PendingMeta = $null
            $script:PendingExpanded = $false
        }
    } else {
        $target = if ($cur -eq 'On') { 'Off' } else { 'On' }
        if ($target -eq 'Off' -and $t.EnableOnly) {
            Update-TwTweakRowVisual $t.Id
            return
        }
        if ($t.Id -eq 'game.powerthrottle' -and $target -eq 'On' -and
            (-not $script:TwSettings.powerThrottleExe -or -not (Test-Path -LiteralPath $script:TwSettings.powerThrottleExe -PathType Leaf)) -and
            -not $script:PendingExe) {
            $selectedExe = Select-TwThrottleExe -Preview
            if (-not $selectedExe) {
                Update-TwTweakRowVisual $t.Id
                return
            }
            $script:PendingExe = $selectedExe
        }
        $script:Pending[$t.Id] = $target
    }
    Update-TwTweakRowVisual $t.Id
    Update-TwApplyBar
}

function Hide-TwResultBanner {
    $script:LastApplyResult = $null
    if ($ui -and $ui.ResultBanner) { $ui.ResultBanner.Visibility = 'Collapsed' }
}

function Update-TwRestartBanner {
    if (-not $ui -or -not $ui.RestartBanner) { return }
    if ($script:PendingRestart -and $script:PendingRestart.Mode -in 'Reboot', 'Logoff') {
        $isLogoff = ($script:PendingRestart.Mode -eq 'Logoff')
        $ui.RestartText.Text = Get-TwText $(if ($isLogoff) { 'restart.bannerLogoff' } else { 'restart.bannerReboot' })
        $ui.BtnRestartNow.Content = Get-TwText $(if ($isLogoff) { 'restart.bannerBtnLogoff' } else { 'restart.bannerBtnReboot' })
        $ui.BtnRestartNow.IsEnabled = -not [bool]$script:Job
        $ui.RestartBanner.Visibility = 'Visible'
    } else {
        $ui.RestartBanner.Visibility = 'Collapsed'
    }
}

function Show-TwResultBanner($Result) {
    $script:LastApplyResult = $Result
    if (-not $ui -or -not $ui.ResultBanner) { return }
    if ($ui.BtnResultExplorer) { $ui.BtnResultExplorer.Visibility = 'Collapsed' }
    if (-not $Result) {
        $ui.ResultBanner.Background = Get-TwBrush 'WarningBg'
        $ui.ResultBanner.BorderBrush = Get-TwBrush 'WarningBorder'
        $ui.ResultText.Text = Get-TwText 'plan.failed'
        $ui.ResultText.Foreground = Get-TwBrush 'Warning'
        $ui.ResultDetail.Text = ''
        $ui.ResultDetail.Visibility = 'Collapsed'
        $ui.BtnResultLog.Content = Get-TwText 'result.openLog'
        $ui.BtnResultLog.Visibility = 'Visible'
        $ui.ResultBanner.Visibility = 'Visible'
        return
    }
    $total = [int]$Result.Total
    $applied = [int]$Result.Applied
    $failed = [int]$Result.Failed
    if ($total -eq 0) {
        $ui.ResultBanner.Background = Get-TwBrush 'SurfaceSelected'
        $ui.ResultBanner.BorderBrush = Get-TwBrush 'Accent'
        $ui.ResultText.Text = Get-TwText 'result.noChanges'
        $ui.ResultText.Foreground = Get-TwBrush 'TextPrimary'
        $ui.ResultDetail.Text = ''
        $ui.ResultDetail.Visibility = 'Collapsed'
        $ui.BtnResultLog.Visibility = 'Collapsed'
        $ui.ResultBanner.Visibility = 'Visible'
        return
    }
    $ui.ResultText.Text = (Get-TwText 'result.applied') -f $applied, $total
    if ($failed -gt 0) {
        $ui.ResultBanner.Background = Get-TwBrush 'WarningBg'
        $ui.ResultBanner.BorderBrush = Get-TwBrush 'WarningBorder'
        $ui.ResultText.Foreground = Get-TwBrush 'Warning'
        $names = @($Result.FailedNames) -join ', '
        $ui.ResultDetail.Text = (Get-TwText 'result.failed') -f $failed, $names
        $ui.ResultDetail.Visibility = 'Visible'
        $ui.BtnResultLog.Content = Get-TwText 'result.openLog'
        $ui.BtnResultLog.Visibility = 'Visible'
    } else {
        $ui.ResultBanner.Background = Get-TwBrush 'SurfaceSelected'
        $ui.ResultBanner.BorderBrush = Get-TwBrush 'Accent'
        $ui.ResultText.Foreground = Get-TwBrush 'TextPrimary'
        $ui.ResultDetail.Text = ''
        $ui.ResultDetail.Visibility = 'Collapsed'
        $ui.BtnResultLog.Visibility = 'Collapsed'
    }
    if ($ui.BtnResultExplorer -and $Result.PSObject.Properties['RestartNeed'] -and $Result.RestartNeed -eq 'Explorer' -and $applied -gt 0) {
        $ui.BtnResultExplorer.Content = Get-TwText 'restart.explorerBtn'
        $ui.BtnResultExplorer.IsEnabled = -not [bool]$script:Job
        $ui.BtnResultExplorer.Visibility = 'Visible'
    }
    $ui.ResultBanner.Visibility = 'Visible'
}

function Invoke-TwApplyPending {
    if ($SelfTest -or $script:Job) { return $false }
    $tweakCount = if ($script:Pending) { $script:Pending.Count } else { 0 }
    $appCount = if ($script:PendingApps) { $script:PendingApps.Count } else { 0 }
    if ($tweakCount -eq 0 -and $appCount -eq 0) { return $false }
    if ($tweakCount -gt 0 -and -not $script:IsAdmin) { return $false }

    if ($tweakCount -gt 0) {
        $effectiveExe = if ($script:PendingExe) { $script:PendingExe } else { [string]$script:TwSettings.powerThrottleExe }
        $risky = @(Get-TwPendingRiskItems $script:Pending $script:TwCatalog $effectiveExe)
        if ($risky.Count -gt 0) {
            $dlg = New-TwRiskConfirmWindow $risky
            if ($dlg.ShowDialog() -ne $true) { return $false }
        }
    }
    if ($appCount -gt 0) {
        $appDlg = New-TwAppsConfirmWindow @($script:PendingApps.Values)
        if ($appDlg.ShowDialog() -ne $true) { return $false }
    }

    $enIds = [Collections.Generic.List[string]]::new()
    $disIds = [Collections.Generic.List[string]]::new()
    foreach ($id in $script:Pending.Keys) {
        if ($script:Pending[$id] -eq 'On') { $enIds.Add([string]$id) }
        else { $disIds.Add([string]$id) }
    }
    $appIds = @($script:PendingApps.Keys)
    $script:ActiveApplyMeta = $script:PendingMeta
    $script:ActiveApplyExe = $script:PendingExe
    $vars = @{
        TwEnableIds = $enIds.ToArray()
        TwDisableIds = $disIds.ToArray()
        TwPendingExe = $(if ($script:ActiveApplyExe) { [string]$script:ActiveApplyExe } else { '' })
        TwAppIds = $appIds
    }
    $jobCode = @'
$tweakRes = $null
if ($TwEnableIds.Count -gt 0 -or $TwDisableIds.Count -gt 0) {
    $tweakRes = Invoke-TwPendingPlan $TwEnableIds $TwDisableIds $TwPendingExe
}
$appRes = $null
if ($TwAppIds.Count -gt 0) {
    $appRes = Invoke-TwWingetInstallBatch -Ids $TwAppIds
}
[pscustomobject]@{ TweakResult = $tweakRes; AppResult = $appRes }
'@
    Start-TwJob (Get-TwText 'plan.confirm') $jobCode $vars {
        param($bundle)
        $meta = $script:ActiveApplyMeta
        $exe = $script:ActiveApplyExe
        $script:ActiveApplyMeta = $null
        $script:ActiveApplyExe = $null
        Clear-TwPending
        if (-not $bundle) {
            Show-TwResultBanner $null
            Update-TwState
            return
        }
        $res = $bundle.TweakResult
        $appRes = $bundle.AppResult
        if ($res) {
            if ($res.Success -and $exe) {
                $script:TwSettings.powerThrottleExe = $exe
                try { Save-TwSettings } catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
            }
            if ($res.Success -and $meta -and $meta.Kind -eq 'Preset') {
                if ($meta.ContainsKey('Custom')) {
                    $script:TwSettings.customTweaks = @($meta.Custom)
                    Sync-TwCustomTweaks $script:TwCatalog
                }
                $modes = @($meta.Modes)
                $primary = if ($modes.Count) { [string]$modes[0] } else { '' }
                Save-TwPresetSettings -Primary $primary -Addons @($modes | Select-Object -Skip 1)
                $script:PresetUiInit = $false
            }
            Show-TwResultBanner $res
            if ($appRes) {
                $appSummary = (Get-TwText 'sw.installSummary') -f $appRes.Installed, $appRes.Total
                if ($ui.ResultDetail.Visibility -eq 'Visible' -and $ui.ResultDetail.Text) {
                    $ui.ResultDetail.Text = $ui.ResultDetail.Text + '  ·  ' + $appSummary
                } else {
                    $ui.ResultDetail.Text = $appSummary
                    $ui.ResultDetail.Visibility = 'Visible'
                }
                if (-not $appRes.Success) {
                    $ui.ResultBanner.Background = Get-TwBrush 'WarningBg'
                    $ui.ResultBanner.BorderBrush = Get-TwBrush 'WarningBorder'
                    $ui.BtnResultLog.Content = Get-TwText 'result.openLog'
                    $ui.BtnResultLog.Visibility = 'Visible'
                }
            }
            if ($res.Applied -gt 0 -and $res.RestartNeed -in 'Reboot', 'Logoff') {
                [void](Invoke-TwRestartPrompt $res.RestartNeed)
            }
            if (Test-TwStarPromptDue $res) {
                $script:StarPromptPending = $true
            }
            try {
                $supportResult = [pscustomobject]@{
                    Success = $res.Success
                    Applied = [int]$res.EnabledApplied
                    Request = @{ Kind = $(if ($meta -and $meta.Kind) { $meta.Kind } else { 'Apply' }) }
                }
                Show-TwSupportReminder $supportResult
            } catch { Write-TwLog (Get-TwText 'support.error') 'WARN' }
        } elseif ($appRes) {
            $script:InstalledAppsLoaded = $false
            $ui.ResultText.Text = (Get-TwText 'sw.installSummary') -f $appRes.Installed, $appRes.Total
            if (-not $appRes.Success -and $appRes.FailedNames.Count -gt 0) {
                $ui.ResultBanner.Background = Get-TwBrush 'WarningBg'
                $ui.ResultBanner.BorderBrush = Get-TwBrush 'WarningBorder'
                $ui.ResultText.Foreground = Get-TwBrush 'Warning'
                $ui.ResultDetail.Text = (Get-TwText 'result.failed') -f $appRes.Failed, ($appRes.FailedNames -join ', ')
                $ui.ResultDetail.Visibility = 'Visible'
                $ui.BtnResultLog.Content = Get-TwText 'result.openLog'
                $ui.BtnResultLog.Visibility = 'Visible'
            } else {
                $ui.ResultBanner.Background = Get-TwBrush 'SurfaceSelected'
                $ui.ResultBanner.BorderBrush = Get-TwBrush 'Accent'
                $ui.ResultText.Foreground = Get-TwBrush 'TextPrimary'
                $ui.ResultDetail.Text = ''
                $ui.ResultDetail.Visibility = 'Collapsed'
                $ui.BtnResultLog.Visibility = 'Collapsed'
            }
            $ui.ResultBanner.Visibility = 'Visible'
            $appStarCheck = [pscustomobject]@{ Success = $appRes.Success; Applied = [int]$appRes.Installed }
            if (Test-TwStarPromptDue $appStarCheck) {
                $script:StarPromptPending = $true
            }
        }
        $allOk = ((-not $res) -or $res.Success) -and ((-not $appRes) -or $appRes.Success)
        $shouldClose = $script:CloseAfterApply
        $script:CloseAfterApply = $false
        if ($shouldClose -and $allOk) {
            if ($win -and -not $script:WindowClosed) { $win.Close() }
            return
        }
        Update-TwState
    } -Cancellable:($appCount -gt 0)
    return $true
}

function Invoke-TwWindowClosing($EventArgs) {
    if ($script:Job) {
        $EventArgs.Cancel = $true
        [void](Show-TwMessage (Get-TwText 'tools.closing'))
        return
    }
    $totalPending = $(if ($script:Pending) { $script:Pending.Count } else { 0 }) + $(if ($script:PendingApps) { $script:PendingApps.Count } else { 0 })
    if (-not $SelfTest -and -not $MeasureStartup -and $totalPending -gt 0) {
        $dlg = New-TwUnsavedWindow $totalPending
        [void]$dlg.ShowDialog()
        $choice = if ($dlg.Tag -and $dlg.Tag.Result) { [string]$dlg.Tag.Result } else { 'Cancel' }
        if ($choice -eq 'Discard') {
            if ($script:Pending) { $script:Pending.Clear() }
            if ($script:PendingApps) { $script:PendingApps.Clear() }
            $script:PendingMeta = $null
            $script:PendingExe = $null
            return
        }
        $EventArgs.Cancel = $true
        if ($choice -eq 'Apply') {
            $script:CloseAfterApply = $true
            if (-not (Invoke-TwApplyPending)) { $script:CloseAfterApply = $false }
        }
    }
}

function Select-TwTweaks {
    param(
        [object[]]$Items,
        [string]$Query = '',
        [string]$Impact = 'All',
        [string]$Risk = 'All',
        [string]$Os = 'All',
        [string]$Reboot = 'All',
        [string]$Sort = 'Default',
        [hashtable]$StateMap = $null,
        [string]$Level = 'All'
    )
    $tokens = @($Query.Trim() -split '\s+' | Where-Object { $_ })
    $riskOrder = @{ Safe = 1; Explorer = 2; Reboot = 3; Caution = 4; Security = 5 }
    $stateOrder = @{ On = 1; Partial = 2; Off = 3; NA = 4 }
    $indexed = New-Object System.Collections.Generic.List[object]
    $idx = 0
    foreach ($t in @($Items)) {
        $idx++
        if (-not $t) { continue }
        if ($Level -ne 'All' -and $t.Level -ne $Level) { continue }
        $st = if ($null -ne $StateMap -and $StateMap.ContainsKey($t.Id)) { $StateMap[$t.Id] } else { Get-TwItemState $t.Id }
        if ($Impact -ne 'All' -and $t.Impact -ne $Impact) { continue }
        if ($Risk -ne 'All' -and $t.Risk -ne $Risk) { continue }
        if ($Reboot -ne 'All' -and $t.Reboot -ne $Reboot) { continue }
        if ($Os -ne 'All') {
            if ($Os -eq 'Available') { if ($st -eq 'NA') { continue } }
            elseif ($t.Os -ne $Os) { continue }
        }
        if ($tokens.Count -gt 0) {
            $catText = if ($script:TwCategories -and $t.Cat -and $script:TwCategories.Contains($t.Cat)) { $script:TwCategories[$t.Cat] } else { [string]$t.Cat }
            $haystack = @($t.Name, $t.What, $t.Affects, $t.Desc, $t.Id, $t.Why, ($t.Tags -join ' '), $catText, $t.Impact, $t.Risk, $t.Os, $t.Reboot) -join ' '
            $allMatch = $true
            foreach ($tk in $tokens) {
                if ($haystack.IndexOf($tk, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $allMatch = $false; break }
            }
            if (-not $allMatch) { continue }
        }
        $rRank = if ($t.Risk -and $riskOrder.ContainsKey($t.Risk)) { $riskOrder[$t.Risk] } else { 9 }
        $sRank = if ($st -and $stateOrder.ContainsKey($st)) { $stateOrder[$st] } else { 9 }
        $indexed.Add([pscustomobject]@{
            Item = $t; Index = $idx; RecRank = $(if ($t.Rec) { 0 } else { 1 })
            RiskRank = $rRank; StateRank = $sRank; Name = [string]$t.Name
        })
    }
    $sorted = switch ($Sort) {
        'RecFirst' { $indexed | Sort-Object RecRank, Index }
        'NameAsc'  { $indexed | Sort-Object Name, Index }
        'RiskAsc'  { $indexed | Sort-Object RiskRank, Name, Index }
        'StateOn'  { $indexed | Sort-Object StateRank, Name, Index }
        default    { $indexed | Sort-Object Index }
    }
    return @(foreach ($entry in $sorted) { $entry.Item })
}

function New-TwFilterCombo([string]$Current, [object[]]$Options, [scriptblock]$OnChange) {
    $cb = New-Object Windows.Controls.ComboBox
    $cb.Margin = New-TwThickness 0 2 8 2
    $cb.Padding = New-TwThickness 7 4 7 4
    $cb.FontSize = 12
    $cb.MinWidth = 118
    if ($Options.Count -gt 0 -and $Options[0].Count -gt 1) { Set-TwAutomationName $cb ([string]$Options[0][1]) }
    foreach ($opt in $Options) {
        $ci = New-Object Windows.Controls.ComboBoxItem
        $ci.Tag = $opt[0]
        $ci.Content = $opt[1]
        [void]$cb.Items.Add($ci)
        if ($opt[0] -eq $Current) { $cb.SelectedItem = $ci }
    }
    if (-not $cb.SelectedItem -and $cb.Items.Count -gt 0) { $cb.SelectedIndex = 0 }
    $cb.Add_SelectionChanged($OnChange)
    return $cb
}

function New-TwFilterBar {
    $wrap = [Windows.Controls.WrapPanel]::new()
    $wrap.Orientation = 'Horizontal'
    $wrap.Margin = New-TwThickness 0 0 0 10

    $impOpts = @(
        @('All', (Get-TwText 'filter.impact.all')),
        @('FPS', (Get-TwText 'impact.FPS')), @('Latency', (Get-TwText 'impact.Latency')),
        @('Responsiveness', (Get-TwText 'impact.Responsiveness')), @('Privacy', (Get-TwText 'impact.Privacy')),
        @('Cleanliness', (Get-TwText 'impact.Cleanliness')), @('Battery', (Get-TwText 'impact.Battery')),
        @('Comfort', (Get-TwText 'impact.Comfort'))
    )
    $riskOpts = @(
        @('All', (Get-TwText 'filter.risk.all')),
        @('Safe', (Get-TwText 'risk.Safe')), @('Explorer', (Get-TwText 'risk.Explorer')),
        @('Reboot', (Get-TwText 'risk.Reboot')), @('Caution', (Get-TwText 'risk.Caution')),
        @('Security', (Get-TwText 'risk.Security'))
    )
    $osOpts = @(
        @('All', (Get-TwText 'filter.os.all')), @('Available', (Get-TwText 'filter.os.avail')),
        @('Win11', 'Win11'), @('Win10', 'Win10'), @('Any', (Get-TwText 'filter.os.any'))
    )
    $rebOpts = @(
        @('All', (Get-TwText 'filter.reboot.all')), @('None', (Get-TwText 'filter.reboot.none')),
        @('Explorer', (Get-TwText 'badge.explorer')), @('Logoff', (Get-TwText 'badge.logoff')),
        @('Reboot', (Get-TwText 'badge.restart'))
    )
    $sortOpts = @(
        @('Default', (Get-TwText 'sort.default')), @('RecFirst', (Get-TwText 'sort.rec')),
        @('NameAsc', (Get-TwText 'sort.name')), @('RiskAsc', (Get-TwText 'sort.risk')),
        @('StateOn', (Get-TwText 'sort.state'))
    )

    [void]$wrap.Children.Add((New-TwFilterCombo $script:FilterImpact $impOpts { param($s, $e) if ($s.SelectedItem -and $script:FilterImpact -ne $s.SelectedItem.Tag) { $script:FilterImpact = [string]$s.SelectedItem.Tag; Show-TwPage $script:Page } }))
    [void]$wrap.Children.Add((New-TwFilterCombo $script:FilterRisk $riskOpts { param($s, $e) if ($s.SelectedItem -and $script:FilterRisk -ne $s.SelectedItem.Tag) { $script:FilterRisk = [string]$s.SelectedItem.Tag; Show-TwPage $script:Page } }))
    [void]$wrap.Children.Add((New-TwFilterCombo $script:FilterOs $osOpts { param($s, $e) if ($s.SelectedItem -and $script:FilterOs -ne $s.SelectedItem.Tag) { $script:FilterOs = [string]$s.SelectedItem.Tag; Show-TwPage $script:Page } }))
    [void]$wrap.Children.Add((New-TwFilterCombo $script:FilterReboot $rebOpts { param($s, $e) if ($s.SelectedItem -and $script:FilterReboot -ne $s.SelectedItem.Tag) { $script:FilterReboot = [string]$s.SelectedItem.Tag; Show-TwPage $script:Page } }))
    [void]$wrap.Children.Add((New-TwFilterCombo $script:SortOrder $sortOpts { param($s, $e) if ($s.SelectedItem -and $script:SortOrder -ne $s.SelectedItem.Tag) { $script:SortOrder = [string]$s.SelectedItem.Tag; Show-TwPage $script:Page } }))

    if ($script:FilterImpact -ne 'All' -or $script:FilterRisk -ne 'All' -or $script:FilterOs -ne 'All' -or $script:FilterReboot -ne 'All' -or $script:SortOrder -ne 'Default') {
        $btnRst = New-TwButton (Get-TwText 'filter.reset') 'Btn'
        $btnRst.Padding = New-TwThickness 10 4 10 4; $btnRst.FontSize = 12; $btnRst.Margin = New-TwThickness 0 2 0 2
        $btnRst.Add_Click({
            $script:FilterImpact = 'All'; $script:FilterRisk = 'All'; $script:FilterOs = 'All'
            $script:FilterReboot = 'All'; $script:SortOrder = 'Default'
            Show-TwPage $script:Page
        })
        [void]$wrap.Children.Add($btnRst)
    }
    return $wrap
}

function Show-TwCategory([string]$Key) {
    $lvl = if (Test-TwBasicMode) { 'Basic' } else { 'All' }
    $allItems = @($script:TwCatalog | Where-Object { $_.Cat -eq $Key -and ($lvl -eq 'All' -or $_.Level -eq $lvl) })
    $filtered = @(Select-TwTweaks -Items $allItems -Impact $script:FilterImpact -Risk $script:FilterRisk -Os $script:FilterOs -Reboot $script:FilterReboot -Sort $script:SortOrder -Level $lvl)
    $ui.PageTitle.Text = $script:TwCategories[$Key]
    $on = if ($script:State) { @($allItems | Where-Object { (Get-TwItemState $_.Id) -eq 'On' }).Count } else { '…' }
    $hint = (Get-TwText 'section.hint') -f $on, $allItems.Count
    if ($filtered.Count -ne $allItems.Count) {
        $hint += '  ·  ' + ((Get-TwText 'filter.shown') -f $filtered.Count, $allItems.Count)
    }
    $ui.PageHint.Text = $hint
    if (-not $allItems.Count -and (Test-TwBasicMode)) {
        $emptyCard = New-TwCard
        $esp = [Windows.Controls.StackPanel]::new()
        [void]$esp.Children.Add((New-TwTextBlock (Get-TwText 'cat.basicEmpty') 14 'TextSecondary'))
        $btnSet = New-TwButton (Get-TwText 'cat.openSettings') 'Btn'
        $btnSet.HorizontalAlignment = 'Left'; $btnSet.Margin = New-TwThickness 0 12 0 0
        $btnSet.Add_Click({
            foreach ($nav in $ui.NavList.Items) {
                if ($nav.Tag -eq 'settings') { $ui.NavList.SelectedItem = $nav; break }
            }
        })
        [void]$esp.Children.Add($btnSet)
        $emptyCard.Child = $esp
        Add-TwContent $emptyCard
        return
    }
    if ($script:IsAdmin) {
        $b = New-TwButton (Get-TwText 'section.apply') 'Btn'; $b.Margin = New-TwThickness 0 0 0 0; $b.Tag = $Key
        $b.Add_Click({ param($s, $e) Invoke-TwRecommendedPrompt $s.Tag })
        Add-TwContent (New-TwRow @($b))
    }
    Add-TwContent (New-TwFilterBar)
    if (-not $filtered.Count) {
        Add-TwContent (New-TwTextBlock (Get-TwText 'filter.empty') 13.5 'Muted')
        return
    }
    Add-TwTweakList $filtered
}

function Show-TwSearch {
    $q = $ui.SearchBox.Text.Trim()
    $lvl = if (Test-TwBasicMode) { 'Basic' } else { 'All' }
    $ui.PageTitle.Text = if ($q) { (Get-TwText 'section.search') -f $q } else { Get-TwText 'filter.allTitle' }
    $hits = @(Select-TwTweaks -Items $script:TwCatalog -Query $q -Impact $script:FilterImpact -Risk $script:FilterRisk -Os $script:FilterOs -Reboot $script:FilterReboot -Sort $script:SortOrder -Level $lvl)
    $ui.PageHint.Text = (Get-TwText 'section.found') -f $hits.Count
    Add-TwContent (New-TwFilterBar)
    if (-not $hits.Count) {
        Add-TwContent (New-TwTextBlock (Get-TwText 'filter.empty') 13.5 'Muted')
        return
    }
    if ($script:SortOrder -ne 'Default') {
        Add-TwTweakList $hits
    } else {
        foreach ($grp in ($hits | Group-Object { $_.Cat })) {
            Add-TwHeader ($script:TwCategories[$grp.Name])
            Add-TwTweakList @($grp.Group)
        }
    }
}

function Get-TwActivePresetIds {
    $ids = New-Object System.Collections.Generic.List[string]
    if ($script:TwSettings.activePreset -and (Get-TwPreset $script:TwSettings.activePreset)) {
        $ids.Add($script:TwSettings.activePreset)
    }
    foreach ($a in @($script:TwSettings.addonPresets)) {
        if ($a -and (Get-TwPreset $a) -and -not $ids.Contains($a)) { $ids.Add($a) }
    }
    return @($ids)
}

function Save-TwPresetSettings {
    param(
        [string]$Primary = $null,
        [string[]]$Addons = $null,
        [switch]$MarkWizard
    )
    if ($PSBoundParameters.ContainsKey('Primary')) { $script:TwSettings.activePreset = $Primary }
    if ($PSBoundParameters.ContainsKey('Addons')) {
        $script:TwSettings.addonPresets = @($Addons | Where-Object { $_ -and $_ -ne $script:TwSettings.activePreset } | Select-Object -Unique)
    }
    if ($MarkWizard) { $script:TwSettings.wizardCompleted = $true }
    if (-not $SelfTest) {
        try { Save-TwSettings } catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
    }
}

function Sync-TwCatalogLanguage {
    foreach ($t in $script:TwCatalog) {
        if ($t -is [hashtable]) {
            $t['Name'] = Get-TwText ($t.Id + '.name')
            $t['Desc'] = Get-TwText ($t.Id + '.desc')
            $t['Why'] = Get-TwText ($t.Id + '.why')
            $t['What'] = Get-TwText ($t.Id + '.what')
            $t['Affects'] = Get-TwText ($t.Id + '.affects')
        } elseif ($t.PSObject.Properties['Name']) {
            $t.Name = Get-TwText ($t.Id + '.name')
            $t.Desc = Get-TwText ($t.Id + '.desc')
            $t.Why = Get-TwText ($t.Id + '.why')
            if ($t.PSObject.Properties['What']) { $t.What = Get-TwText ($t.Id + '.what') }
            if ($t.PSObject.Properties['Affects']) { $t.Affects = Get-TwText ($t.Id + '.affects') }
        }
    }
    if ($script:TwCategories) {
        foreach ($ck in @($script:TwCategories.Keys)) {
            $script:TwCategories[$ck] = Get-TwText ('cat.' + $ck)
        }
    }
    if ($script:State -and $script:State.Sys) {
        $apps = if ($script:State.GamingApps) { @($script:State.GamingApps) } else { @() }
        $script:State.Suggestion = Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps $apps
    }
}

function Invoke-TwPresetApply([string[]]$PresetIds, $Selection, [switch]$SkipPrompt) {
    if (-not $script:IsAdmin) { [void](Show-TwMessage (Get-TwText 'admin.required')); return $false }
    if (-not $Selection -or $Selection.Conflicts.Count -gt 0) { return $false }
    $rawTweaks = @($Selection.Tweaks | Where-Object { $_ })
    $allowedTweaks = @($rawTweaks | Where-Object { -not ($_.ConfirmOnly -or $_.Appx -or $_.Risk -eq 'Security' -or $_.EnableOnly -or $_.NoPreset) })
    if ($Selection.PSObject.Properties['SkippedAdvanced'] -and (Test-TwBasicMode)) {
        $allowedTweaks = @($allowedTweaks | Where-Object { $_.Level -eq 'Basic' })
    }
    if (-not $allowedTweaks.Count) {
        if ($rawTweaks.Count -gt 0) {
            $blockedIds = ($rawTweaks | ForEach-Object { $_.Id }) -join ', '
            [void](Show-TwMessage ((Get-TwText 'cli.manual') -f $blockedIds) 'OK' 'Warning')
        }
        return $false
    }
    $todo = @($allowedTweaks | Where-Object { (Get-TwItemState $_.Id) -in 'Off', 'Partial' })
    $primary = if ($PresetIds.Count) { $PresetIds[0] } else { '' }
    $addons = @($PresetIds | Select-Object -Skip 1)
    if (-not $todo.Count) {
        Save-TwPresetSettings -Primary $primary -Addons $addons
        [void](Show-TwMessage (Get-TwText 'preset.alreadyDone'))
        Show-TwPage $script:Page
        return $true
    }
    foreach ($t in $todo) { $script:Pending[$t.Id] = 'On' }
    $skippedAdv = if ($Selection.PSObject.Properties['SkippedAdvanced']) { @($Selection.SkippedAdvanced) } else { @() }
    $meta = @{ Kind = 'Preset'; Modes = @($PresetIds); Skipped = $skippedAdv; HintKey = 'pending.checkHint' }
    if ($PresetIds -contains 'custom' -and $script:TwSettings) { $meta['Custom'] = @($script:TwSettings.customTweaks) }
    $script:PendingMeta = $meta
    foreach ($t in $todo) { Update-TwTweakRowVisual $t.Id }
    Update-TwApplyBar
    return $true
}

function Show-TwPresets {
    $ui.ContentHost.Children.Clear()
    $ui.PageTitle.Text = Get-TwText 'nav.presets'
    $ui.PageHint.Text = Get-TwText 'preset.hint'
    if (-not $script:State) { Add-TwContent (New-TwTextBlock (Get-TwText 'tools.loading') 14 'Muted'); return }

    $s = $script:State
    $suggestion = if ($s.Suggestion) { $s.Suggestion } else { Get-TwPresetSuggestion -SystemInfo $s.Sys -GamingApps @() }
    if (-not $script:PresetUiInit) {
        $script:PresetUiInit = $true
        $script:SelectedPreset = if ($script:TwSettings.activePreset -and (Get-TwPreset $script:TwSettings.activePreset)) {
            $script:TwSettings.activePreset
        } elseif ($suggestion -and $suggestion.PresetId) {
            $suggestion.PresetId
        } else { 'safe' }
        $script:SelectedAddons = @($script:TwSettings.addonPresets | Where-Object { $_ -and $_ -ne $script:SelectedPreset -and (Get-TwPreset $_) })
    }
    if (-not $script:SelectedPreset -or -not (Get-TwPreset $script:SelectedPreset)) { $script:SelectedPreset = 'safe' }

    $recLabel = if (Test-TwBasicMode) { Get-TwText 'tools.applyBasic' } else { Get-TwText 'tools.applyAll' }
    $btnRec = New-TwButton $recLabel 'BtnAccent'
    $btnRec.Margin = New-TwThickness 0 0 0 0
    $btnRec.IsEnabled = $script:IsAdmin
    $btnRec.Add_Click({ Invoke-TwRecommendedPrompt '' })
    $btnWiz = New-TwButton (Get-TwText 'preset.openWizard') 'Btn'
    $btnWiz.Add_Click({ Show-TwWizard })
    $btnExport = New-TwButton (Get-TwText 'profile.export')
    $btnExport.Add_Click({ param($sender,$e) Show-TwProfileDialog -Export -Checks $sender.Tag })
    $btnImport = New-TwButton (Get-TwText 'profile.import')
    $btnImport.Add_Click({ Show-TwProfileDialog })
    Add-TwContent (New-TwRow @($btnRec,$btnWiz,$btnExport,$btnImport))

    # Auto-suggestion banner
    $sugPreset = Get-TwPreset $suggestion.PresetId
    if ($sugPreset) {
        $recCard = New-TwCard 'SurfaceSelected'
        $recCard.BorderBrush = Get-TwBrush 'Accent'
        $recGrid = New-TwGrid3
        $recInfo = [Windows.Controls.StackPanel]::new()
        [void]$recInfo.Children.Add((New-TwTextBlock ((Get-TwText 'preset.recommendTitle') -f (Get-TwText $sugPreset.Name)) 15 'TextPrimary' 'SemiBold'))
        $rsnColor = if ($suggestion.Warning) { 'Warning' } else { 'TextSecondary' }
        $rsn = New-TwTextBlock $suggestion.Reason 13 $rsnColor; $rsn.Margin = New-TwThickness 0 4 0 0
        [void]$recInfo.Children.Add($rsn)
        [Windows.Controls.Grid]::SetColumn($recInfo, 1); [void]$recGrid.Children.Add($recInfo)
        $btnUseRec = New-TwButton (Get-TwText 'preset.useRecommended') 'Btn'
        $btnUseRec.VerticalAlignment = 'Center'; $btnUseRec.Tag = $sugPreset.Id
        $btnUseRec.Add_Click({
            param($sender, $e)
            $script:SelectedPreset = [string]$sender.Tag
            $script:SelectedAddons = @()
            Show-TwPresets
        })
        [Windows.Controls.Grid]::SetColumn($btnUseRec, 2); [void]$recGrid.Children.Add($btnUseRec)
        $recCard.Child = $recGrid
        Add-TwContent $recCard
    }

    # Primary mode cards
    Add-TwHeader (Get-TwText 'preset.primaryHeader')
    $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
    $catById = @{}
    foreach ($ct in $script:TwCatalog) { $catById[$ct.Id] = $ct }
    $basicMode = Test-TwBasicMode
    foreach ($p in $script:TwPresets) {
        $isSelected = ($p.Id -eq $script:SelectedPreset)
        $isSuggested = ($suggestion -and $p.Id -eq $suggestion.PresetId)
        $isActive = ($p.Id -eq $script:TwSettings.activePreset)
        # The worker validated every preset. Count badges directly from its state map.
        $availableCount = 0; $onCount = 0
        foreach ($id in Get-TwPresetTweaks $p) {
            if (-not $s.Tweaks.ContainsKey($id) -or $s.Tweaks[$id] -eq 'NA') { continue }
            if ($basicMode -and $catById.ContainsKey($id) -and $catById[$id].Level -ne 'Basic') { continue }
            $availableCount++
            if ($s.Tweaks[$id] -eq 'On') { $onCount++ }
        }
        $percent = if ($availableCount) { [int][math]::Round(100 * $onCount / $availableCount) } else { 0 }

        $card = New-TwCard $(if ($isSelected) { 'SurfaceSelected' } else { 'Card' })
        if ($isSelected) { $card.BorderBrush = Get-TwBrush 'Accent' }
        $card.Cursor = [Windows.Input.Cursors]::Hand
        $card.Tag = $p.Id
        $card.Add_MouseLeftButtonUp({
            param($sender, $e)
            $pidSel = [string]$sender.Tag
            if ($pidSel -and $pidSel -ne $script:SelectedPreset) {
                $script:SelectedPreset = $pidSel
                $script:SelectedAddons = @($script:SelectedAddons | Where-Object { $_ -ne $pidSel })
                Show-TwPresets
            }
        })

        $g = New-TwGrid3
        $ic = [Windows.Controls.TextBlock]::new()
        $ic.Text = [string]$p.Icon; $ic.FontFamily = $iconFont; $ic.FontSize = 18
        $ic.Foreground = Get-TwBrush $(if ($isSelected) { 'Accent' } else { 'Muted' })
        $ic.VerticalAlignment = 'Center'; $ic.Margin = New-TwThickness 0 0 14 0
        [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$g.Children.Add($ic)

        $info = [Windows.Controls.StackPanel]::new()
        $titleRow = [Windows.Controls.WrapPanel]::new()
        [void]$titleRow.Children.Add((New-TwTextBlock (Get-TwText $p.Name) 14 'TextPrimary' 'SemiBold' -NoWrap))
        [void]$titleRow.Children.Add((New-TwBadge ((Get-TwText 'preset.countBadge') -f $availableCount) 'SurfaceSecondary' 'TextSecondary'))
        if ($isSuggested) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.suggestedBadge') 'SurfaceSecondary' 'Accent'))
        }
        if ($isActive) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.activeBadge') 'SurfaceSecondary' 'Success'))
        }
        if ($p.NotOnBattery) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.acOnlyBadge') 'WarningBg' 'Warning'))
        }
        [void]$info.Children.Add($titleRow)
        $desc = New-TwTextBlock (Get-TwText $p.Desc) 13 'TextSecondary'; $desc.Margin = New-TwThickness 0 4 0 0
        [void]$info.Children.Add($desc)
        if ($availableCount -gt 0) {
            $pb = [Windows.Controls.ProgressBar]::new()
            $pb.Height = 3; $pb.Maximum = 100; $pb.Value = $percent
            $pb.Background = Get-TwBrush 'Line'; $pb.Foreground = Get-TwBrush 'Accent'
            $pb.BorderThickness = New-TwThickness 0 0 0 0; $pb.Margin = New-TwThickness 0 8 0 0
            [void]$info.Children.Add($pb)
        }
        [Windows.Controls.Grid]::SetColumn($info, 1); [void]$g.Children.Add($info)

        $mark = New-TwIcon $(if ($isSelected) { [char]0xECCB } else { [char]0xECCA }) 16 $(if ($isSelected) { 'Accent' } else { 'Muted' })
        $mark.Margin = New-TwThickness 12 0 0 0
        [Windows.Controls.Grid]::SetColumn($mark, 2); [void]$g.Children.Add($mark)

        $card.Child = $g
        Add-TwContent $card
    }

    # Custom preset editor when 'custom' is selected
    if ($script:SelectedPreset -eq 'custom') {
        Add-TwHeader (Get-TwText 'preset.custom.header')
        $customCard = New-TwCard
        $customSp = [Windows.Controls.StackPanel]::new()
        [void]$customSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.custom.hint') 13 'TextSecondary'))
        $customChecks = New-Object System.Collections.Generic.List[object]
        $sv = [Windows.Controls.ScrollViewer]::new()
        $sv.MaxHeight = 220; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = New-TwThickness 0 8 0 10
        Enable-TwSmoothScroll $sv
        $listPanel = [Windows.Controls.StackPanel]::new()
        foreach ($t in $script:TwCatalog) {
            if ($t.Risk -eq 'Security' -or $t.EnableOnly -or $t.NoPreset -or $t.ConfirmOnly -or $t.Appx) { continue }
            if ($basicMode -and $t.Level -ne 'Basic') { continue }
            if ((Get-TwItemState $t.Id) -eq 'NA') { continue }
            $chk = [Windows.Controls.CheckBox]::new()
            $chk.Style = $win.FindResource('Check')
            $chk.Content = "$($t.Name)  [$($script:TwCategories[$t.Cat])]"
            $chk.Margin = New-TwThickness 0 3 0 3
            $chk.Tag = $t.Id
            $chk.IsChecked = ($script:TwSettings.customTweaks -contains $t.Id)
            Set-TwElementWhy $chk $t
            [void]$listPanel.Children.Add($chk)
            $customChecks.Add($chk)
        }
        $sv.Content = $listPanel
        [void]$customSp.Children.Add($sv)

        $btnCap = New-TwButton (Get-TwText 'preset.custom.capture') 'Btn'
        $btnExport.Tag = $customChecks
        $btnCap.Tag = $customChecks
        $btnCap.Add_Click({
            param($sender, $e)
            foreach ($chk in $sender.Tag) {
                $chk.IsChecked = ((Get-TwItemState ([string]$chk.Tag)) -eq 'On')
            }
        })
        $btnSaveCustom = New-TwButton (Get-TwText 'preset.custom.save') 'BtnAccent'
        $btnSaveCustom.Tag = $customChecks
        $btnSaveCustom.Add_Click({
            param($sender, $e)
            $picked = @($sender.Tag | Where-Object { $_.IsChecked -eq $true } | ForEach-Object { [string]$_.Tag })
            $script:TwSettings.customTweaks = $picked
            Sync-TwCustomTweaks $script:TwCatalog
            if (-not $SelfTest) {
                try { Save-TwSettings } catch { [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message)); return }
            }
            Write-TwLog ((Get-TwText 'preset.custom.saved') -f $script:TwSettings.customTweaks.Count) 'OK'
            Show-TwPresets
        })
        [void]$customSp.Children.Add((New-TwRow @($btnCap, $btnSaveCustom)))
        $customCard.Child = $customSp
        Add-TwContent $customCard
    }

    # Add-ons combining section
    Add-TwHeader (Get-TwText 'preset.addonsHeader')
    $addonCard = New-TwCard
    $addonSp = [Windows.Controls.StackPanel]::new()
    [void]$addonSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.addonsHint') 13 'TextSecondary'))
    $addonWrap = [Windows.Controls.WrapPanel]::new(); $addonWrap.Margin = New-TwThickness 0 8 0 0
    foreach ($p in $script:TwPresets) {
        if ($p.Id -eq 'custom' -or $p.Id -eq $script:SelectedPreset) { continue }
        $cb = [Windows.Controls.CheckBox]::new()
        $cb.Style = $win.FindResource('Check')
        $cb.Content = Get-TwText $p.Name
        $cb.Margin = New-TwThickness 0 4 18 4
        $cb.Tag = $p.Id
        $cb.IsChecked = ($script:SelectedAddons -contains $p.Id)
        $cb.Add_Click({
            param($sender, $e)
            $aid = [string]$sender.Tag
            if ($sender.IsChecked -eq $true) {
                $script:SelectedAddons = @($script:SelectedAddons + $aid | Select-Object -Unique)
            } else {
                $script:SelectedAddons = @($script:SelectedAddons | Where-Object { $_ -ne $aid })
            }
            Show-TwPresets
        })
        [void]$addonWrap.Children.Add($cb)
    }
    [void]$addonSp.Children.Add($addonWrap)
    $addonCard.Child = $addonSp
    Add-TwContent $addonCard

    # Resolve combined selection
    $selectedIds = @($script:SelectedPreset) + @($script:SelectedAddons | Where-Object { $_ -ne $script:SelectedPreset })
    $selection = Resolve-TwPresetSelection -PresetIds $selectedIds -Catalog $script:TwCatalog -StateMap $s.Tweaks -Experience $script:TwSettings.experience

    # Conflict banner
    if ($selection.Conflicts.Count -gt 0) {
        $errCard = New-TwCard 'DangerBg'
        $errCard.BorderBrush = Get-TwBrush 'Danger'
        $errSp = [Windows.Controls.StackPanel]::new()
        [void]$errSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.conflict.title') 14 'Danger' 'SemiBold'))
        foreach ($cf in $selection.Conflicts) {
            $cfLine = New-TwTextBlock $cf.Message 13 'TextPrimary'; $cfLine.Margin = New-TwThickness 0 4 0 0
            [void]$errSp.Children.Add($cfLine)
        }
        $blk = New-TwTextBlock (Get-TwText 'preset.conflict.blocked') 12.5 'Danger' 'SemiBold'; $blk.Margin = New-TwThickness 0 6 0 0
        [void]$errSp.Children.Add($blk)
        $errCard.Child = $errSp
        Add-TwContent $errCard
    }

    # Battery warning
    if ($selection.NotOnBattery -and $s.Sys.DeviceType -eq 'Laptop') {
        $batCard = New-TwCard 'WarningBg'
        $batCard.BorderBrush = Get-TwBrush 'WarningBorder'
        $batCard.Child = New-TwTextBlock (Get-TwText 'preset.batteryWarn') 13 'Warning' 'SemiBold'
        Add-TwContent $batCard
    }

    # Preview & Apply
    Add-TwHeader (Get-TwText 'preset.previewHeader')
    $prevCard = New-TwCard
    $prevSp = [Windows.Controls.StackPanel]::new()
    $todoCount = @($selection.Tweaks | Where-Object { (Get-TwItemState $_.Id) -in 'Off', 'Partial' }).Count
    if ($selection.AvailableCount -eq 0) {
        [void]$prevSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.previewEmpty') 13.5 'Muted'))
    } else {
        [void]$prevSp.Children.Add((New-TwTextBlock ((Get-TwText 'preset.previewSummary') -f $selection.AvailableCount, $todoCount, $selection.AppliedCount) 14 'TextPrimary' 'SemiBold'))
        $pvScroll = [Windows.Controls.ScrollViewer]::new()
        $pvScroll.MaxHeight = 220; $pvScroll.VerticalScrollBarVisibility = 'Auto'; $pvScroll.Margin = New-TwThickness 0 8 0 12
        Enable-TwSmoothScroll $pvScroll
        $pvList = [Windows.Controls.StackPanel]::new()
        foreach ($t in $selection.Tweaks) {
            $row = [Windows.Controls.DockPanel]::new(); $row.Margin = New-TwThickness 0 3 0 3
            $st = Get-TwItemState $t.Id
            $stColor = if ($st -eq 'On') { 'Success' } elseif ($st -eq 'Partial') { 'Warning' } else { 'Muted' }
            $stBg = if ($st -eq 'Partial') { 'WarningBg' } else { 'SurfaceSecondary' }
            $b = New-TwBadge (Get-TwStateLabel $st) $stBg $stColor
            [Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$row.Children.Add($b)
            [void]$row.Children.Add((New-TwTextBlock "$($t.Name)  ·  $($script:TwCategories[$t.Cat])" 13 'TextSecondary'))
            [void]$pvList.Children.Add($row)
        }
        if ($selection.SkippedAdvanced.Count -gt 0) {
            $skipText = Get-TwText 'preset.skippedAdvanced'
            foreach ($sk in $selection.SkippedAdvanced) {
                $row = [Windows.Controls.DockPanel]::new(); $row.Margin = New-TwThickness 0 3 0 3
                $sb = New-TwBadge $skipText 'SurfaceMuted' 'Muted'
                [Windows.Controls.DockPanel]::SetDock($sb, 'Right'); [void]$row.Children.Add($sb)
                [void]$row.Children.Add((New-TwTextBlock "$($sk.Name)  ·  $($script:TwCategories[$sk.Cat])" 12.5 'Muted'))
                [void]$pvList.Children.Add($row)
            }
        }
        $pvScroll.Content = $pvList
        [void]$prevSp.Children.Add($pvScroll)
    }
    if (-not $script:IsAdmin) {
        $ro = New-TwTextBlock (Get-TwText 'wizard.readonly') 12.5 'Warning'; $ro.Margin = New-TwThickness 0 0 0 8
        [void]$prevSp.Children.Add($ro)
    }
    $btnApply = New-TwButton (Get-TwText 'preset.applyBtn') 'BtnAccent'
    $btnApply.HorizontalAlignment = 'Left'
    $btnApply.IsEnabled = $script:IsAdmin -and ($selection.Conflicts.Count -eq 0) -and ($selection.AvailableCount -gt 0)
    $btnApply.Tag = @{ Ids = $selectedIds; Selection = $selection }
    $btnApply.Add_Click({
        param($sender, $e)
        $data = $sender.Tag
        Invoke-TwPresetApply -PresetIds $data.Ids -Selection $data.Selection
    })
    [void]$prevSp.Children.Add($btnApply)
    $prevCard.Child = $prevSp
    Add-TwContent $prevCard
}

function New-TwWizardWindow {
    $wizWin = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $wizWin.Owner = $win; $wizWin.WindowStartupLocation = 'CenterOwner' }
    else { $wizWin.WindowStartupLocation = 'CenterScreen' }
    $wizWin.Width = 860; $wizWin.Height = 620; $wizWin.MinWidth = 720; $wizWin.MinHeight = 520
    $wizWin.Background = Get-TwBrush 'BgBase'
    $wizWin.Foreground = Get-TwBrush 'TextPrimary'
    $wizLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $wizWin.FontFamily = [Windows.Media.FontFamily]::new($(if ($wizLangInfo -and $wizLangInfo.Font) { $wizLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $wizWin.FontSize = 14
    $wizWin.Resources = $win.Resources
    Enable-TwDialogEsc $wizWin

    $suggestion = if ($script:State -and $script:State.Suggestion) { $script:State.Suggestion }
                  elseif ($script:State -and $script:State.Sys) { Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps @() }
                  else { [pscustomobject]@{ PresetId = 'safe'; Reason = ''; Warning = ''; GamingApps = @() } }
    $initialPreset = if ($suggestion -and $suggestion.PresetId) { $suggestion.PresetId } else { 'safe' }

    $root = [Windows.Controls.Grid]::new()
    foreach ($h in @([Windows.GridLength]::Auto, (New-Object Windows.GridLength(1, 'Star')), [Windows.GridLength]::Auto)) {
        $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = $h; [void]$root.RowDefinitions.Add($rd)
    }

    # Top header
    $topBar = [Windows.Controls.DockPanel]::new(); $topBar.Margin = New-TwThickness 24 20 24 12
    $btnSkip = New-TwButton '' 'Btn'
    [Windows.Controls.DockPanel]::SetDock($btnSkip, 'Right')
    $hdrStack = [Windows.Controls.StackPanel]::new()
    $stepLabel = New-TwTextBlock '' 12 'Accent' 'SemiBold'
    $titleLabel = New-TwTextBlock '' 22 'TextPrimary' 'SemiBold'
    $descLabel = New-TwTextBlock '' 14 'TextSecondary'; $descLabel.Margin = New-TwThickness 0 4 0 0
    [void]$hdrStack.Children.Add($stepLabel); [void]$hdrStack.Children.Add($titleLabel); [void]$hdrStack.Children.Add($descLabel)
    [void]$topBar.Children.Add($btnSkip); [void]$topBar.Children.Add($hdrStack)
    [Windows.Controls.Grid]::SetRow($topBar, 0); [void]$root.Children.Add($topBar)

    # Scrollable step body
    $bodyScroll = [Windows.Controls.ScrollViewer]::new()
    $bodyScroll.VerticalScrollBarVisibility = 'Auto'; $bodyScroll.Padding = New-TwThickness 24 8 24 12
    Enable-TwSmoothScroll $bodyScroll
    $bodyHost = [Windows.Controls.StackPanel]::new()
    $bodyScroll.Content = $bodyHost
    [Windows.Controls.Grid]::SetRow($bodyScroll, 1); [void]$root.Children.Add($bodyScroll)

    # Bottom footer
    $footer = [Windows.Controls.Border]::new()
    $footer.Background = Get-TwBrush 'BgChrome'; $footer.BorderBrush = Get-TwBrush 'Line'
    $footer.BorderThickness = New-TwThickness 0 1 0 0; $footer.Padding = New-TwThickness 24 12 24 12
    $footDock = [Windows.Controls.DockPanel]::new()
    $leftBtns = [Windows.Controls.StackPanel]::new(); $leftBtns.Orientation = 'Horizontal'
    [Windows.Controls.DockPanel]::SetDock($leftBtns, 'Left')
    $btnBack = New-TwButton '' 'Btn'
    $btnNewPcWiz = New-TwButton '' 'Btn'
    $btnNewPcWiz.Margin = New-TwThickness 8 0 0 0
    [void]$leftBtns.Children.Add($btnBack); [void]$leftBtns.Children.Add($btnNewPcWiz)
    $rightBtns = [Windows.Controls.StackPanel]::new(); $rightBtns.Orientation = 'Horizontal'
    [Windows.Controls.DockPanel]::SetDock($rightBtns, 'Right')
    $btnNext = New-TwButton '' 'BtnAccent'
    $btnApply = New-TwButton '' 'BtnAccent'
    [void]$rightBtns.Children.Add($btnNext); [void]$rightBtns.Children.Add($btnApply)
    [void]$footDock.Children.Add($leftBtns); [void]$footDock.Children.Add($rightBtns)
    $footer.Child = $footDock
    [Windows.Controls.Grid]::SetRow($footer, 2); [void]$root.Children.Add($footer)

    $wizWin.Content = $root

    $state = @{
        Window = $wizWin; Step = 1; SelectedPreset = $initialPreset; Suggestion = $suggestion
        StepLabel = $stepLabel; TitleLabel = $titleLabel; DescLabel = $descLabel
        BodyHost = $bodyHost; BodyScroll = $bodyScroll
        BtnSkip = $btnSkip; BtnBack = $btnBack; BtnNext = $btnNext; BtnApply = $btnApply; BtnNewPc = $btnNewPcWiz
        Render = $null
    }
    $wizWin.Tag = $state

    $renderStep = {
        param($TargetWin, [int]$StepNum)
        $st = $TargetWin.Tag
        $st.Step = $StepNum
        $curLangInfo = Get-TwLanguageInfo $script:TwSettings.language
        if ($curLangInfo -and $curLangInfo.Font) { $TargetWin.FontFamily = [Windows.Media.FontFamily]::new($curLangInfo.Font) }
        $TargetWin.Title = Get-TwText 'wizard.title'
        $st.StepLabel.Text = (Get-TwText 'wizard.step') -f $StepNum, 4
        $st.BtnSkip.Content = Get-TwText 'wizard.skip'
        $st.BtnBack.Content = Get-TwText 'wizard.back'
        $st.BtnNext.Content = Get-TwText 'wizard.next'
        $st.BtnApply.Content = Get-TwText 'wizard.apply'
        $st.BtnNewPc.Content = Get-TwText 'wizard.newPcBtn'
        $st.BodyHost.Children.Clear()

        if ($StepNum -eq 1) {
            $st.TitleLabel.Text = Get-TwText 'wizard.step1.title'
            $st.DescLabel.Text = Get-TwText 'wizard.step1.desc'
            $st.BtnBack.Visibility = 'Collapsed'
            $st.BtnNext.Visibility = 'Visible'
            $st.BtnApply.Visibility = 'Collapsed'
            foreach ($langInfo in Get-TwLanguages) {
                $langCode = $langInfo.Code
                $isCur = [string]::Equals($script:TwSettings.language, $langCode, [StringComparison]::OrdinalIgnoreCase)
                $c = New-TwCard $(if ($isCur) { 'SurfaceSelected' } else { 'Card' })
                if ($isCur) { $c.BorderBrush = Get-TwBrush 'Accent' }
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Code = $langCode; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    $newLang = $info.Code
                    if ($script:TwSettings.language -cne $newLang) {
                        $script:TwSettings.language = $newLang
                        if (-not $SelfTest) {
                            try { Save-TwSettings } catch {}
                        }
                        . (Join-Path $AppDir 'Cleanup.ps1')
                        . (Join-Path $AppDir 'Mover.ps1')
                        . (Join-Path $AppDir 'Repair.ps1')
                        Sync-TwCatalogLanguage
                        Set-TwInterfaceLanguage
                        Show-TwPage $script:Page
                    }
                    $info.Win.Tag.Suggestion = if ($script:State -and $script:State.Suggestion) { $script:State.Suggestion } else { $info.Win.Tag.Suggestion }
                    & $info.Win.Tag.Render $info.Win 1
                })
                $g = New-TwGrid3
                $lStack = [Windows.Controls.StackPanel]::new()
                $lbl = New-TwTextBlock $langInfo.Display 16 'TextPrimary' 'SemiBold'
                if ($langInfo.Font) { $lbl.FontFamily = [Windows.Media.FontFamily]::new($langInfo.Font) }
                [void]$lStack.Children.Add($lbl)
                if ($langInfo.Machine) {
                    $mn = New-TwTextBlock (Get-TwText 'lang.machineNotice') 11.5 'Muted'
                    $mn.Margin = New-TwThickness 0 2 0 0
                    [void]$lStack.Children.Add($mn)
                }
                [Windows.Controls.Grid]::SetColumn($lStack, 1); [void]$g.Children.Add($lStack)
                Set-TwAutomationName $c $langInfo.Display
                $mk = New-TwIcon $(if ($isCur) { [char]0xECCB } else { [char]0xECCA }) 16 $(if ($isCur) { 'Accent' } else { 'Muted' })
                [Windows.Controls.Grid]::SetColumn($mk, 2); [void]$g.Children.Add($mk)
                $c.Child = $g
                [void]$st.BodyHost.Children.Add($c)
            }
        } elseif ($StepNum -eq 2) {
            $st.TitleLabel.Text = Get-TwText 'wizard.level.title'
            $st.DescLabel.Text = Get-TwText 'wizard.level.desc'
            $st.BtnBack.Visibility = 'Visible'
            $st.BtnNext.Visibility = 'Visible'
            $st.BtnApply.Visibility = 'Collapsed'
            $curExp = if ($script:TwSettings.experience -eq 'advanced') { 'advanced' } else { 'basic' }
            $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
            $cards = @(
                @('basic', [string][char]0xE83D, (Get-TwText 'wizard.level.basicTitle'), (Get-TwText 'wizard.level.basicDesc')),
                @('advanced', [string][char]0xE90F, (Get-TwText 'wizard.level.advTitle'), (Get-TwText 'wizard.level.advDesc'))
            )
            foreach ($ci in $cards) {
                $isSel = ($curExp -eq $ci[0])
                $c = New-TwCard $(if ($isSel) { 'SurfaceSelected' } else { 'Card' })
                if ($isSel) { $c.BorderBrush = Get-TwBrush 'Accent' }
                $c.Padding = New-TwThickness 20 18 20 18
                $c.Margin = New-TwThickness 0 0 0 12
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Level = $ci[0]; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    if ($script:TwSettings.experience -ne $info.Level) {
                        $script:TwSettings.experience = $info.Level
                        if (-not $SelfTest) { try { Save-TwSettings } catch {} }
                        Set-TwLogExpanded ($info.Level -eq 'advanced')
                        Set-TwInterfaceLanguage
                        Show-TwPage $script:Page
                    }
                    & $info.Win.Tag.Render $info.Win 2
                })
                $g = New-TwGrid3
                $ic = [Windows.Controls.TextBlock]::new()
                $ic.Text = $ci[1]; $ic.FontFamily = $iconFont; $ic.FontSize = 24
                $ic.Foreground = Get-TwBrush $(if ($isSel) { 'Accent' } else { 'Muted' })
                $ic.VerticalAlignment = 'Center'; $ic.Margin = New-TwThickness 0 0 16 0
                [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$g.Children.Add($ic)
                $sp = [Windows.Controls.StackPanel]::new()
                [void]$sp.Children.Add((New-TwTextBlock $ci[2] 16 'TextPrimary' 'SemiBold'))
                $ds = New-TwTextBlock $ci[3] 13.5 'TextSecondary'; $ds.Margin = New-TwThickness 0 6 0 0
                [void]$sp.Children.Add($ds)
                [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)
                $mk = New-TwIcon $(if ($isSel) { [char]0xECCB } else { [char]0xECCA }) 16 $(if ($isSel) { 'Accent' } else { 'Muted' })
                $mk.Margin = New-TwThickness 12 0 0 0
                [Windows.Controls.Grid]::SetColumn($mk, 2); [void]$g.Children.Add($mk)
                $c.Child = $g
                [void]$st.BodyHost.Children.Add($c)
            }
        } elseif ($StepNum -eq 3) {
            $st.TitleLabel.Text = Get-TwText 'wizard.step2.title'
            $st.DescLabel.Text = Get-TwText 'wizard.step2.desc'
            $st.BtnBack.Visibility = 'Visible'
            $st.BtnNext.Visibility = 'Visible'
            $st.BtnApply.Visibility = 'Collapsed'
            $sug = $st.Suggestion
            if ($sug -and $sug.Reason) {
                $rc = New-TwCard 'SurfaceSelected'
                $rc.BorderBrush = Get-TwBrush 'Accent'
                $rsnColor = if ($sug.Warning) { 'Warning' } else { 'TextPrimary' }
                $rc.Child = New-TwTextBlock $sug.Reason 13.5 $rsnColor 'SemiBold'
                [void]$st.BodyHost.Children.Add($rc)
            }
            $isSimpleSel = ($st.SelectedPreset -eq 'simple')
            $simpleCard = New-TwCard $(if ($isSimpleSel) { 'SurfaceSelected' } else { 'Card' })
            $simpleCard.BorderBrush = Get-TwBrush 'Accent'
            $simpleCard.Cursor = [Windows.Input.Cursors]::Hand
            $simpleCard.Tag = @{ Id = 'simple'; Win = $TargetWin }
            $simpleCard.Add_MouseLeftButtonUp({
                param($sender, $e)
                $info = $sender.Tag
                $info.Win.Tag.SelectedPreset = $info.Id
                & $info.Win.Tag.Render $info.Win 3
            })
            $sg = New-TwGrid3
            $sic = New-TwIcon ([char]0xE77B) 20 'Accent'
            $sic.Margin = New-TwThickness 0 0 12 0
            [Windows.Controls.Grid]::SetColumn($sic, 0); [void]$sg.Children.Add($sic)
            $ssp = [Windows.Controls.StackPanel]::new()
            [void]$ssp.Children.Add((New-TwTextBlock (Get-TwText 'wizard.simpleCardTitle') 14.5 'TextPrimary' 'SemiBold'))
            $sd = New-TwTextBlock (Get-TwText 'wizard.simpleCardDesc') 12.5 'TextSecondary'; $sd.Margin = New-TwThickness 0 3 0 0
            [void]$ssp.Children.Add($sd)
            [Windows.Controls.Grid]::SetColumn($ssp, 1); [void]$sg.Children.Add($ssp)
            $smk = New-TwIcon $(if ($isSimpleSel) { [char]0xECCB } else { [char]0xECCA }) 16 $(if ($isSimpleSel) { 'Accent' } else { 'Muted' })
            $smk.Margin = New-TwThickness 12 0 0 0
            [Windows.Controls.Grid]::SetColumn($smk, 2); [void]$sg.Children.Add($smk)
            $simpleCard.Child = $sg
            [void]$st.BodyHost.Children.Add($simpleCard)
            $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            foreach ($p in $script:TwPresets) {
                if ($p.Id -eq 'custom' -and -not @($script:TwSettings.customTweaks).Count) { continue }
                $isSel = ($p.Id -eq $st.SelectedPreset)
                $isSug = ($sug -and $p.Id -eq $sug.PresetId)
                $pRes = Resolve-TwPresetSelection -PresetIds @($p.Id) -Catalog $script:TwCatalog -StateMap $tweakStates -Experience $script:TwSettings.experience
                $c = New-TwCard $(if ($isSel) { 'SurfaceSelected' } else { 'Card' })
                if ($isSel) { $c.BorderBrush = Get-TwBrush 'Accent' }
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Id = $p.Id; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    $info.Win.Tag.SelectedPreset = $info.Id
                    & $info.Win.Tag.Render $info.Win 3
                })
                $g = New-TwGrid3
                $ic = [Windows.Controls.TextBlock]::new()
                $ic.Text = [string]$p.Icon; $ic.FontFamily = $iconFont; $ic.FontSize = 18
                $ic.Foreground = Get-TwBrush $(if ($isSel) { 'Accent' } else { 'Muted' })
                $ic.VerticalAlignment = 'Center'; $ic.Margin = New-TwThickness 0 0 12 0
                [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$g.Children.Add($ic)

                $sp = [Windows.Controls.StackPanel]::new()
                $tr = [Windows.Controls.WrapPanel]::new()
                [void]$tr.Children.Add((New-TwTextBlock (Get-TwText $p.Name) 14 'TextPrimary' 'SemiBold' -NoWrap))
                [void]$tr.Children.Add((New-TwBadge ((Get-TwText 'preset.countBadge') -f $pRes.AvailableCount) 'SurfaceSecondary' 'TextSecondary'))
                if ($isSug) { [void]$tr.Children.Add((New-TwBadge (Get-TwText 'preset.suggestedBadge') 'SurfaceSecondary' 'Accent')) }
                if ($p.NotOnBattery) { [void]$tr.Children.Add((New-TwBadge (Get-TwText 'preset.acOnlyBadge') 'WarningBg' 'Warning')) }
                [void]$sp.Children.Add($tr)
                $ds = New-TwTextBlock (Get-TwText $p.Desc) 13 'TextSecondary'; $ds.Margin = New-TwThickness 0 4 0 0
                [void]$sp.Children.Add($ds)
                [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)

                $mk = New-TwIcon $(if ($isSel) { [char]0xECCB } else { [char]0xECCA }) 16 $(if ($isSel) { 'Accent' } else { 'Muted' })
                $mk.Margin = New-TwThickness 12 0 0 0
                [Windows.Controls.Grid]::SetColumn($mk, 2); [void]$g.Children.Add($mk)
                $c.Child = $g
                [void]$st.BodyHost.Children.Add($c)
            }
        } else {
            $presetObj = Get-TwPreset $st.SelectedPreset
            if (-not $presetObj) { $presetObj = Get-TwPreset 'safe' }
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            $res = Resolve-TwPresetSelection -PresetIds @($presetObj.Id) -Catalog $script:TwCatalog -StateMap $tweakStates -Experience $script:TwSettings.experience
            $st.TitleLabel.Text = Get-TwText 'wizard.step3.title'
            $st.DescLabel.Text = (Get-TwText 'wizard.step3.desc') -f (Get-TwText $presetObj.Name), $res.AvailableCount
            $st.BtnBack.Visibility = 'Visible'
            $st.BtnNext.Visibility = 'Collapsed'
            $st.BtnApply.Visibility = 'Visible'
            $st.BtnApply.IsEnabled = $script:IsAdmin -and ($res.AvailableCount -gt 0)
            $st.BtnApply.Tag = @{ Id = $presetObj.Id; Selection = $res; Win = $TargetWin }

            if (-not $script:IsAdmin) {
                $roCard = New-TwCard 'WarningBg'
                $roCard.BorderBrush = Get-TwBrush 'WarningBorder'
                $roCard.Child = New-TwTextBlock (Get-TwText 'wizard.readonly') 13 'Warning' 'SemiBold'
                [void]$st.BodyHost.Children.Add($roCard)
            }
            if ($res.NotOnBattery -and $script:State -and $script:State.Sys.DeviceType -eq 'Laptop') {
                $btCard = New-TwCard 'WarningBg'
                $btCard.BorderBrush = Get-TwBrush 'WarningBorder'
                $btCard.Child = New-TwTextBlock (Get-TwText 'preset.batteryWarn') 13 'Warning' 'SemiBold'
                [void]$st.BodyHost.Children.Add($btCard)
            }
            if ($res.AvailableCount -eq 0) {
                [void]$st.BodyHost.Children.Add((New-TwTextBlock (Get-TwText 'preset.previewEmpty') 13.5 'Muted'))
            } else {
                foreach ($t in $res.Tweaks) {
                    $c = New-TwCard
                    if (-not (Test-TwBasicMode)) { Set-TwElementWhy $c $t }
                    $g = New-TwGrid3
                    $sp = [Windows.Controls.StackPanel]::new()
                    [void]$sp.Children.Add((New-TwTextBlock $t.Name 14 'TextPrimary' 'SemiBold'))
                    $catName = if ($script:TwCategories -and $script:TwCategories.Contains($t.Cat)) { $script:TwCategories[$t.Cat] } else { $t.Cat }
                    $summaryText = if ($t.What) { $t.What } else { $t.Desc }
                    [void]$sp.Children.Add((New-TwTextBlock "$catName · $summaryText" 12.5 'TextSecondary'))
                    [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)
                    $cur = Get-TwItemState $t.Id
                    $badge = New-TwBadge (Get-TwStateLabel $cur) 'SurfaceSecondary' $(if ($cur -eq 'On') { 'Success' } else { 'TextSecondary' })
                    [Windows.Controls.Grid]::SetColumn($badge, 2); [void]$g.Children.Add($badge)
                    $c.Child = $g
                    [void]$st.BodyHost.Children.Add($c)
                }
                if ($res.SkippedAdvanced.Count -gt 0) {
                    $skipText = Get-TwText 'preset.skippedAdvanced'
                    foreach ($sk in $res.SkippedAdvanced) {
                        $c = New-TwCard 'SurfaceMuted'
                        $g = New-TwGrid3
                        $sp = [Windows.Controls.StackPanel]::new()
                        [void]$sp.Children.Add((New-TwTextBlock $sk.Name 13 'Muted'))
                        [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)
                        $badge = New-TwBadge $skipText 'SurfaceSecondary' 'Muted'
                        [Windows.Controls.Grid]::SetColumn($badge, 2); [void]$g.Children.Add($badge)
                        $c.Child = $g
                        [void]$st.BodyHost.Children.Add($c)
                    }
                }
            }
        }
        $st.BodyScroll.ScrollToTop()
    }
    $state.Render = $renderStep

    $btnSkip.Tag = $wizWin
    $btnSkip.Add_Click({
        param($sender, $e)
        $w = $sender.Tag
        Save-TwPresetSettings -MarkWizard
        $w.Close()
    })
    $btnNewPcWiz.Tag = $wizWin
    $btnNewPcWiz.Add_Click({
        param($sender, $e)
        $w = $sender.Tag
        Save-TwPresetSettings -MarkWizard
        $w.Close()
        if (-not $SelfTest) { Show-TwNewPcWizard }
    })
    $btnBack.Tag = $wizWin
    $btnBack.Add_Click({
        param($sender, $e)
        $w = $sender.Tag
        if ($w.Tag.Step -gt 1) { & $w.Tag.Render $w ($w.Tag.Step - 1) }
    })
    $btnNext.Tag = $wizWin
    $btnNext.Add_Click({
        param($sender, $e)
        $w = $sender.Tag
        if ($w.Tag.Step -lt 4) { & $w.Tag.Render $w ($w.Tag.Step + 1) }
    })
    $btnApply.Add_Click({
        param($sender, $e)
        $info = $sender.Tag
        $w = $info.Win
        $script:SelectedPreset = $info.Id
        $script:SelectedAddons = @()
        $script:PresetUiInit = $true
        Save-TwPresetSettings -MarkWizard
        $w.Close()
        Invoke-TwPresetApply -PresetIds @($info.Id) -Selection $info.Selection -SkipPrompt
    })
    $wizWin.Add_Closed({
        if (-not $SelfTest -and -not $script:TwSettings.wizardCompleted) {
            Save-TwPresetSettings -MarkWizard
        }
    })

    & $renderStep $wizWin 1
    return [pscustomobject]@{ Window = $wizWin; RenderStep = $renderStep }
}

function Show-TwWizard {
    $wiz = New-TwWizardWindow
    [void]$wiz.Window.ShowDialog()
    if ($script:Page -eq 'presets' -or $script:Page -eq 'overview') { Show-TwPage $script:Page }
}

function New-TwNewPcWizardWindow {
    $dlg = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dlg.Owner = $win; $dlg.WindowStartupLocation = 'CenterOwner' }
    else { $dlg.WindowStartupLocation = 'CenterScreen' }
    $dlg.Width = 860; $dlg.Height = 640; $dlg.MinWidth = 720; $dlg.MinHeight = 520
    $dlg.Title = Get-TwText 'newpc.title'
    $dlg.Background = Get-TwBrush 'BgBase'; $dlg.Foreground = Get-TwBrush 'TextPrimary'
    $langInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dlg.FontFamily = [Windows.Media.FontFamily]::new($(if ($langInfo -and $langInfo.Font) { $langInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dlg.FontSize = 14
    $dlg.Resources = $win.Resources
    Enable-TwDialogEsc $dlg

    $root = [Windows.Controls.Grid]::new()
    foreach ($h in @([Windows.GridLength]::Auto, (New-Object Windows.GridLength(1, 'Star')), [Windows.GridLength]::Auto)) {
        $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = $h; [void]$root.RowDefinitions.Add($rd)
    }

    $topBar = [Windows.Controls.DockPanel]::new(); $topBar.Margin = New-TwThickness 24 20 24 12
    $btnClose = New-TwButton (Get-TwText 'wizard.skip') 'Btn'
    [Windows.Controls.DockPanel]::SetDock($btnClose, 'Right')
    $hdr = [Windows.Controls.StackPanel]::new()
    $stepLabel = New-TwTextBlock '' 12 'Accent' 'SemiBold'
    $titleLabel = New-TwTextBlock '' 22 'TextPrimary' 'SemiBold'
    $descLabel = New-TwTextBlock '' 14 'TextSecondary'; $descLabel.Margin = New-TwThickness 0 4 0 0
    [void]$hdr.Children.Add($stepLabel); [void]$hdr.Children.Add($titleLabel); [void]$hdr.Children.Add($descLabel)
    [void]$topBar.Children.Add($btnClose); [void]$topBar.Children.Add($hdr)
    [Windows.Controls.Grid]::SetRow($topBar, 0); [void]$root.Children.Add($topBar)

    $bodyScroll = [Windows.Controls.ScrollViewer]::new()
    $bodyScroll.VerticalScrollBarVisibility = 'Auto'; $bodyScroll.Padding = New-TwThickness 24 8 24 12
    Enable-TwSmoothScroll $bodyScroll
    $bodyHost = [Windows.Controls.StackPanel]::new()
    $bodyScroll.Content = $bodyHost
    [Windows.Controls.Grid]::SetRow($bodyScroll, 1); [void]$root.Children.Add($bodyScroll)

    $footer = [Windows.Controls.Border]::new()
    $footer.Background = Get-TwBrush 'BgChrome'; $footer.BorderBrush = Get-TwBrush 'Line'
    $footer.BorderThickness = New-TwThickness 0 1 0 0; $footer.Padding = New-TwThickness 24 12 24 12
    $footDock = [Windows.Controls.DockPanel]::new()
    $btnBack = New-TwButton (Get-TwText 'wizard.back') 'Btn'
    [Windows.Controls.DockPanel]::SetDock($btnBack, 'Left')
    $rightBtns = [Windows.Controls.StackPanel]::new(); $rightBtns.Orientation = 'Horizontal'
    [Windows.Controls.DockPanel]::SetDock($rightBtns, 'Right')
    $btnSkipStep = New-TwButton (Get-TwText 'newpc.skipStep') 'Btn'
    $btnNext = New-TwButton (Get-TwText 'wizard.next') 'BtnAccent'
    $btnFinish = New-TwButton (Get-TwText 'newpc.finishBtn') 'BtnAccent'
    [void]$rightBtns.Children.Add($btnSkipStep); [void]$rightBtns.Children.Add($btnNext); [void]$rightBtns.Children.Add($btnFinish)
    [void]$footDock.Children.Add($btnBack); [void]$footDock.Children.Add($rightBtns)
    $footer.Child = $footDock
    [Windows.Controls.Grid]::SetRow($footer, 2); [void]$root.Children.Add($footer)
    $dlg.Content = $root

    $suggestedId = if ($script:State -and $script:State.Suggestion -and $script:State.Suggestion.PresetId) { [string]$script:State.Suggestion.PresetId } else { 'safe' }
    $recClean = [ordered]@{}
    foreach ($cItem in @($script:TwCleanup)) {
        if ($cItem.Rec -and -not $cItem.Danger) { $recClean[$cItem.Id] = $true }
    }
    $st = @{
        Window = $dlg; Step = 1; Measured = $false; SelectedPreset = $suggestedId
        SelectedApps = [ordered]@{}; SelectedClean = $recClean; SkippedSteps = @{}
        StepLabel = $stepLabel; TitleLabel = $titleLabel; DescLabel = $descLabel
        BodyHost = $bodyHost; BodyScroll = $bodyScroll
        BtnBack = $btnBack; BtnSkipStep = $btnSkipStep; BtnNext = $btnNext; BtnFinish = $btnFinish
        Render = $null; Completed = $false
    }
    $dlg.Tag = $st

    $renderStep = {
        param($TargetWin, [int]$StepNum)
        $s = $TargetWin.Tag
        $s.Step = $StepNum
        $s.StepLabel.Text = (Get-TwText 'newpc.step') -f $StepNum, 5
        $s.BtnBack.Visibility = if ($StepNum -gt 1) { 'Visible' } else { 'Collapsed' }
        $s.BtnSkipStep.Visibility = if ($StepNum -lt 5) { 'Visible' } else { 'Collapsed' }
        $s.BtnNext.Visibility = if ($StepNum -lt 5) { 'Visible' } else { 'Collapsed' }
        $s.BtnFinish.Visibility = if ($StepNum -eq 5) { 'Visible' } else { 'Collapsed' }
        $s.BodyHost.Children.Clear()

        if ($StepNum -eq 1) {
            $s.TitleLabel.Text = Get-TwText 'newpc.s1.title'
            $s.DescLabel.Text = Get-TwText 'newpc.s1.desc'
            $card = New-TwCard
            $sp = [Windows.Controls.StackPanel]::new()
            if ($s.Measured) {
                [void]$sp.Children.Add((New-TwTextBlock (Get-TwText 'newpc.s1.done') 14 'Success' 'SemiBold'))
            } else {
                $btnM = New-TwButton (Get-TwText 'newpc.s1.btn') 'BtnAccent'
                $btnM.HorizontalAlignment = 'Left'; $btnM.Margin = New-TwThickness 0 4 0 0
                $btnM.Tag = $TargetWin
                $btnM.Add_Click({
                    param($sender, $e)
                    $tw = $sender.Tag
                    if (-not $SelfTest) {
                        . (Join-Path $AppDir 'Metrics.ps1')
                        try {
                            Save-TwMetrics (Get-TwMetrics)
                            $tw.Tag.Measured = $true
                        } catch { [void](Show-TwMessage $_.Exception.Message) }
                    } else {
                        $tw.Tag.Measured = $true
                    }
                    & $tw.Tag.Render $tw 1
                })
                [void]$sp.Children.Add($btnM)
            }
            $card.Child = $sp
            [void]$s.BodyHost.Children.Add($card)
        } elseif ($StepNum -eq 2) {
            $s.TitleLabel.Text = Get-TwText 'newpc.s2.title'
            $s.DescLabel.Text = Get-TwText 'newpc.s2.desc'
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            foreach ($p in @($script:TwPresets | Where-Object { $_.Primary })) {
                $isSel = ($s.SelectedPreset -eq $p.Id)
                $pRes = Resolve-TwPresetSelection -PresetIds @($p.Id) -Catalog $script:TwCatalog -StateMap $tweakStates -Experience $script:TwSettings.experience
                $c = New-TwCard $(if ($isSel) { 'SurfaceSelected' } else { 'Card' })
                if ($isSel) { $c.BorderBrush = Get-TwBrush 'Accent' }
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Id = $p.Id; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    $info.Win.Tag.SelectedPreset = if ($info.Win.Tag.SelectedPreset -eq $info.Id) { '' } else { $info.Id }
                    & $info.Win.Tag.Render $info.Win 2
                })
                $sp = [Windows.Controls.StackPanel]::new()
                $tr = [Windows.Controls.WrapPanel]::new()
                [void]$tr.Children.Add((New-TwTextBlock (Get-TwText $p.Name) 14 'TextPrimary' 'SemiBold' -NoWrap))
                [void]$tr.Children.Add((New-TwBadge ((Get-TwText 'preset.countBadge') -f $pRes.AvailableCount) 'SurfaceSecondary' 'TextSecondary'))
                [void]$sp.Children.Add($tr)
                [void]$sp.Children.Add((New-TwTextBlock (Get-TwText $p.Desc) 13 'TextSecondary'))
                $c.Child = $sp
                [void]$s.BodyHost.Children.Add($c)
            }
        } elseif ($StepNum -eq 3) {
            $s.TitleLabel.Text = Get-TwText 'newpc.s3.title'
            $s.DescLabel.Text = Get-TwText 'newpc.s3.desc'
            if (-not $script:TwSettings.wingetEnabled) {
                $optCard = New-TwCard 'SurfaceSelected'; $optCard.BorderBrush = Get-TwBrush 'Accent'
                $osp = [Windows.Controls.StackPanel]::new()
                [void]$osp.Children.Add((New-TwTextBlock (Get-TwText 'sw.optInTitle') 15 'TextPrimary' 'SemiBold'))
                $od = New-TwTextBlock (Get-TwText 'sw.optInDesc') 13 'TextSecondary'; $od.Margin = New-TwThickness 0 6 0 12
                [void]$osp.Children.Add($od)
                $btnOpt = New-TwButton (Get-TwText 'sw.optInBtn') 'BtnAccent'
                $btnOpt.HorizontalAlignment = 'Left'; $btnOpt.Margin = New-TwThickness 0 0 0 0
                $btnOpt.Tag = $TargetWin
                $btnOpt.Add_Click({
                    param($sender, $e)
                    $script:TwSettings.wingetEnabled = $true
                    if (-not $SelfTest) { try { Save-TwSettings } catch {} }
                    & $sender.Tag.Tag.Render $sender.Tag 3
                })
                [void]$osp.Children.Add($btnOpt)
                $optCard.Child = $osp
                [void]$s.BodyHost.Children.Add($optCard)
            } elseif (-not (Test-TwWingetAvailable)) {
                $miss = New-TwCard 'WarningBg'; $miss.BorderBrush = Get-TwBrush 'WarningBorder'
                $msp = [Windows.Controls.StackPanel]::new()
                [void]$msp.Children.Add((New-TwTextBlock (Get-TwText 'sw.missingTitle') 15 'Warning' 'SemiBold'))
                [void]$msp.Children.Add((New-TwTextBlock (Get-TwText 'sw.missingDesc') 13 'TextSecondary'))
                $link = New-TwLinkButton (Get-TwText 'sw.storeLink') $script:TwWingetStoreUrl
                $link.HorizontalAlignment = 'Left'; $link.Margin = New-TwThickness 0 10 0 0
                [void]$msp.Children.Add($link)
                $miss.Child = $msp
                [void]$s.BodyHost.Children.Add($miss)
            } else {
                $catalog = @(Get-TwAppCatalog)
                foreach ($grp in $script:TwAppGroups) {
                    $items = @($catalog | Where-Object { $_.Group -ceq $grp })
                    if (-not $items.Count) { continue }
                    $gh = New-TwTextBlock (Get-TwText ('sw.group.' + $grp)) 14 'Accent' 'SemiBold'
                    $gh.Margin = New-TwThickness 0 10 0 4
                    [void]$s.BodyHost.Children.Add($gh)
                    foreach ($app in $items) {
                        $cb = [Windows.Controls.CheckBox]::new(); $cb.Style = $win.FindResource('Check')
                        $cb.Margin = New-TwThickness 0 3 0 3
                        $cb.Content = "$($app.Name) — $($app.What)"
                        $cb.IsChecked = $s.SelectedApps.Contains($app.Id)
                        $cb.Tag = @{ App = $app; State = $s }
                        $cb.Add_Click({
                            param($sender, $e)
                            $info = $sender.Tag
                            if ($sender.IsChecked) { $info.State.SelectedApps[$info.App.Id] = $info.App }
                            elseif ($info.State.SelectedApps.Contains($info.App.Id)) { $info.State.SelectedApps.Remove($info.App.Id) }
                        })
                        [void]$s.BodyHost.Children.Add($cb)
                    }
                }
            }
        } elseif ($StepNum -eq 4) {
            $s.TitleLabel.Text = Get-TwText 'newpc.s4.title'
            $s.DescLabel.Text = Get-TwText 'newpc.s4.desc'
            foreach ($cItem in @($script:TwCleanup | Where-Object { $_.Rec -and -not $_.Danger })) {
                $cb = [Windows.Controls.CheckBox]::new(); $cb.Style = $win.FindResource('Check')
                $cb.Margin = New-TwThickness 0 5 0 5
                $cb.Content = "$($cItem.Name) — $($cItem.Desc)"
                $cb.IsChecked = [bool]$s.SelectedClean[$cItem.Id]
                $cb.Tag = @{ Id = $cItem.Id; State = $s }
                $cb.Add_Click({
                    param($sender, $e)
                    $info = $sender.Tag
                    if ($sender.IsChecked) { $info.State.SelectedClean[$info.Id] = $true }
                    elseif ($info.State.SelectedClean.Contains($info.Id)) { $info.State.SelectedClean.Remove($info.Id) }
                })
                [void]$s.BodyHost.Children.Add($cb)
            }
        } else {
            $s.TitleLabel.Text = Get-TwText 'newpc.s5.title'
            $s.DescLabel.Text = Get-TwText 'newpc.s5.desc'
            $sumCard = New-TwCard
            $sp = [Windows.Controls.StackPanel]::new()
            $pName = if ($s.SelectedPreset) { $po = Get-TwPreset $s.SelectedPreset; if ($po) { Get-TwText $po.Name } else { '—' } } else { '—' }
            $l1 = New-TwTextBlock ("1. $(Get-TwText 'newpc.s1.title'): $(if ($s.Measured) { Get-TwText 'newpc.s1.done' } else { '—' })") 13.5 'TextPrimary'
            $l2 = New-TwTextBlock ("2. $(Get-TwText 'newpc.s2.title'): $pName") 13.5 'TextPrimary'; $l2.Margin = New-TwThickness 0 6 0 0
            $l3 = New-TwTextBlock ("3. $(Get-TwText 'newpc.s3.title'): $($s.SelectedApps.Count)") 13.5 'TextPrimary'; $l3.Margin = New-TwThickness 0 6 0 0
            $l4 = New-TwTextBlock ("4. $(Get-TwText 'newpc.s4.title'): $($s.SelectedClean.Count)") 13.5 'TextPrimary'; $l4.Margin = New-TwThickness 0 6 0 0
            foreach ($lineEl in @($l1, $l2, $l3, $l4)) { [void]$sp.Children.Add($lineEl) }
            $sumCard.Child = $sp
            [void]$s.BodyHost.Children.Add($sumCard)
            $s.BtnFinish.IsEnabled = (-not $SelfTest) -or $true
        }
        $s.BodyScroll.ScrollToTop()
    }
    $st.Render = $renderStep

    $btnClose.Tag = $dlg
    $btnClose.Add_Click({ param($s, $e) $s.Tag.Close() })
    $btnBack.Tag = $dlg
    $btnBack.Add_Click({ param($s, $e) if ($s.Tag.Tag.Step -gt 1) { & $s.Tag.Tag.Render $s.Tag ($s.Tag.Tag.Step - 1) } })
    $btnSkipStep.Tag = $dlg
    $btnSkipStep.Add_Click({
        param($s, $e)
        $w = $s.Tag; $cur = $w.Tag.Step
        $w.Tag.SkippedSteps[$cur] = $true
        if ($cur -eq 2) { $w.Tag.SelectedPreset = '' }
        elseif ($cur -eq 3) { $w.Tag.SelectedApps.Clear() }
        elseif ($cur -eq 4) { $w.Tag.SelectedClean.Clear() }
        if ($cur -lt 5) { & $w.Tag.Render $w ($cur + 1) }
    })
    $btnNext.Tag = $dlg
    $btnNext.Add_Click({ param($s, $e) if ($s.Tag.Tag.Step -lt 5) { & $s.Tag.Tag.Render $s.Tag ($s.Tag.Tag.Step + 1) } })
    $btnFinish.Tag = $dlg
    $btnFinish.Add_Click({
        param($s, $e)
        $w = $s.Tag; $d = $w.Tag
        if ($d.SelectedPreset) {
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            $sel = Resolve-TwPresetSelection -PresetIds @($d.SelectedPreset) -Catalog $script:TwCatalog -StateMap $tweakStates -Experience $script:TwSettings.experience
            if ($sel -and $sel.Tweaks.Count -gt 0) {
                Invoke-TwPresetApply -PresetIds @($d.SelectedPreset) -Selection $sel -SkipPrompt
            }
        }
        foreach ($aid in $d.SelectedApps.Keys) {
            $script:PendingApps[$aid] = $d.SelectedApps[$aid]
        }
        foreach ($cid in $d.SelectedClean.Keys) {
            $script:CleanSel[$cid] = $true
        }
        $script:TwSettings.pendingAfterMetrics = $true
        if (-not $SelfTest) { try { Save-TwSettings } catch {} }
        Update-TwApplyBar
        $d.Completed = $true
        $w.Close()
    })

    & $renderStep $dlg 1
    return [pscustomobject]@{ Window = $dlg; RenderStep = $renderStep }
}

function Show-TwNewPcWizard {
    $nw = New-TwNewPcWizardWindow
    [void]$nw.Window.ShowDialog()
    if ($nw.Window.Tag.Completed) {
        if ($script:Page -eq 'overview') { Show-TwPage 'overview' }
        if (-not $SelfTest -and ($script:Pending.Count -gt 0 -or $script:PendingApps.Count -gt 0)) {
            [void](Invoke-TwApplyPending)
        }
    }
}

function Open-TwNavPage([string]$Tag) {
    foreach ($nav in $ui.NavList.Items) {
        if ($nav.Tag -and $nav.Tag -eq $Tag) {
            $ui.NavList.SelectedItem = $nav
            break
        }
    }
    Show-TwPage $Tag
}

function Add-TwHealthFixToDraft([string[]]$Ids) {
    if (-not $script:IsAdmin) { [void](Show-TwMessage (Get-TwText 'admin.required')); return 0 }
    $added = 0
    foreach ($id in @($Ids)) {
        if (-not $id) { continue }
        $item = $script:TwCatalog | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if (-not $item) { continue }
        $cur = Get-TwItemState $id
        if ($cur -in 'On', 'NA') { continue }
        Set-TwPendingChange $id 'On'
        $added++
    }
    if ($added -gt 0) {
        $script:PendingMeta = @{ Kind = 'HealthFix'; Skipped = @(); HintKey = 'health.stagedHint' }
        Update-TwApplyBar
    }
    return $added
}

function Start-TwHealthJob {
    if ($SelfTest -or $MeasureStartup) { return }
    $twMap = if ($script:State -and $script:State.Tweaks) { $script:State.Tweaks } else { $null }
    $clSizes = if ($script:CleanSize -and $script:CleanSize.Count) { $script:CleanSize } else { $null }
    Start-TwJob (Get-TwText 'health.running') 'Invoke-TwHealthCheck -TweakStates $TwHealthTweaks -CleanupSizes $TwHealthCleanSizes' @{
        TwHealthTweaks     = $twMap
        TwHealthCleanSizes = $clSizes
    } {
        param($report)
        if ($report) { $script:HealthReport = $report }
        if ($script:Page -eq 'health') { Show-TwPage 'health' }
    }
}

function New-TwHealthGridTable([object[]]$Rows, [string[]]$Props, [string[]]$HeaderKeys, [double[]]$FixedWidths) {
    $wrap = [Windows.Controls.Border]::new()
    $wrap.Background = Get-TwBrush 'BgChrome'
    $wrap.BorderBrush = Get-TwBrush 'Line'
    $wrap.BorderThickness = New-TwThickness 1 1 1 1
    $wrap.CornerRadius = [Windows.CornerRadius]::new(6)

    $grid = [Windows.Controls.Grid]::new()
    for ($c = 0; $c -lt $Props.Count; $c++) {
        $colDef = [Windows.Controls.ColumnDefinition]::new()
        if ($c -lt $FixedWidths.Count -and $FixedWidths[$c] -gt 0) {
            $colDef.Width = [Windows.GridLength]::new($FixedWidths[$c])
        } else {
            $colDef.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star)
        }
        [void]$grid.ColumnDefinitions.Add($colDef)
    }

    # Header row
    $hdrDef = [Windows.Controls.RowDefinition]::new(); $hdrDef.Height = [Windows.GridLength]::Auto
    [void]$grid.RowDefinitions.Add($hdrDef)
    $hdrBg = [Windows.Controls.Border]::new()
    $hdrBg.Background = Get-TwBrush 'SurfaceSecondary'
    $hdrBg.BorderBrush = Get-TwBrush 'Line'
    $hdrBg.BorderThickness = New-TwThickness 0 0 0 1
    [Windows.Controls.Grid]::SetRow($hdrBg, 0)
    [Windows.Controls.Grid]::SetColumnSpan($hdrBg, $Props.Count)
    [void]$grid.Children.Add($hdrBg)
    for ($c = 0; $c -lt $Props.Count; $c++) {
        $htb = New-TwTextBlock (Get-TwText $HeaderKeys[$c]) 12.5 'TextPrimary' 'SemiBold'
        $htb.Margin = New-TwThickness 10 7 10 7
        [Windows.Controls.Grid]::SetRow($htb, 0)
        [Windows.Controls.Grid]::SetColumn($htb, $c)
        [void]$grid.Children.Add($htb)
    }

    # Data rows
    $rIdx = 1
    foreach ($row in @($Rows)) {
        $rDef = [Windows.Controls.RowDefinition]::new(); $rDef.Height = [Windows.GridLength]::Auto
        [void]$grid.RowDefinitions.Add($rDef)
        $rBg = [Windows.Controls.Border]::new()
        $rBg.Background = Get-TwBrush $(if ($rIdx % 2 -eq 0) { 'SurfaceSecondary' } else { 'Card' })
        $rBg.BorderBrush = Get-TwBrush 'Line'
        $rBg.BorderThickness = New-TwThickness 0 0 0 $(if ($rIdx -lt @($Rows).Count) { 1 } else { 0 })
        [Windows.Controls.Grid]::SetRow($rBg, $rIdx)
        [Windows.Controls.Grid]::SetColumnSpan($rBg, $Props.Count)
        [void]$grid.Children.Add($rBg)
        for ($c = 0; $c -lt $Props.Count; $c++) {
            $propName = $Props[$c]
            $val = if ($row.PSObject.Properties[$propName]) { [string]$row.$propName } else { '' }
            $color = if ($c -eq 0) { 'TextPrimary' } else { 'TextSecondary' }
            $weight = if ($c -eq 0) { 'SemiBold' } else { 'Normal' }
            $ctb = New-TwTextBlock $val 12.5 $color $weight
            $ctb.Margin = New-TwThickness 10 7 10 7
            [Windows.Controls.Grid]::SetRow($ctb, $rIdx)
            [Windows.Controls.Grid]::SetColumn($ctb, $c)
            [void]$grid.Children.Add($ctb)
        }
        $rIdx++
    }
    $wrap.Child = $grid
    return $wrap
}

function Show-TwHealth {
    $ui.PageTitle.Text = Get-TwText 'nav.health'
    $ui.PageHint.Text = Get-TwText 'health.hint'

    $report = $script:HealthReport
    if (-not $report) {
        $introCard = New-TwCard
        $ip = [Windows.Controls.StackPanel]::new()
        $it = New-TwTextBlock (Get-TwText 'health.intro') 14 'TextPrimary'
        $it.Margin = New-TwThickness 0 0 0 12
        [void]$ip.Children.Add($it)
        $btnRun = New-TwButton (Get-TwText 'health.run') 'BtnAccent'
        $btnRun.HorizontalAlignment = 'Left'
        $btnRun.IsEnabled = ($null -eq $script:Job)
        $btnRun.Add_Click({ Start-TwHealthJob })
        [void]$ip.Children.Add($btnRun)
        $introCard.Child = $ip
        Add-TwContent $introCard
        return
    }

    $sc = $report.Score
    $fresh = Test-TwHealthCacheFresh $report
    $scoreColor = if ($null -eq $sc.Score) { 'Muted' }
                  elseif ($sc.Score -ge 75) { 'Success' }
                  elseif ($sc.Score -ge 50) { 'Warning' }
                  else { 'Danger' }

    # Hero score card
    $hero = New-TwCard
    $hp = [Windows.Controls.StackPanel]::new()
    $topGrid = [Windows.Controls.Grid]::new()
    [void]$topGrid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
    $cRight = [Windows.Controls.ColumnDefinition]::new(); $cRight.Width = [Windows.GridLength]::Auto
    [void]$topGrid.ColumnDefinitions.Add($cRight)

    $left = [Windows.Controls.StackPanel]::new()
    $scoreRow = [Windows.Controls.StackPanel]::new(); $scoreRow.Orientation = 'Horizontal'
    $scoreNum = if ($null -ne $sc.Score) { "$($sc.Score) / 100" } else { Get-TwText 'state.na' }
    $numTb = New-TwTextBlock $scoreNum 28 $scoreColor 'SemiBold' -NoWrap
    $numTb.Margin = New-TwThickness 0 0 14 0
    [void]$scoreRow.Children.Add($numTb)
    $verdictStack = [Windows.Controls.StackPanel]::new(); $verdictStack.VerticalAlignment = 'Center'
    [void]$verdictStack.Children.Add((New-TwTextBlock (Get-TwText 'health.scoreLabel') 12 'Muted' -NoWrap))
    [void]$verdictStack.Children.Add((New-TwTextBlock ([string]$sc.VerdictText) 15 'TextPrimary' 'SemiBold'))
    [void]$scoreRow.Children.Add($verdictStack)
    [void]$left.Children.Add($scoreRow)

    if ($null -ne $sc.Score) {
        $bar = [Windows.Controls.ProgressBar]::new()
        $bar.Height = 5; $bar.Maximum = 100; $bar.Value = [double]$sc.Score
        $bar.Margin = New-TwThickness 0 10 16 6
        $bar.Background = Get-TwBrush 'Line'; $bar.Foreground = Get-TwBrush $scoreColor; $bar.BorderThickness = New-TwThickness 0 0 0 0
        [void]$left.Children.Add($bar)
    }

    $tsKey = if ($fresh) { 'health.checkedAt' } else { 'health.cacheStale' }
    $tsTb = New-TwTextBlock ((Get-TwText $tsKey) -f [string]$report.CapturedLocal) 12 'Muted'
    $tsTb.Margin = New-TwThickness 0 2 0 0
    [void]$left.Children.Add($tsTb)
    [Windows.Controls.Grid]::SetColumn($left, 0)
    [void]$topGrid.Children.Add($left)

    $rightBtns = [Windows.Controls.StackPanel]::new()
    $rightBtns.Orientation = 'Horizontal'; $rightBtns.VerticalAlignment = 'Center'
    $btnFormula = New-TwButton (Get-TwText $(if ($script:HealthFormulaExpanded) { 'health.hideFormula' } else { 'health.howCalculated' }))
    $btnFormula.Margin = New-TwThickness 0 0 8 0
    $btnFormula.Add_Click({
        $script:HealthFormulaExpanded = -not $script:HealthFormulaExpanded
        Show-TwPage 'health'
    })
    [void]$rightBtns.Children.Add($btnFormula)
    $btnRe = New-TwButton (Get-TwText 'health.rerun') 'BtnAccent'
    $btnRe.IsEnabled = ($null -eq $script:Job)
    $btnRe.Add_Click({ Start-TwHealthJob })
    [void]$rightBtns.Children.Add($btnRe)
    [Windows.Controls.Grid]::SetColumn($rightBtns, 1)
    [void]$topGrid.Children.Add($rightBtns)
    [void]$hp.Children.Add($topGrid)

    if ($script:HealthFormulaExpanded -and $sc.Breakdown -and @($sc.Breakdown).Count) {
        $expBox = [Windows.Controls.Border]::new()
        $expBox.Background = Get-TwBrush 'SurfaceSecondary'
        $expBox.BorderBrush = Get-TwBrush 'Line'
        $expBox.BorderThickness = New-TwThickness 1 1 1 1
        $expBox.CornerRadius = [Windows.CornerRadius]::new(6)
        $expBox.Padding = New-TwThickness 12 10 12 10
        $expBox.Margin = New-TwThickness 0 12 0 0
        $ep = [Windows.Controls.StackPanel]::new()
        $exTb = New-TwTextBlock (Get-TwText 'health.formulaExplain') 12.5 'TextSecondary'
        $exTb.Margin = New-TwThickness 0 0 0 8
        [void]$ep.Children.Add($exTb)
        $tbl = New-TwHealthGridTable @($sc.Breakdown) @('Name', 'Points', 'Note') @('health.col.module', 'health.col.points', 'health.col.status') @(260, 100, 0)
        [void]$ep.Children.Add($tbl)
        $expBox.Child = $ep
        [void]$hp.Children.Add($expBox)
    }

    $hero.Child = $hp
    Add-TwContent $hero

    # Module cards (B-E)
    foreach ($mod in @($report.Modules)) {
        if (-not $mod) { continue }
        $card = New-TwCard
        $mp = [Windows.Controls.StackPanel]::new()

        $hdrGrid = [Windows.Controls.Grid]::new()
        [void]$hdrGrid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
        $hc = [Windows.Controls.ColumnDefinition]::new(); $hc.Width = [Windows.GridLength]::Auto
        [void]$hdrGrid.ColumnDefinitions.Add($hc)

        $mTitle = New-TwTextBlock ([string]$mod.Title) 16 'TextPrimary' 'SemiBold'
        [Windows.Controls.Grid]::SetColumn($mTitle, 0)
        [void]$hdrGrid.Children.Add($mTitle)

        $badgeText = if ($mod.HasData) { "$($mod.EarnedPoints) / $($mod.MaxPoints)" } else { Get-TwText 'state.na' }
        $badgeFg = if (-not $mod.HasData) { 'Muted' }
                   elseif ($mod.EarnedPoints -eq $mod.MaxPoints) { 'Success' }
                   elseif ($mod.EarnedPoints -ge [math]::Ceiling($mod.MaxPoints * 0.6)) { 'Warning' }
                   else { 'Danger' }
        $badge = New-TwBadge $badgeText 'SurfaceSecondary' $badgeFg
        [Windows.Controls.Grid]::SetColumn($badge, 1)
        [void]$hdrGrid.Children.Add($badge)
        [void]$mp.Children.Add($hdrGrid)

        if ($mod.Summary) {
            $sumTb = New-TwTextBlock ([string]$mod.Summary) 13.5 'TextSecondary'
            $sumTb.Margin = New-TwThickness 0 6 0 4
            [void]$mp.Children.Add($sumTb)
        }
        if ($mod.Note) {
            $noteTb = New-TwTextBlock ([string]$mod.Note) 12.5 'Muted'
            $noteTb.Margin = New-TwThickness 0 0 0 6
            [void]$mp.Children.Add($noteTb)
        }

        # Component / detail table (e.g. anti-cheat readiness)
        if ($mod.Rows -and @($mod.Rows).Count) {
            $rowTbl = New-TwHealthGridTable @($mod.Rows) @('Component', 'State', 'Meaning') @('health.col.component', 'health.col.state', 'health.col.meaning') @(220, 155, 0)
            $rowTbl.Margin = New-TwThickness 0 6 0 8
            [void]$mp.Children.Add($rowTbl)
        }

        # Findings list
        foreach ($f in @($mod.Findings)) {
            if (-not $f) { continue }
            $fBox = [Windows.Controls.Border]::new()
            $fBox.Background = Get-TwBrush 'SurfaceSecondary'
            $fBox.BorderBrush = Get-TwBrush $(if ($f.Severity -eq 'Danger') { 'Danger' } elseif ($f.Severity -eq 'Warn') { 'Warning' } else { 'Line' })
            $fBox.BorderThickness = New-TwThickness 1 1 1 1
            $fBox.CornerRadius = [Windows.CornerRadius]::new(6)
            $fBox.Padding = New-TwThickness 12 8 12 8
            $fBox.Margin = New-TwThickness 0 6 0 0

            $fg = [Windows.Controls.Grid]::new()
            [void]$fg.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
            $fc = [Windows.Controls.ColumnDefinition]::new(); $fc.Width = [Windows.GridLength]::Auto
            [void]$fg.ColumnDefinitions.Add($fc)

            $ft = [Windows.Controls.StackPanel]::new()
            [void]$ft.Children.Add((New-TwTextBlock ([string]$f.What) 13.5 'TextPrimary' 'SemiBold'))
            if ($f.Why) {
                $fWhy = New-TwTextBlock ([string]$f.Why) 12.5 'TextSecondary'
                $fWhy.Margin = New-TwThickness 0 3 0 0
                [void]$ft.Children.Add($fWhy)
            }
            [Windows.Controls.Grid]::SetColumn($ft, 0)
            [void]$fg.Children.Add($ft)

            $actWrap = [Windows.Controls.StackPanel]::new()
            $actWrap.Orientation = 'Horizontal'; $actWrap.VerticalAlignment = 'Center'; $actWrap.Margin = New-TwThickness 12 0 0 0
            $actKind = if ($f.PSObject.Properties['ActionKind']) { [string]$f.ActionKind } else { '' }
            if ($actKind -eq 'StageTweaks' -and $f.ActionData) {
                $bFix = New-TwButton (Get-TwText 'health.fix') 'BtnAccent'
                $bFix.Tag = @($f.ActionData)
                $bFix.IsEnabled = $script:IsAdmin
                $bFix.Add_Click({ param($s, $e) [void](Add-TwHealthFixToDraft @($s.Tag)) })
                [void]$actWrap.Children.Add($bFix)
            } elseif ($actKind -eq 'OpenCleanup') {
                $bCl = New-TwButton (Get-TwText 'health.openCleanup') 'BtnAccent'
                $bCl.Add_Click({ Open-TwNavPage 'cleanup' })
                [void]$actWrap.Children.Add($bCl)
            } elseif ($actKind -eq 'OpenStartup') {
                $bSt = New-TwButton (Get-TwText 'health.openStartup')
                $bSt.Add_Click({ Open-TwNavPage 'startup' })
                [void]$actWrap.Children.Add($bSt)
            } elseif ($actKind -eq 'DisableStartup' -and $f.ActionData) {
                $bDis = New-TwButton (Get-TwText 'health.disableStartup')
                $bDis.Tag = $f.ActionData
                $bDis.IsEnabled = $script:IsAdmin -and -not (Test-TwStartupProtected $f.ActionData)
                $bDis.Add_Click({
                    param($s, $e)
                    $it = $s.Tag
                    if (-not $script:IsAdmin -or -not $it) { return }
                    $msg = (Get-TwText 'health.disableStartupConfirm') -f $it.Name
                    if ((Show-TwMessage $msg 'YesNo' 'Question') -ne 'Yes') { return }
                    Start-TwJob ((Get-TwText 'nav.startup') + ' · ' + $it.Name) 'Set-TwStartupItem $TwItem $false' @{ TwItem = $it } {
                        $script:HealthReport = $null
                        Update-TwState
                    }
                })
                [void]$actWrap.Children.Add($bDis)
            } elseif ($actKind -eq 'Link' -and $f.ActionData) {
                $bLk = New-TwLinkButton ([string]$f.ActionLabel) ([string]$f.ActionData)
                [void]$actWrap.Children.Add($bLk)
            }
            if ($actWrap.Children.Count) {
                [Windows.Controls.Grid]::SetColumn($actWrap, 1)
                [void]$fg.Children.Add($actWrap)
            }
            $fBox.Child = $fg
            [void]$mp.Children.Add($fBox)
        }

        # Module-level mass restore button or official links
        $footerWrap = [Windows.Controls.WrapPanel]::new()
        $footerWrap.Margin = New-TwThickness 0 10 0 0
        if ($mod.RestoreItems -and @($mod.RestoreItems).Count) {
            $bRest = New-TwButton (Get-TwText 'health.restoreDefaults') 'BtnAccent'
            $bRest.Margin = New-TwThickness 0 0 8 4
            $bRest.Tag = @($mod.RestoreItems)
            $bRest.IsEnabled = $script:IsAdmin
            $bRest.Add_Click({
                param($s, $e)
                Start-TwPreview @{ Kind = 'RestoreDefaults'; Items = @($s.Tag); Batch = $true }
            })
            [void]$footerWrap.Children.Add($bRest)
        }
        foreach ($lk in @($mod.Links)) {
            if (-not $lk -or -not $lk.Title -or -not $lk.Url) { continue }
            $bL = New-TwLinkButton ([string]$lk.Title) ([string]$lk.Url)
            $bL.Margin = New-TwThickness 0 0 8 4
            [void]$footerWrap.Children.Add($bL)
        }
        if ($footerWrap.Children.Count) { [void]$mp.Children.Add($footerWrap) }

        $card.Child = $mp
        Add-TwContent $card
    }
}

function Show-TwOverview {
    $ui.PageTitle.Text = (Get-TwText 'nav.overview')
    $ui.PageHint.Text = Get-TwText 'overview.hint'
    if (-not $script:State) { Add-TwContent (New-TwTextBlock (Get-TwText 'tools.loading') 14 'Muted'); return }
    $s = $script:State

    if ($script:StarPromptPending) {
        Add-TwContent (New-TwStarPromptCard)
    }
    if ($script:TwSettings.pendingAfterMetrics) {
        $afterCard = New-TwCard 'SurfaceSelected'
        $afterCard.BorderBrush = Get-TwBrush 'Accent'
        $aDock = [Windows.Controls.DockPanel]::new()
        $btnAfter = New-TwButton (Get-TwText 'newpc.afterBtn') 'BtnAccent'
        [Windows.Controls.DockPanel]::SetDock($btnAfter, 'Right')
        $btnAfter.Add_Click({
            Start-TwJob (Get-TwText 'metrics.capture') 'Save-TwMetrics (Get-TwMetrics); $true' @{} {
                param($ok)
                if ($ok -eq $true) {
                    $script:TwSettings.pendingAfterMetrics = $false
                    try { Save-TwSettings } catch {}
                    Open-TwNavPage 'results'
                } else {
                    [void](Show-TwMessage (Get-TwText 'plan.failed'))
                }
            }
        })
        [void]$aDock.Children.Add($btnAfter)
        $aTxt = New-TwTextBlock (Get-TwText 'newpc.afterBanner') 13.5 'TextPrimary' 'SemiBold'
        $aTxt.VerticalAlignment = 'Center'; $aTxt.Margin = New-TwThickness 0 0 12 0
        [void]$aDock.Children.Add($aTxt)
        $afterCard.Child = $aDock
        Add-TwContent $afterCard
    }

    $rec = @($script:TwCatalog | Where-Object { $_.Rec -and (-not (Test-TwBasicMode) -or $_.Level -eq 'Basic') -and (Get-TwItemState $_.Id) -ne 'NA' })
    $done = @($rec | Where-Object { (Get-TwItemState $_.Id) -eq 'On' }).Count
    $card = New-TwCard 'SurfaceSelected'
    $card.BorderBrush = Get-TwBrush 'Accent'
    $sp = [Windows.Controls.StackPanel]::new()
    $activeIds = @(Get-TwActivePresetIds)
    if ($activeIds.Count -gt 0) {
        $modeRes = Resolve-TwPresetSelection -PresetIds $activeIds -Catalog $script:TwCatalog -StateMap $s.Tweaks -Experience $script:TwSettings.experience
        $modeNames = @($modeRes.Presets | ForEach-Object { Get-TwText $_.Name }) -join ' + '
        [void]$sp.Children.Add((New-TwTextBlock ((Get-TwText 'overview.mode') -f $modeNames, $modeRes.Percent, $modeRes.AppliedCount, $modeRes.AvailableCount) 16 'TextPrimary' 'SemiBold'))
        $mb = [Windows.Controls.ProgressBar]::new()
        $mb.Height = 4; $mb.Maximum = 100; $mb.Value = $modeRes.Percent
        $mb.Background = Get-TwBrush 'Line'; $mb.Foreground = Get-TwBrush 'Accent'
        $mb.BorderThickness = New-TwThickness 0 0 0 0; $mb.Margin = New-TwThickness 0 8 0 12
        [void]$sp.Children.Add($mb)
    } else {
        $modeRow = [Windows.Controls.DockPanel]::new(); $modeRow.Margin = New-TwThickness 0 0 0 12
        $btnMode = New-TwButton (Get-TwText 'overview.modeOpen') 'Btn'
        [Windows.Controls.DockPanel]::SetDock($btnMode, 'Right')
        $btnMode.Add_Click({
            foreach ($nav in $ui.NavList.Items) {
                if ($nav.Tag -eq 'presets') { $ui.NavList.SelectedItem = $nav; break }
            }
        })
        [void]$modeRow.Children.Add($btnMode)
        $mn = New-TwTextBlock (Get-TwText 'overview.modeNone') 14 'TextPrimary' 'SemiBold'
        $mn.VerticalAlignment = 'Center'
        [void]$modeRow.Children.Add($mn)
        [void]$sp.Children.Add($modeRow)
    }
    [void]$sp.Children.Add((New-TwTextBlock ((Get-TwText 'overview.recs') -f $done, $rec.Count) 18 'TextPrimary' 'SemiBold'))
    $left = @($rec | Where-Object { (Get-TwItemState $_.Id) -ne 'On' } | ForEach-Object { $_.Name })
    $hint = if ($left.Count) { (Get-TwText 'overview.left') + ' · ' + ($left -join ' · ') } else { Get-TwText 'rec.done' }
    $h = New-TwTextBlock $hint 13 'TextSecondary'; $h.Margin = New-TwThickness 0 4 0 0; [void]$sp.Children.Add($h)
    $ovRecLabel = if (Test-TwBasicMode) { Get-TwText 'tools.applyBasic' } else { Get-TwText 'tools.applyAll' }
    $btnOvRec = New-TwButton $ovRecLabel 'BtnAccent'
    $btnOvRec.HorizontalAlignment = 'Left'; $btnOvRec.Margin = New-TwThickness 0 0 0 0
    $btnOvRec.IsEnabled = $script:IsAdmin
    $btnOvRec.Add_Click({ Invoke-TwRecommendedPrompt '' })
    $btnNewPc = New-TwButton (Get-TwText 'overview.newPcBtn') 'Btn'
    $btnNewPc.Add_Click({ Show-TwNewPcWizard })
    $ovBtns = New-TwRow @($btnOvRec, $btnNewPc)
    $ovBtns.Margin = New-TwThickness 0 12 0 0
    [void]$sp.Children.Add($ovBtns)
    $card.Child = $sp; Add-TwContent $card

    Add-TwHeader (Get-TwText 'overview.system')
    $c = New-TwCard; $p = [Windows.Controls.StackPanel]::new()
    $sys = $s.Sys
    $unknown = Get-TwText 'overview.unknown'
    $os = switch ($sys.Os) { 'Win10' { Get-TwText 'overview.win10' } 'Win11' { Get-TwText 'overview.win11' } default { $unknown } }
    $device = switch ($sys.DeviceType) { 'Laptop' { Get-TwText 'overview.laptop' } 'PC' { Get-TwText 'overview.desktop' } }
    $virtual = if ($sys.Sandbox) { Get-TwText 'overview.sandbox' } elseif ($sys.VM) { Get-TwText 'overview.vm' }
    $model = (@($sys.Model, $device, $virtual) | Where-Object { $_ }) -join ' · '
    $gpu = if ($sys.Gpu) { $sys.Gpu } else { $unknown }
    if ($sys.HybridGpu) { $gpu += ' · ' + (Get-TwText 'overview.hybrid') }
    $ram = if ($sys.RamGB) { (Get-TwText 'overview.ram') -f $sys.RamGB } else { $unknown }
    $disk = if ($sys.SystemDisk -in 'HDD', 'SSD') { $sys.SystemDisk } else { $unknown }
    $version = (Get-TwText 'overview.os') -f $os, $sys.Edition, $sys.DisplayVersion, $sys.Architecture, $sys.Build, $sys.UBR, $sys.Language
    foreach ($line in @($model, $sys.Cpu, $gpu, $ram, ((Get-TwText 'overview.disk') -f $disk), $version)) {
        if (-not $line) { continue }
        $tb = New-TwTextBlock $line 13; $tb.Margin = New-TwThickness 0 2 0 2; [void]$p.Children.Add($tb)
    }
    $c.Child = $p; Add-TwContent $c

    Add-TwHeader (Get-TwText 'overview.guard')
    $c = New-TwCard; $p = [Windows.Controls.StackPanel]::new()
    foreach ($g in $s.Guard) {
        $row = [Windows.Controls.StackPanel]::new(); $row.Orientation = 'Horizontal'; $row.Margin = New-TwThickness 0 4 0 4
        $mark = if ($g.Ok -eq $true) { New-TwIcon ([char]0xE73E) 14 'Success' } elseif ($null -eq $g.Ok) { New-TwIcon ([char]0xE9CE) 14 'Warning' } else { New-TwIcon ([char]0xE711) 14 'Danger' }
        $mark.Width = 24
        [void]$row.Children.Add($mark)
        $n = New-TwTextBlock $g.Name 13.5 'TextPrimary' 'SemiBold' -NoWrap; $n.Width = 230; [void]$row.Children.Add($n)
        [void]$row.Children.Add((New-TwTextBlock $g.Detail 13.5 'Muted' -NoWrap))
        [void]$p.Children.Add($row)
    }
    $c.Child = $p; Add-TwContent $c

    Add-TwHeader (Get-TwText 'overview.tips')
    $c = New-TwCard; $p = [Windows.Controls.StackPanel]::new()
    foreach ($tip in @((Get-TwText 'overview.tip1'), (Get-TwText 'overview.tip2'), (Get-TwText 'overview.tip3'))) {
        $tb = New-TwTextBlock $tip 13; $tb.Margin = New-TwThickness 0 3 0 3; [void]$p.Children.Add($tb)
    }
    $c.Child = $p; Add-TwContent $c
}

function Show-TwStartup {
    $ui.PageTitle.Text = (Get-TwText 'nav.startup')
    $ui.PageHint.Text = Get-TwText 'startup.hint'
    if (-not $script:State) { return }
    $i = 0
    foreach ($it in $script:State.Startup) {
        $card = New-TwCard; $g = New-TwGrid3
        $cb = New-Object Windows.Controls.CheckBox
        $cb.Style = $win.FindResource('Switch'); $cb.VerticalAlignment = 'Center'; $cb.Margin = New-TwThickness 0 0 16 0
        Enable-TwSwitchKeys $cb
        $cb.IsChecked = [bool]$it.Enabled; $cb.Tag = $i; $cb.IsEnabled = $script:IsAdmin -and -not (Test-TwStartupProtected $it)
        Set-TwAutomationName $cb "$($it.Name) — $(if ($it.Enabled) { Get-TwText 'state.on' } else { Get-TwText 'state.off' })"
        $cb.Add_Click({ param($s, $e)
            $item = $script:State.Startup[[int]$s.Tag]
            Start-TwJob ((Get-TwText 'nav.startup') + ' · ' + $item.Name) 'Set-TwStartupItem $TwItem $TwEnable' @{ TwItem = $item; TwEnable = ($s.IsChecked -eq $true) } { Update-TwState } })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)
        $txt = [Windows.Controls.StackPanel]::new()
        [void]$txt.Children.Add((New-TwTextBlock $it.Name 14 'TextPrimary' 'SemiBold' -NoWrap))
        $cmd = New-TwTextBlock ([string]$it.Command) 12 'Muted' -NoWrap; $cmd.Margin = New-TwThickness 0 3 0 0; $cmd.ToolTip = [string]$it.Command
        [void]$txt.Children.Add($cmd)
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)
        $b = New-TwBadge $it.Scope 'SurfaceSecondary' 'TextSecondary'
        [Windows.Controls.Grid]::SetColumn($b, 2); [void]$g.Children.Add($b)
        $card.Child = $g; Add-TwContent $card
        $i++
    }
}

function Start-TwCleanupSizeJob([switch]$Force) {
    if ($SelfTest -or $MeasureStartup -or $script:Job) { return }
    $stale = (-not $script:CleanSize.Count) -or (([datetime]::UtcNow - $script:CleanSizeAt).TotalMinutes -ge 5)
    if (-not $Force -and -not $stale) { return }
    $script:CleanCalcSeq++
    $seq = $script:CleanCalcSeq
    $script:CleanSizeInFlight = $true
    Start-TwJob (Get-TwText 'clean.calculate') '$r = @{}; $i = 0; foreach ($c in $script:TwCleanup) { if (-not (Test-TwAvailable $c)) { continue }; $i++; Send-TwProgress ([int](100 * $i / $script:TwCleanup.Count)) $c.Name; try { $r[$c.Id] = [int64](@(& $c.Size) | Select-Object -Last 1) } catch { $r[$c.Id] = [int64]0 } }; [pscustomobject]@{ Seq = $TwSeq; Sizes = $r }' @{ TwSeq = $seq } {
        param($res)
        $script:CleanSizeInFlight = $false
        if (-not $res -or $res.Seq -ne $script:CleanCalcSeq) { return }
        $script:CleanSize = if ($res.Sizes) { $res.Sizes } else { @{} }
        $script:CleanSizeAt = [datetime]::UtcNow
        if ($script:Page -eq 'cleanup') { Show-TwPage 'cleanup' }
    }
}

function Update-TwCleanupStickyBar {
    if (-not $script:CleanFooterText -or -not $script:CleanFooterRun) { return }
    $avail = @($script:TwCleanup | Where-Object { Test-TwAvailable $_ })
    $sum = Get-TwCleanupSummary $avail $script:CleanSel $script:CleanSize
    if ($sum.SelectedCount -eq 0) {
        $script:CleanFooterText.Text = Get-TwText 'clean.stickyNone'
    } else {
        $sizeLabel = if ($script:CleanSizeInFlight -and -not $script:CleanSize.Count) { Get-TwText 'clean.calculating' } else { Format-TwSize $sum.TotalBytes }
        $script:CleanFooterText.Text = (Get-TwText 'clean.stickyBar') -f $sum.SelectedCount, $sizeLabel
    }
    $script:CleanFooterRun.IsEnabled = $script:IsAdmin -and ($sum.SelectedCount -gt 0)
}

function Show-TwCleanup {
    $ui.PageTitle.Text = (Get-TwText 'nav.cleanup')
    $ui.PageHint.Text = Get-TwText 'clean.hint'
    $stale = (-not $script:CleanSize.Count) -or (([datetime]::UtcNow - $script:CleanSizeAt).TotalMinutes -ge 5)
    $willCalc = (-not $SelfTest) -and (-not $MeasureStartup) -and (-not $script:Job) -and $stale

    $bSize = New-TwButton (Get-TwText 'clean.size'); $bSize.Margin = New-TwThickness 0 0 0 0
    $bSize.Add_Click({ Start-TwCleanupSizeJob -Force; if ($script:Page -eq 'cleanup') { Show-TwPage 'cleanup' } })
    Add-TwContent (New-TwRow @($bSize))

    $total = [int64]0
    foreach ($c in $script:TwCleanup) {
        if (-not (Test-TwAvailable $c)) { continue }
        $card = New-TwCard $(if ($c.Danger) { 'WarningBg' } else { 'Card' })
        if ($c.Danger) { $card.BorderBrush = Get-TwBrush 'WarningBorder' }
        $g = New-TwGrid3
        $cb = New-Object Windows.Controls.CheckBox; $cb.Style = $win.FindResource('Check'); $cb.Margin = New-TwThickness 0 2 14 0; $cb.VerticalAlignment = 'Top'
        $cb.IsChecked = [bool]$script:CleanSel[$c.Id]; $cb.Tag = $c.Id
        Set-TwAutomationName $cb $c.Name
        $cb.Add_Click({ param($s, $e) $script:CleanSel[$s.Tag] = ($s.IsChecked -eq $true); Update-TwCleanupStickyBar })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)

        $txt = [Windows.Controls.StackPanel]::new()
        $titleRow = [Windows.Controls.WrapPanel]::new()
        [void]$titleRow.Children.Add((New-TwTextBlock $c.Name 14 'TextPrimary' 'SemiBold'))
        if ($c.Danger) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'badge.danger') 'SurfaceSecondary' 'Warning')) }
        [void]$txt.Children.Add($titleRow)
        $w = New-TwTextBlock $(if ($c.What) { $c.What } else { $c.Desc }) 13.5 'TextSecondary'; $w.Margin = New-TwThickness 0 4 0 0; [void]$txt.Children.Add($w)
        if ($c.Affects) {
            $a = New-TwTextBlock $c.Affects 12 $(if ($c.Danger) { 'Warning' } else { 'Muted' }); $a.Margin = New-TwThickness 0 2 0 0; [void]$txt.Children.Add($a)
        }
        if ($c.Targets -and $c.Targets.Count) {
            $tWrap = [Windows.Controls.StackPanel]::new(); $tWrap.Margin = New-TwThickness 0 4 0 0
            $tBtn = [Windows.Controls.Button]::new()
            $tBtn.Content = Get-TwText 'clean.whatDeleted'
            $tBtn.Foreground = Get-TwBrush 'Accent'
            $tBtn.Background = [Windows.Media.Brushes]::Transparent
            $tBtn.BorderThickness = New-TwThickness 0 0 0 0
            $tBtn.Padding = New-TwThickness 0 2 0 2; $tBtn.FontSize = 12
            $tBtn.HorizontalAlignment = 'Left'; $tBtn.Cursor = [Windows.Input.Cursors]::Hand
            $tBox = [Windows.Controls.Border]::new()
            $tBox.Background = Get-TwBrush 'SurfaceMuted'; $tBox.BorderBrush = Get-TwBrush 'Line'
            $tBox.BorderThickness = New-TwThickness 1 1 1 1; $tBox.CornerRadius = [Windows.CornerRadius]::new(4)
            $tBox.Padding = New-TwThickness 10 6 10 6; $tBox.Margin = New-TwThickness 0 4 0 0; $tBox.Visibility = 'Collapsed'
            $tList = [Windows.Controls.StackPanel]::new()
            foreach ($tp in $c.Targets) {
                $tItem = New-TwTextBlock $tp 12 'TextSecondary'
                $tItem.FontFamily = [Windows.Media.FontFamily]::new('Cascadia Mono, Consolas')
                $tItem.Margin = New-TwThickness 0 1 0 1
                [void]$tList.Children.Add($tItem)
            }
            $tBox.Child = $tList
            $tBtn.Tag = $tBox
            $tBtn.Add_Click({
                param($s, $e)
                if ($s.Tag.Visibility -eq 'Visible') { $s.Tag.Visibility = 'Collapsed'; $s.Content = Get-TwText 'clean.whatDeleted' }
                else { $s.Tag.Visibility = 'Visible'; $s.Content = Get-TwText 'clean.hideDeleted' }
            })
            [void]$tWrap.Children.Add($tBtn); [void]$tWrap.Children.Add($tBox)
            [void]$txt.Children.Add($tWrap)
        }
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)

        $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        $sizeText = if ($script:CleanSize.ContainsKey($c.Id)) {
            $v = [int64]$script:CleanSize[$c.Id]
            if ($v -lt 0) { (Get-TwText 'clean.actual') } else { $total += $v; Format-TwSize $v }
        } elseif ($script:CleanSizeInFlight -or $willCalc) {
            Get-TwText 'clean.calculating'
        } else { '—' }
        $sz = New-TwTextBlock $sizeText 13.5 'TextPrimary' 'SemiBold' -NoWrap; $sz.MinWidth = 96; $sz.TextAlignment = 'Right'; $sz.Margin = New-TwThickness 12 0 0 0
        [void]$right.Children.Add($sz)
        [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
        $card.Child = $g; Add-TwContent $card
    }
    if ($script:CleanSize.Count) { $ui.PageHint.Text += '  ' + ((Get-TwText 'clean.total') -f (Format-TwSize $total)) }

    # Sticky bottom bar
    $bar = [Windows.Controls.DockPanel]::new()
    $bRun = New-TwButton (Get-TwText 'clean.submit') 'BtnAccent'
    [Windows.Controls.DockPanel]::SetDock($bRun, 'Right')
    $bRun.Add_Click({
        $picked = @($script:TwCleanup | Where-Object { $script:CleanSel[$_.Id] -and (Test-TwAvailable $_) })
        $ids = @($picked | ForEach-Object { $_.Id })
        if (-not $ids.Count) { return }
        $danger = @($picked | Where-Object { $_.Danger })
        $msg = (Get-TwText 'clean.ask') + [Environment]::NewLine + ($picked.Name -join [Environment]::NewLine)
        if ((Show-TwMessage $msg 'YesNo' $(if ($danger.Count) { 'Warning' } else { 'Question' })) -ne 'Yes') { return }
        Start-TwJob (Get-TwText 'nav.cleanup') 'if ($TwIds.Count -gt 1) { Protect-TwBatch $script:TwCatalog }; $null = Invoke-TwCleanup $TwIds' @{ TwIds = $ids } {
            $script:CleanSize = @{}; $script:CleanSizeAt = [datetime]::MinValue; Update-TwState
        }
    })
    $summaryTb = New-TwTextBlock '' 14 'TextPrimary' 'SemiBold'
    $summaryTb.VerticalAlignment = 'Center'
    [void]$bar.Children.Add($bRun); [void]$bar.Children.Add($summaryTb)
    $script:CleanFooterText = $summaryTb
    $script:CleanFooterRun = $bRun
    $ui.PageFooter.Child = $bar
    $ui.PageFooter.Visibility = 'Visible'
    Update-TwCleanupStickyBar

    if ($willCalc) { Start-TwCleanupSizeJob }
}

function Show-TwMove {
    $ui.PageTitle.Text = Get-TwText 'nav.move'
    $ui.PageHint.Text = Get-TwText 'move.hint'
    if (-not $script:State) { return }
    if (-not $script:TwVolumes.Count) { $ui.PageHint.Text = Get-TwText 'move.none'; return }
    $label = New-TwTextBlock (Get-TwText 'move.drive') 13.5 'TextSecondary' 'SemiBold'
    $label.VerticalAlignment = 'Center'
    $combo = New-Object Windows.Controls.ComboBox
    $combo.MinWidth = 190; $combo.Margin = New-TwThickness 12 0 0 0; $combo.Padding = New-TwThickness 8 5 8 5
    foreach ($volume in $script:TwVolumes) {
        $option = New-Object Windows.Controls.ComboBoxItem
        $option.Tag = $volume.DeviceID
        $option.Content = '{0}  ·  {1}' -f $volume.DeviceID, (Format-TwSize $volume.FreeSpace)
        [void]$combo.Items.Add($option)
        if ($option.Tag -eq $script:TwSettings.targetDrive) { $combo.SelectedItem = $option }
    }
    $combo.Add_SelectionChanged({
        param($s, $e)
        if (-not $s.SelectedItem) { return }
        $old = $script:TwSettings.targetDrive
        $script:TwSettings.targetDrive = $s.SelectedItem.Tag
        try { Save-TwSettings } catch {
            $script:TwSettings.targetDrive = $old
            [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
        }
        $script:MoveSel = @{}; $script:MoveSize = @{}
        Update-TwState
    })
    Add-TwContent (New-TwRow @($label, $combo))
    $bSize = New-TwButton (Get-TwText 'clean.size'); $bSize.Margin = New-TwThickness 0 0 0 0
    $bSize.Add_Click({
        Start-TwJob (Get-TwText 'clean.calculate') '$r = @{}; foreach ($m in $script:TwMoves) { if ($m.Kind -eq "Setting") { continue }; $state = Get-TwMoveState $m; if ($state -eq "Absent") { continue }; $p = if ($state -eq "Moved") { Get-TwMovedPath $m } else { $m.Src }; $r[$m.Id] = Get-TwDirBytes $p }; $r' @{} {
            param($r) $script:MoveSize = $r; Show-TwPage 'move'
        }
    })
    $bGo = New-TwButton (Get-TwText 'move.go') 'BtnAccent'; $bGo.IsEnabled = $script:IsAdmin
    $bGo.Add_Click({
        $ids = @($script:TwMoves | Where-Object { $script:MoveSel[$_.Id] -and $script:State.Moves[$_.Id] -eq 'OnSource' } | ForEach-Object { $_.Id })
        if (-not $ids.Count) { [void](Show-TwMessage (Get-TwText 'move.select')); return }
        if ((Show-TwMessage ((Get-TwText 'move.ask') -f $script:TwSettings.targetDrive) 'YesNo' 'Question') -ne 'Yes') { return }
        Start-TwJob (Get-TwText 'move.go') 'if ($TwIds.Count -gt 1) { Protect-TwBatch $script:TwCatalog }; $null = Invoke-TwMoves $TwIds' @{ TwIds = $ids } { $script:MoveSize = @{}; $script:MoveSel = @{}; Update-TwState }
    })
    $bBack = New-TwButton (Get-TwText 'move.restore'); $bBack.IsEnabled = $script:IsAdmin
    $bBack.Add_Click({
        $ids = @($script:TwMoves | Where-Object { $script:MoveSel[$_.Id] -and $script:State.Moves[$_.Id] -eq 'Moved' } | ForEach-Object { $_.Id })
        if (-not $ids.Count) { [void](Show-TwMessage (Get-TwText 'move.select')); return }
        if ((Show-TwMessage (Get-TwText 'move.askRestore') 'YesNo' 'Question') -ne 'Yes') { return }
        Start-TwJob (Get-TwText 'move.restore') 'if ($TwIds.Count -gt 1) { Protect-TwBatch $script:TwCatalog }; $null = Invoke-TwMoves $TwIds $true' @{ TwIds = $ids } { $script:MoveSize = @{}; $script:MoveSel = @{}; Update-TwState }
    })
    Add-TwContent (New-TwRow @($bSize, $bGo, $bBack))
    $shown = 0
    foreach ($m in $script:TwMoves) {
        $state = $script:State.Moves[$m.Id]
        if ($state -notin 'OnSource', 'Moved') { continue }
        $shown++
        $card = New-TwCard; $g = New-TwGrid3
        $cb = New-Object Windows.Controls.CheckBox; $cb.Style = $win.FindResource('Check'); $cb.Margin = New-TwThickness 0 0 14 0
        $cb.IsChecked = [bool]$script:MoveSel[$m.Id]; $cb.Tag = $m.Id; $cb.IsEnabled = ($state -ne 'Absent')
        Set-TwAutomationName $cb $m.Name
        $cb.Add_Click({ param($s, $e) $script:MoveSel[$s.Tag] = ($s.IsChecked -eq $true) })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)
        $txt = [Windows.Controls.StackPanel]::new()
        [void]$txt.Children.Add((New-TwTextBlock $m.Name 14 'TextPrimary' 'SemiBold'))
        $d = New-TwTextBlock $m.Desc 12.5 'TextSecondary'; $d.Margin = New-TwThickness 0 4 0 0; [void]$txt.Children.Add($d)
        if ($m.Kind -ne 'Setting') {
            $dest = if ($state -eq 'Moved') { Get-TwMovedPath $m } else { Get-TwMoveDest $m.Src }
            $pth = New-TwTextBlock ("$($m.Src)  →  $dest") 12 'Muted' -NoWrap
            $pth.ToolTip = $pth.Text; $pth.Margin = New-TwThickness 0 3 0 0; [void]$txt.Children.Add($pth)
        }
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)
        $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        $badge = if ($state -eq 'Moved') { New-TwBadge (Get-TwText 'state.moved') 'SurfaceSecondary' 'Success' }
                 else { New-TwBadge (Get-TwText 'state.source') 'WarningBg' 'Warning' }
        [void]$right.Children.Add($badge)
        $sizeText = if ($script:MoveSize.ContainsKey($m.Id)) { Format-TwSize ([int64]$script:MoveSize[$m.Id]) } else { '' }
        $sz = New-TwTextBlock $sizeText 13.5 'TextPrimary' 'SemiBold' -NoWrap; $sz.Width = 80; $sz.TextAlignment = 'Right'; $sz.Margin = New-TwThickness 12 0 0 0
        [void]$right.Children.Add($sz)
        [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
        $card.Child = $g; Add-TwContent $card
    }
    if (-not $shown) { Add-TwContent (New-TwTextBlock (Get-TwText 'move.empty')) }
    $c = New-TwCard 'SurfaceMuted'
    $c.Child = New-TwTextBlock (Get-TwText 'move.note') 12.5 'Muted'
    Add-TwContent $c
}

function Show-TwOosu {
    $ui.PageTitle.Text = Get-TwText 'nav.oosu'
    $exe = Get-TwOosuExe
    $ui.PageHint.Text = if ($exe) { (Get-TwText 'oosu.found') -f $exe } else { (Get-TwText 'oosu.missing') -f $script:TwOosuSite }
    $b1 = New-TwButton (Get-TwText 'oosu.apply') 'BtnAccent'
    $b1.IsEnabled = $script:IsAdmin -and [bool]$exe -and (Test-TwOosuProfile)
    $b1.Add_Click({
        if ((Show-TwMessage (Get-TwText 'oosu.ask') 'YesNo' 'Warning') -eq 'Yes') {
            Start-TwJob (Get-TwText 'nav.oosu') 'Protect-TwBatch $script:TwCatalog; $null = Invoke-TwOosu' @{} { Update-TwState }
        }
    })
    $b2 = New-TwButton (Get-TwText 'oosu.open'); $b2.IsEnabled = [bool]$exe -and $script:IsAdmin
    $b2.Add_Click({ Start-Process -FilePath (Get-TwOosuExe) })
    $b3 = New-TwButton (Get-TwText 'oosu.review')
    $b3.IsEnabled = Test-Path -LiteralPath $script:TwOosuConfig
    $b3.Add_Click({ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $script:TwOosuConfig) })
    Add-TwContent (New-TwRow @($b1, $b2, $b3))
    $c = New-TwCard
    $c.Child = New-TwTextBlock (Get-TwText 'oosu.note') 13
    Add-TwContent $c
}

function Show-TwSoftware {
    $ui.PageTitle.Text = Get-TwText 'nav.software'
    $ui.PageHint.Text = Get-TwText 'sw.hint'

    if (-not $script:TwSettings.wingetEnabled) {
        $optCard = New-TwCard 'SurfaceSelected'
        $optCard.BorderBrush = Get-TwBrush 'Accent'
        $sp = [Windows.Controls.StackPanel]::new()
        [void]$sp.Children.Add((New-TwTextBlock (Get-TwText 'sw.optInTitle') 16 'TextPrimary' 'SemiBold'))
        $desc = New-TwTextBlock (Get-TwText 'sw.optInDesc') 13.5 'TextSecondary'
        $desc.Margin = New-TwThickness 0 8 0 14
        [void]$sp.Children.Add($desc)
        $btnEnable = New-TwButton (Get-TwText 'sw.optInBtn') 'BtnAccent'
        $btnEnable.HorizontalAlignment = 'Left'; $btnEnable.Margin = New-TwThickness 0 0 0 0
        Set-TwAutomationName $btnEnable (Get-TwText 'sw.optInBtn')
        $btnEnable.Add_Click({
            $script:TwSettings.wingetEnabled = $true
            if (-not $SelfTest) {
                try { Save-TwSettings } catch {
                    $script:TwSettings.wingetEnabled = $false
                    [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message)); return
                }
            }
            Show-TwPage 'software'
        })
        [void]$sp.Children.Add($btnEnable)
        $optCard.Child = $sp
        Add-TwContent $optCard
        return
    }

    if (-not (Test-TwWingetAvailable)) {
        $missCard = New-TwCard 'WarningBg'
        $missCard.BorderBrush = Get-TwBrush 'WarningBorder'
        $sp = [Windows.Controls.StackPanel]::new()
        [void]$sp.Children.Add((New-TwTextBlock (Get-TwText 'sw.missingTitle') 16 'Warning' 'SemiBold'))
        $desc = New-TwTextBlock (Get-TwText 'sw.missingDesc') 13.5 'TextSecondary'
        $desc.Margin = New-TwThickness 0 8 0 14
        [void]$sp.Children.Add($desc)
        $storeBtn = New-TwLinkButton (Get-TwText 'sw.storeLink') $script:TwWingetStoreUrl
        $storeBtn.HorizontalAlignment = 'Left'; $storeBtn.Margin = New-TwThickness 0 0 0 0
        [void]$sp.Children.Add($storeBtn)
        $missCard.Child = $sp
        Add-TwContent $missCard
        return
    }

    $btnCheck = New-TwButton (Get-TwText 'tools.refresh')
    $btnCheck.HorizontalAlignment = 'Left'; $btnCheck.Margin = New-TwThickness 0 0 0 8
    $btnCheck.IsEnabled = -not [bool]$script:Job
    $btnCheck.Add_Click({
        if ($SelfTest -or $script:Job) { return }
        Start-TwJob (Get-TwText 'tools.refresh') 'Get-TwWingetInstalledIds' @{} {
            param($map)
            if ($map -is [hashtable]) { $script:InstalledAppIds = $map; $script:InstalledAppsLoaded = $true }
            if ($script:Page -eq 'software') { Show-TwPage 'software' }
        }
    })
    Add-TwContent $btnCheck

    $catalog = @(Get-TwAppCatalog)
    foreach ($grp in $script:TwAppGroups) {
        $items = @($catalog | Where-Object { $_.Group -ceq $grp })
        if (-not $items.Count) { continue }
        Add-TwHeader (Get-TwText ('sw.group.' + $grp))
        foreach ($app in $items) {
            $isPending = $script:PendingApps.Contains($app.Id)
            $isInst = [bool]$script:InstalledAppIds[$app.Id]
            $card = New-TwCard $(if ($isPending) { 'SurfaceSelected' } else { 'Card' })
            if ($isPending) { $card.BorderBrush = Get-TwBrush 'Accent' }
            $grid = New-TwGrid3

            $cb = [Windows.Controls.CheckBox]::new()
            $cb.Style = $win.FindResource('Check')
            $cb.IsChecked = $isPending
            $cb.Margin = New-TwThickness 0 0 12 0
            $cb.VerticalAlignment = 'Center'
            Enable-TwSwitchKeys $cb
            Set-TwAutomationName $cb "$($app.Name) ($($app.Id))"
            $cb.Tag = @{ App = $app; Card = $card }
            $cb.Add_Click({
                param($sender, $e)
                $info = $sender.Tag
                if ($sender.IsChecked) {
                    $script:PendingApps[$info.App.Id] = $info.App
                    $info.Card.Background = Get-TwBrush 'SurfaceSelected'
                    $info.Card.BorderBrush = Get-TwBrush 'Accent'
                } else {
                    if ($script:PendingApps.Contains($info.App.Id)) { $script:PendingApps.Remove($info.App.Id) }
                    $info.Card.Background = Get-TwBrush 'Card'
                    $info.Card.BorderBrush = Get-TwBrush 'Line'
                }
                Update-TwApplyBar
            })
            [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$grid.Children.Add($cb)

            $sp = [Windows.Controls.StackPanel]::new()
            $titleRow = [Windows.Controls.WrapPanel]::new()
            [void]$titleRow.Children.Add((New-TwTextBlock $app.Name 14 'TextPrimary' 'SemiBold' -NoWrap))
            $idTb = New-TwTextBlock ("  " + $app.Id) 12 'Muted' -NoWrap
            $idTb.VerticalAlignment = 'Center'
            [void]$titleRow.Children.Add($idTb)
            [void]$sp.Children.Add($titleRow)
            if ($app.What) {
                $wt = New-TwTextBlock $app.What 12.5 'TextSecondary'
                $wt.Margin = New-TwThickness 0 2 0 0
                [void]$sp.Children.Add($wt)
            }
            [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$grid.Children.Add($sp)

            if ($isInst) {
                $badge = New-TwBadge (Get-TwText 'sw.installed') 'SurfaceSecondary' 'Success'
                [Windows.Controls.Grid]::SetColumn($badge, 2); [void]$grid.Children.Add($badge)
            }
            $card.Child = $grid
            Add-TwContent $card
        }
    }
}

function Show-TwBackup {
    $ui.PageTitle.Text = (Get-TwText 'nav.backup')
    $ui.PageHint.Text = Get-TwText 'backup.hint'
    $b1 = New-TwButton (Get-TwText 'backup.restore') 'BtnAccent'; $b1.Margin = New-TwThickness 0 0 0 0; $b1.IsEnabled = $script:IsAdmin
    $b1.Add_Click({ Start-TwJob (Get-TwText 'backup.restore') '$null = New-TwRestorePoint' })
    $b2 = New-TwButton (Get-TwText 'backup.button'); $b2.IsEnabled = $script:IsAdmin
    $b2.Add_Click({ Start-TwJob (Get-TwText 'backup.folder') '$null = New-TwBackup $script:TwCatalog' @{} { Show-TwPage 'backup' } })
    $b3 = New-TwButton (Get-TwText 'backup.folder'); $b3.Add_Click({ Start-Process explorer.exe ('"{0}"' -f $script:TwBackupDir) })
    $b4 = New-TwButton (Get-TwText 'backup.logs'); $b4.Add_Click({ Start-Process explorer.exe ('"{0}"' -f $script:TwLogDir) })
    $b5 = New-TwButton (Get-TwText 'backup.system'); $b5.IsEnabled = $script:IsAdmin; $b5.Add_Click({ Start-Process rstrui.exe })
    $bUndo = New-TwButton (Get-TwText 'backup.saveUndo')
    $bUndo.Add_Click({
        . (Join-Path $AppDir 'History.ps1')
        try {
            $savedUndo = Save-TwEmergencyUndo
            [void](Show-TwMessage ((Get-TwText 'backup.undoSaved') -f $savedUndo.Path))
        } catch {
            [void](Show-TwMessage $_.Exception.Message 'OK' 'Warning')
        }
    })
    Add-TwContent (New-TwRow @($b1, $b2, $b3, $b4, $b5))
    $undoRow = New-TwRow @($bUndo); $undoRow.Margin = New-TwThickness 0 8 0 0
    Add-TwContent $undoRow
    Add-TwHeader (Get-TwText 'backup.heading')
    . (Join-Path $AppDir 'History.ps1')
    $dirs = @(Get-TwBackupHistory)
    if (-not $dirs.Count) { Add-TwContent (New-TwTextBlock (Get-TwText 'backup.empty') 13.5 'Muted') }
    foreach ($d in $dirs) {
        $c = New-TwCard; $c.Padding = New-TwThickness 16 8 16 8
        $modes = @($d.Modes | ForEach-Object { Get-TwText (Get-TwPreset $_).Name })
        $modeText = if ($d.Legacy) { Get-TwText 'history.legacy' } elseif ($modes.Count) { $modes -join ' + ' } else { Get-TwText 'history.manual' }
        $grid = New-TwGrid3
        $label = New-TwTextBlock ((Get-TwText 'history.label') -f $d.Date.ToString('g'), $modeText) 13
        $label.VerticalAlignment = 'Center'
        [Windows.Controls.Grid]::SetColumn($label,1); [void]$grid.Children.Add($label)
        $restore = New-TwButton (Get-TwText 'history.restore')
        $restore.IsEnabled = $script:IsAdmin; $restore.Tag = $d
        $restore.Add_Click({
            param($sender,$e)
            Start-TwPreview @{ Kind='Snapshot'; Snapshot=$sender.Tag.Name; Modes=$sender.Tag.Modes; Batch=$true }
        })
        [Windows.Controls.Grid]::SetColumn($restore,2); [void]$grid.Children.Add($restore)
        $c.Child = $grid; Add-TwContent $c
    }
    Add-TwContent (New-TwTextBlock (Get-TwText 'history.hint') 13 'TextSecondary')
    $c = New-TwCard 'SurfaceMuted'
    $c.Child = New-TwTextBlock (Get-TwText 'backup.note') 12.5 'Muted'
    Add-TwContent $c

    Add-TwHeader (Get-TwText 'backup.dangerZone')
    $dz = New-TwCard 'DangerBg'
    $dz.BorderBrush = Get-TwBrush 'Danger'
    $dzSp = [Windows.Controls.StackPanel]::new()
    [void]$dzSp.Children.Add((New-TwTextBlock (Get-TwText 'backup.dangerHint') 13.5 'TextSecondary'))
    $btnRev = New-TwButton (Get-TwText 'tools.revert') 'BtnDanger'
    $btnRev.HorizontalAlignment = 'Left'; $btnRev.Margin = New-TwThickness 0 12 0 0
    $btnRev.IsEnabled = $script:IsAdmin -and [bool]$script:State
    $btnRev.Add_Click({
        $question = if ($script:TwSystemInfo.Os -eq 'Win10') { Get-TwText 'ask.revert10' } else { Get-TwText 'ask.revert' }
        if ((Show-TwMessage $question 'YesNo' 'Warning') -ne 'Yes') { return }
        if ((Show-TwMessage (Get-TwText 'backup.revertConfirm2') 'YesNo' 'Warning') -ne 'Yes') { return }
        Start-TwPreview @{ Kind = 'RevertAll'; Batch = $true }
    })
    [void]$dzSp.Children.Add($btnRev)
    $dz.Child = $dzSp
    Add-TwContent $dz
}

function Show-TwRepair {
    $ui.PageTitle.Text = Get-TwText 'nav.repair'
    $ui.PageHint.Text = Get-TwText 'repair.hint'
    $noteCard = New-TwCard 'SurfaceMuted'
    $noteCard.Child = New-TwTextBlock (Get-TwText 'repair.note') 13 'TextSecondary'
    Add-TwContent $noteCard

    $groups = @('system', 'network', 'storage', 'reports')
    foreach ($grp in $groups) {
        $items = @($script:TwRepairs | Where-Object { $_.Group -eq $grp })
        if (-not $items.Count) { continue }
        Add-TwHeader (Get-TwText ('repair.group.' + $grp))
        foreach ($r in $items) {
            $avail = $true
            if ($r.Id -eq 'rep.battery' -and $script:State -and $script:State.Sys) {
                $avail = ($script:State.Sys.HasBattery -eq $true)
            } elseif ($r.Id -eq 'rep.trim' -and $script:State -and $script:State.Sys) {
                $avail = ($script:State.Sys.SystemDisk -ne 'HDD')
            }
            $card = New-TwCard $(if ($r.Caution) { 'WarningBg' } else { 'Card' })
            if ($r.Caution) { $card.BorderBrush = Get-TwBrush 'WarningBorder' }
            if (-not (Test-TwBasicMode)) { Set-TwElementWhy $card $r }
            $g = New-TwGrid3
            $txt = [Windows.Controls.StackPanel]::new()
            $titleRow = [Windows.Controls.WrapPanel]::new()
            [void]$titleRow.Children.Add((New-TwTextBlock $r.Name 14 'TextPrimary' 'SemiBold'))
            $rBadges = 0
            if ($r.Caution) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'badge.caution') 'SurfaceSecondary' 'Warning')); $rBadges++ }
            if ($r.ReadOnly -and $rBadges -lt 2) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.diag') 'SurfaceSecondary' 'TextSecondary')); $rBadges++ }
            if ($r.Cancellable -and $rBadges -lt 2) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.cancel') 'SurfaceSecondary' 'TextSecondary')); $rBadges++ }
            if ($r.Admin -and $rBadges -lt 2) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.admin') 'SurfaceSecondary' 'TextSecondary')); $rBadges++ }
            [void]$txt.Children.Add($titleRow)
            $rw = New-TwTextBlock $(if ($r.What) { $r.What } else { $r.Desc }) 13.5 'TextSecondary'; $rw.Margin = New-TwThickness 0 4 0 0
            [void]$txt.Children.Add($rw)
            if ($r.Affects) {
                $ra = New-TwTextBlock $r.Affects 12 'Muted'; $ra.Margin = New-TwThickness 0 2 0 0
                [void]$txt.Children.Add($ra)
            }
            [void]$txt.Children.Add((New-TwDetailsToggle $r.Desc $r.Why $r.Id))
            if (-not $avail) {
                $un = New-TwTextBlock (Get-TwText 'state.na') 12 'Warning'; $un.Margin = New-TwThickness 0 3 0 0
                [void]$txt.Children.Add($un)
            }
            if ($script:RepairResults.ContainsKey($r.Id) -and $script:RepairResults[$r.Id].Text) {
                $resBox = New-TwTextBlock $script:RepairResults[$r.Id].Text 12 'Accent'
                $resBox.Margin = New-TwThickness 0 5 0 0
                [void]$txt.Children.Add($resBox)
            }
            [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)

            $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'; $right.Margin = New-TwThickness 12 0 0 0
            if ($r.Id -eq 'rep.reliability') {
                $btnRel = New-TwButton (Get-TwText 'repair.openRelMon') 'Btn'
                $btnRel.Add_Click({ Start-Process -FilePath "$env:SystemRoot\System32\perfmon.exe" -ArgumentList '/rel' })
                [void]$right.Children.Add($btnRel)
            }
            if ($script:RepairResults.ContainsKey($r.Id) -and $script:RepairResults[$r.Id].ReportPath -and
                (Test-Path -LiteralPath $script:RepairResults[$r.Id].ReportPath -PathType Leaf)) {
                $btnOpen = New-TwButton (Get-TwText 'repair.openReport') 'Btn'
                $btnOpen.Tag = $script:RepairResults[$r.Id].ReportPath
                $btnOpen.Add_Click({ param($s, $e) Start-Process -FilePath ([string]$s.Tag) })
                [void]$right.Children.Add($btnOpen)
            }
            $btnRun = New-TwButton (Get-TwText 'repair.run') $(if ($r.Caution) { 'BtnDanger' } else { 'BtnAccent' })
            $btnRun.IsEnabled = $avail -and ((-not $r.Admin) -or $script:IsAdmin)
            $btnRun.Tag = $r
            $btnRun.Add_Click({
                param($s, $e)
                $act = $s.Tag
                $askMsg = ((Get-TwText 'repair.ask') -f $act.Name) + [Environment]::NewLine + $act.Desc + [Environment]::NewLine + [Environment]::NewLine + $act.Why
                $askIcon = if ($act.Caution -or -not $act.ReadOnly) { 'Warning' } else { 'Question' }
                if ((Show-TwMessage $askMsg 'YesNo' $askIcon) -ne 'Yes') { return }
                Start-TwJob $act.Name 'Invoke-TwRepairAction $TwRepairId $TwCancelToken' @{ TwRepairId = $act.Id } {
                    param($res)
                    if ($res -and $res.Id) { $script:RepairResults[$res.Id] = $res }
                    Show-TwPage 'repair'
                } -Cancellable:([bool]$act.Cancellable)
            })
            [void]$right.Children.Add($btnRun)
            [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
            $card.Child = $g
            Add-TwContent $card
        }
    }
}

function Show-TwPage([string]$Key) {
    $script:Page = $Key
    $script:TweakRowControls = @{}
    $ui.ContentHost.Children.Clear()
    if ($ui.PageFooter) { $ui.PageFooter.Child = $null; $ui.PageFooter.Visibility = 'Collapsed' }
    $script:CleanFooterText = $null; $script:CleanFooterRun = $null
    Update-TwApplyBar
    if (-not $script:State -and $Key -notin 'health', 'overview', 'presets', 'repair', 'software', 'support') {
        $ui.PageTitle.Text = Get-TwText 'tools.loading'
        $ui.PageHint.Text = ''
        return
    }
    try {
        switch ($Key) {
            'health' { Show-TwHealth } 'presets' { Show-TwPresets } 'overview' { Show-TwOverview } 'startup' { Show-TwStartup }
            'repair' { Show-TwRepair } 'cleanup' { Show-TwCleanup } 'move' { Show-TwMove }
            'software' { Show-TwSoftware } 'support' { Show-TwSupportPage }
            'results' { Show-TwResults } 'settings' { Show-TwSettings } 'about' { Show-TwAbout }
            'oosu' { Show-TwOosu } 'backup' { Show-TwBackup } 'search' { Show-TwSearch } default { Show-TwCategory $Key }
        }
    } catch {
        if ($SelfTest) { throw }
        Write-TwLog ((Get-TwText 'tools.render') -f $Key, $_.Exception.Message) 'ERR'
    }
    $ui.ContentScroll.ScrollToTop()
}

# ------------------------------------------------------------ навигация
function Set-TwInterfaceLanguage {
    $langInfo = Get-TwLanguageInfo $script:TwSettings.language
    if ($win -and $langInfo -and $langInfo.Font) {
        $win.FontFamily = [Windows.Media.FontFamily]::new($langInfo.Font)
    }
    $ui.BtnSupport.Content = Get-TwText 'support.nav'
    $ui.BtnSupport.Visibility = 'Visible'
    $ui.LanguageButton.Content = (Get-TwText 'tools.locale') -f $script:TwSettings.language.ToUpperInvariant()
    $ui.LanguageButton.ToolTip = Get-TwText 'tools.lang'
    Set-TwAutomationName $ui.LanguageButton (Get-TwText 'tools.lang')
    $ui.SearchHint.Text = Get-TwText 'tools.search'
    Set-TwAutomationName $ui.SearchBox (Get-TwText 'tools.search')
    $ui.BtnRefresh.Content = Get-TwText 'tools.refresh'
    Set-TwAutomationName $ui.BtnRefresh (Get-TwText 'tools.refresh')
    Set-TwAutomationName $ui.BtnSupport (Get-TwText 'support.nav')
    Set-TwAutomationName $ui.BtnResultClose (Get-TwText 'support.close')
    Set-TwAutomationName $ui.NavList (Get-TwText 'window.title')
    $ui.BtnCancelJob.Content = Get-TwText 'repair.cancelBtn'
    $ui.LogTitle.Text = Get-TwText 'tools.log'
    Set-TwLogExpanded ($ui.LogBox.Visibility -eq 'Visible')
    $ui.DiskLabel.Text = (Get-TwText 'tools.disk') -f $env:SystemDrive
    $ui.BannerText.Text = Get-TwText 'tools.readonly'
    $ui.DriftRestore.Content = Get-TwText 'drift.restore'
    Update-TwDriftBanner
    Update-TwRestartBanner
    Update-TwApplyBar
    if ($script:LastApplyResult) { Show-TwResultBanner $script:LastApplyResult }
    $mode = if ($script:IsAdmin) { Get-TwText 'tools.admin' } else { Get-TwText 'tools.viewer' }
    $ui.SubTitle.Text = 'v' + $script:TwVersion + ' · ' + $mode
    $ui.NavList.Items.Clear()
    $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
    $navGroups = @(
        @('nav.group.optimize', @(
            @('health', [char]0xE9D9, (Get-TwText 'nav.health')),
            @('presets', [char]0xE9E9, (Get-TwText 'nav.presets')),
            @('overview', [char]0xE80F, (Get-TwText 'nav.overview')),
            @('performance', [char]0xE945, (Get-TwText 'cat.performance')),
            @('games', [char]0xE7FC, (Get-TwText 'cat.games')),
            @('privacy', [char]0xE72E, (Get-TwText 'cat.privacy')),
            @('interface', [char]0xE771, (Get-TwText 'cat.interface')),
            @('explorer', [char]0xE8B7, (Get-TwText 'cat.explorer'))
        )),
        @('nav.group.system', @(
            @('security', [char]0xEA18, (Get-TwText 'cat.security')),
            @('updates', [char]0xE895, (Get-TwText 'cat.updates')),
            @('services', [char]0xE912, (Get-TwText 'cat.services')),
            @('tasks', [char]0xE823, (Get-TwText 'cat.tasks')),
            @('apps', [char]0xE71D, (Get-TwText 'cat.apps')),
            @('startup', [char]0xE7E8, (Get-TwText 'nav.startup'))
        )),
        @('nav.group.tools', @(
            @('software', [char]0xE896, (Get-TwText 'nav.software')),
            @('repair', [char]0xE90F, (Get-TwText 'nav.repair')),
            @('cleanup', [char]0xE74D, (Get-TwText 'nav.cleanup')),
            @('move', [char]0xE8AB, (Get-TwText 'nav.move')),
            @('oosu', [char]0xE8D7, (Get-TwText 'nav.oosu')),
            @('backup', [char]0xE777, (Get-TwText 'nav.backup')),
            @('results', [char]0xE9D2, (Get-TwText 'nav.results')),
            @('settings', [char]0xE713, (Get-TwText 'nav.settings')),
            @('about', [char]0xE946, (Get-TwText 'nav.about'))
        ))
    )
    $basicHidden = @('services', 'tasks', 'move', 'oosu')
    $isBasic = Test-TwBasicMode
    if ($isBasic -and $script:Page -in $basicHidden) { $script:Page = 'presets' }
    $firstGroup = $true
    foreach ($grp in $navGroups) {
        $hdr = [Windows.Controls.ListBoxItem]::new()
        $hdr.Style = $win.FindResource('NavHeader')
        $hdr.Tag = $null
        $hdr.IsEnabled = $false
        if ($firstGroup) { $hdr.Padding = New-TwThickness 10 2 6 2; $firstGroup = $false }
        $hdr.Content = Get-TwText $grp[0]
        [void]$ui.NavList.Items.Add($hdr)
        foreach ($n in $grp[1]) {
            if ($isBasic -and $n[0] -in $basicHidden) { continue }
            $item = [Windows.Controls.ListBoxItem]::new(); $item.Tag = $n[0]
            $sp = [Windows.Controls.StackPanel]::new(); $sp.Orientation = 'Horizontal'
            $ic = [Windows.Controls.TextBlock]::new(); $ic.Text = [string]$n[1]; $ic.FontFamily = $iconFont
            $ic.FontSize = 13.5; $ic.Width = 24; $ic.VerticalAlignment = 'Center'
            $lb = [Windows.Controls.TextBlock]::new(); $lb.Text = $n[2]; $lb.VerticalAlignment = 'Center'; $lb.FontSize = 12.5; $lb.TextTrimming = 'CharacterEllipsis'
            [void]$sp.Children.Add($ic); [void]$sp.Children.Add($lb); $item.Content = $sp
            $item.ToolTip = $n[2]
            Set-TwAutomationName $item $n[2]
            [void]$ui.NavList.Items.Add($item)
        }
    }
    Update-TwMoveNavigation
    foreach ($item in $ui.NavList.Items) {
        if ($item.Tag -and $item.Tag -eq $script:Page) { $ui.NavList.SelectedItem = $item; break }
    }
    Set-TwBusy $false
}

function Initialize-TwLayout {
    $script:Workspace = $win.FindResource('Workspace').LoadContent()
    $script:Bc = [Windows.Media.BrushConverter]::new()
    $script:Brushes = @{}
    if ($startGui) { $script:Workspace.Background = $win.Background }
    else { $script:Workspace.Background = Get-TwBrush 'BgBase' }
    $script:ui = @{}
    foreach ($n in 'LanguageButton', 'BtnSupport', 'DiskLabel', 'LogTitle', 'SubTitle', 'DiskText', 'DiskBar', 'NavList', 'PageTitle', 'PageHint', 'SearchHint', 'SearchBox', 'BtnRefresh',
                   'DriftBanner', 'DriftText', 'DriftRestore', 'Banner', 'BannerText', 'RestartBanner', 'RestartText', 'BtnRestartNow', 'ResultBanner', 'ResultText', 'ResultDetail', 'BtnResultExplorer', 'BtnResultLog', 'BtnResultClose', 'ContentScroll', 'ContentHost',
                   'ApplyBar', 'ApplyCountText', 'ApplyHintText', 'BtnApplyDetails', 'BtnApplyCancel', 'BtnApplyCommit', 'ApplyDetailsWrap', 'ApplyDetailsScroll', 'ApplyDetailsList',
                   'PageFooter', 'StatusText', 'Progress', 'BtnCancelJob', 'BtnToggleLog', 'LogBox') {
        $ui[$n] = $script:Workspace.FindName($n)
        if (-not $ui[$n]) { throw "XAML: $n" }
    }
}

if ($startGui) {
    $startup = [hashtable]::Synchronized(@{ Language=$Language; Drive=$TargetDrive; Writable=(-not $readOnly) })
    $script:WorkerMs = $script:StartupWatch.ElapsedMilliseconds
    Update-TwState $startup
    $script:JobMs = $script:StartupWatch.ElapsedMilliseconds
} else {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $win = [Windows.Window]::new()
}
$xaml = [IO.File]::ReadAllText("$AppDir\UI.xaml")
$win.Resources = [Windows.Markup.XamlReader]::Parse($xaml)
$win.Style = $win.FindResource('MainWindow')
$script:ThemeMs = $script:StartupWatch.ElapsedMilliseconds
Initialize-TwLayout
$script:ControlsMs = $script:StartupWatch.ElapsedMilliseconds
if ($startGui) {
    $ErrorActionPreference = 'Stop'
    . "$AppDir\Core.ps1"
    if (-not $SelfTest) { $ErrorActionPreference = 'Continue' }
    while (-not $startup.Ready -and -not $script:Job.Handle.IsCompleted) {
        if ($script:StartupWatch.Elapsed.TotalSeconds -gt 60) { throw (Get-TwText 'tools.startError') }
        [void]$script:Job.Handle.AsyncWaitHandle.WaitOne(20)
    }
    $ready = $startup.Ready
    if (-not $ready) {
        $null = $script:Job.PS.EndInvoke($script:Job.Handle)
        throw ($script:Job.PS.Streams.Error -join ', ')
    }
    $script:TwSettings = $ready.Settings
    Set-TwDataPaths $ready.Root
    Set-TwTheme $script:TwSettings.theme -NoRedraw
    $script:IsAdmin = -not $SelfTest -and (Test-TwAdmin)
    $script:GuiLog = $ready.Log
    if (-not $SelfTest) { Set-TwLog -File $script:GuiLog -Queue $script:Queue }
    $script:Job.Title = Get-TwText 'tools.loading'
    $win.Title = Get-TwText 'window.title'
    Write-TwLog ((Get-TwText 'tools.renderTime') -f $script:RenderedMs)
    . "$AppDir\Presets.ps1"
    . "$AppDir\Cleanup.ps1"
    . "$AppDir\Mover.ps1"
    . "$AppDir\Repair.ps1"
}
foreach ($c in $script:TwCleanup) { $script:CleanSel[$c.Id] = [bool]$c.Rec }
. "$AppDir\ToolsUI.ps1"
. "$AppDir\Support.ps1"
. "$AppDir\Health.ps1"
. "$AppDir\Apps.ps1"
$script:DonationMethods = @(Get-TwDonationMethods)
. "$AppDir\Options.ps1"
$script:ModulesMs = $script:StartupWatch.ElapsedMilliseconds

function Save-TwElementPng($Element, [string]$Path, [int]$Width = 1240, [int]$Height = 800) {
    $size = [Windows.Size]::new($Width, $Height)
    $Element.Measure($size)
    $Element.Arrange([Windows.Rect]::new(0, 0, $Width, $Height))
    $Element.UpdateLayout()
    $rtb = [Windows.Media.Imaging.RenderTargetBitmap]::new($Width, $Height, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Element)
    $enc = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $dir = Split-Path -Parent $Path
    if ($dir) { [void][IO.Directory]::CreateDirectory($dir) }
    $fs = [IO.File]::Open($Path, 'Create', 'Write', 'None')
    try { $enc.Save($fs) } finally { $fs.Dispose() }
}

function Save-TwDialogPng($Dialog, [string]$Path, [int]$Width = 1240, [int]$Height = 800) {
    $inner = $Dialog.Content
    $Dialog.Content = $null
    $backdrop = [Windows.Controls.Grid]::new()
    $backdrop.Width = $Width; $backdrop.Height = $Height
    $backdrop.Background = if ($Dialog.Background) { $Dialog.Background } else { $script:Workspace.Background }
    $backdrop.Resources = $win.Resources
    $frame = [Windows.Controls.Border]::new()
    $frame.Width = [math]::Min([double]($Width - 40), $(if ($Dialog.Width -gt 0 -and -not [double]::IsNaN($Dialog.Width)) { $Dialog.Width } else { 960.0 }))
    $frame.Height = [math]::Min([double]($Height - 40), $(if ($Dialog.Height -gt 0 -and -not [double]::IsNaN($Dialog.Height)) { $Dialog.Height } else { 640.0 }))
    $frame.Background = $backdrop.Background
    $frame.BorderBrush = Get-TwBrush 'Line'
    $frame.BorderThickness = New-TwThickness 1 1 1 1
    $frame.CornerRadius = [Windows.CornerRadius]::new(8)
    $frame.HorizontalAlignment = 'Center'; $frame.VerticalAlignment = 'Center'
    $frame.Child = $inner
    [void]$backdrop.Children.Add($frame)
    $prev = $win.Content
    $win.Content = $backdrop
    try {
        Save-TwElementPng $backdrop $Path $Width $Height
    } finally {
        $win.Content = $prev
        $frame.Child = $null
        $Dialog.Content = $inner
    }
}

function Export-TwScreenshots([string]$OutputDir) {
    $outRoot = [IO.Path]::GetFullPath($OutputDir)
    [void][IO.Directory]::CreateDirectory($outRoot)
    $prevLang = $script:TwSettings.language
    $hasExp = $script:TwSettings.Contains('experience')
    $prevExp = if ($hasExp) { $script:TwSettings.experience } else { $null }
    $prevTheme = if ($script:TwSettings.Contains('theme')) { $script:TwSettings.theme } else { 'dark' }
    $prevCleanSize = $script:CleanSize
    $prevState = $script:State
    $prevAdmin = $script:IsAdmin
    $prevPendingRestart = $script:PendingRestart
    $count = 0
    try {
        $script:CleanSize = @{
            temp = [int64]420MB; do = [int64]185MB; dumps = [int64]64MB; wer = [int64]18MB
            chrome = [int64]610MB; ubisoft = [int64]0; nvapp = [int64]95MB; dism = [int64]-1
            npm = [int64]240MB; recycle = [int64]310MB; winold = [int64]0; shader = [int64]520MB
        }
        $script:TwSettings.experience = 'advanced'
        foreach ($langObj in Get-TwLanguages) {
            $locale = $langObj.Code
            $script:TwSettings.language = $locale
            . (Join-Path $AppDir 'Catalog.ps1')
            Sync-TwCustomTweaks $script:TwCatalog
            . (Join-Path $AppDir 'Presets.ps1')
            . (Join-Path $AppDir 'Cleanup.ps1')
            . (Join-Path $AppDir 'Mover.ps1')
            . (Join-Path $AppDir 'Repair.ps1')
            $tweakMap = @{}
            $idx = 0
            foreach ($t in $script:TwCatalog) {
                $tweakMap[$t.Id] = if ($idx % 3 -eq 0) { 'On' } else { 'Off' }
                $idx++
            }
            $moveMap = @{}
            foreach ($m in $script:TwMoves) { $moveMap[$m.Id] = 'Local' }
            $script:State = @{
                Tweaks = $tweakMap; Moves = $moveMap
                Guard = @(
                    [pscustomobject]@{ Name = 'Windows Defender'; Ok = $true; Detail = 'Active' }
                    [pscustomobject]@{ Name = 'Secure Boot'; Ok = $true; Detail = 'Enabled' }
                    [pscustomobject]@{ Name = 'TPM 2.0'; Ok = $true; Detail = 'Ready' }
                )
                Startup = @(
                    [pscustomobject]@{ Name = 'SampleApp'; Command = 'sample.exe'; Enabled = $true; Scope = 'User'; Protected = $false }
                    [pscustomobject]@{ Name = 'SecurityHealth'; Command = 'SecurityHealthSystray.exe'; Enabled = $true; Scope = 'System'; Protected = $true }
                )
                FreeSystem = [int64]142GB; SizeSystem = [int64]512GB; GamingApps = @('Steam'); Suggestion = $null; Drift = @(); Updated = $false
                Sys = @{
                    Model = 'Sample Laptop'; Cpu = 'Sample 8-Core CPU'; Gpu = 'Sample Discrete GPU'
                    Os = 'Win11'; Build = 26100; UBR = 1742; Edition = 'Pro'; DisplayVersion = '24H2'; Architecture = 'x64'
                    Language = 'en-US'; DeviceType = 'Laptop'; SystemDisk = 'SSD'; RamGB = 16; HybridGpu = $true; GpuVendors = @('Intel', 'NVIDIA')
                    HasBattery = $true; VM = $false; Sandbox = $false
                }
            }
            $script:State.Suggestion = Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps @('Steam')
            $script:HealthReport = Get-TwHealthSampleReport
            foreach ($th in 'dark', 'light') {
                $script:TwSettings.theme = $th
                $sub = Join-Path $outRoot "$locale-$th"
                [void][IO.Directory]::CreateDirectory($sub)
                $script:PresetUiInit = $false
                Set-TwTheme $th -NoRedraw
                Set-TwLogExpanded $false
                Set-TwInterfaceLanguage
                Update-TwDisk
                $ui.Banner.Visibility = 'Collapsed'
                foreach ($tag in 'overview', 'health', 'interface', 'settings') {
                    foreach ($ni in $ui.NavList.Items) { if ($ni.Tag -eq $tag) { $ui.NavList.SelectedItem = $ni; break } }
                    Show-TwPage $tag
                    Save-TwElementPng $script:Workspace (Join-Path $sub "$tag.png") 1240 800
                    $count++
                }
                $wiz = New-TwWizardWindow
                try {
                    & $wiz.RenderStep $wiz.Window 3
                    Save-TwDialogPng $wiz.Window (Join-Path $sub 'wizard.png') 1240 800
                    $count++
                } finally { $wiz.Window.Close() }

                # Stage 11 views on ru/en
                if ($locale -in 'ru', 'en') {
                    $prevWinget = $script:TwSettings.wingetEnabled
                    try {
                        $script:TwSettings.wingetEnabled = $false
                        foreach ($ni in $ui.NavList.Items) { if ($ni.Tag -eq 'software') { $ui.NavList.SelectedItem = $ni; break } }
                        Show-TwPage 'software'
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'software-optin.png') 1240 800
                        $count++

                        $script:TwSettings.wingetEnabled = $true
                        $sampleApps = @(Get-TwAppCatalog)
                        if ($sampleApps.Count -gt 0) { $script:PendingApps[$sampleApps[0].Id] = $sampleApps[0] }
                        Show-TwPage 'software'
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'software.png') 1240 800
                        $count++
                        Clear-TwPending

                        Show-TwPage 'support'
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'support.png') 1240 800
                        $count++

                        foreach ($ni in $ui.NavList.Items) { if ($ni.Tag -eq 'backup') { $ui.NavList.SelectedItem = $ni; break } }
                        Show-TwPage 'backup'
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'backup.png') 1240 800
                        $count++

                        foreach ($ni in $ui.NavList.Items) { if ($ni.Tag -eq 'results') { $ui.NavList.SelectedItem = $ni; break } }
                        Show-TwPage 'results'
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'results.png') 1240 800
                        $count++

                        $nwShot = New-TwNewPcWizardWindow
                        try {
                            & $nwShot.RenderStep $nwShot.Window 5
                            Save-TwDialogPng $nwShot.Window (Join-Path $sub 'newpc-wizard.png') 1240 800
                            $count++
                        } finally { $nwShot.Window.Close() }
                    } finally {
                        Clear-TwPending
                        $script:TwSettings.wingetEnabled = $prevWinget
                    }
                }

                # Responsive 1000x680 and 150% scale checks on long-label & CJK locales
                if ($locale -in 'de', 'pt-BR', 'zh-CN') {
                    foreach ($ni in $ui.NavList.Items) { if ($ni.Tag -eq 'overview') { $ui.NavList.SelectedItem = $ni; break } }
                    Show-TwPage 'overview'
                    Save-TwElementPng $script:Workspace (Join-Path $sub 'overview-1000x680.png') 1000 680
                    $count++
                    $script:Workspace.LayoutTransform = [Windows.Media.ScaleTransform]::new(1.5, 1.5)
                    try {
                        Save-TwElementPng $script:Workspace (Join-Path $sub 'overview-150pct.png') 1240 800
                        $count++
                    } finally {
                        $script:Workspace.LayoutTransform = $null
                    }
                }
            }
        }
    } finally {
        $script:Workspace.LayoutTransform = $null
        $script:IsAdmin = $prevAdmin
        $script:PendingRestart = $prevPendingRestart
        Clear-TwPending
        Update-TwRestartBanner
        Hide-TwResultBanner
        $script:TwSettings.language = $prevLang
        if ($hasExp) { $script:TwSettings.experience = $prevExp }
        $script:TwSettings.theme = $prevTheme
        Set-TwTheme $prevTheme -NoRedraw
        $script:CleanSize = $prevCleanSize
        $script:State = $prevState
        $script:HealthReport = $null
        $script:HealthFormulaExpanded = $false
    }
    return $count
}

if ($SelfTest -and -not $MeasureStartup) {
    $win.Content = $script:Workspace
    $script:TwLangStrict = $true
    Test-TwLanguage
    if (-not (Test-TwOosuProfile)) { throw (Get-TwText 'oosu.invalid') }
    if (-not (Get-TwOosuExe)) { (Get-TwText 'oosu.missing') -f $script:TwOosuSite }
    $previousLanguage = $script:TwSettings.language
    $previousExperience = $script:TwSettings.experience
    $script:State = @{ Tweaks = @{}; Moves = @{}; Guard = @(); Startup = @(); FreeSystem = 0; SizeSystem = 0; GamingApps = @(); Suggestion = $null
        Sys = @{ Os = 'Win10'; Build = 19045; UBR = 0; Edition = 'Pro'; DisplayVersion = '22H2'; Architecture = 'x64'
                 Language = 'en-US'; DeviceType = 'Laptop'; SystemDisk = 'SSD'; RamGB = 16; HybridGpu = $true; GpuVendors = @('Intel', 'NVIDIA') } }
    foreach ($langObj in Get-TwLanguages) {
        $locale = $langObj.Code
        $script:TwSettings.language = $locale
        . (Join-Path $AppDir 'Catalog.ps1')
        Sync-TwCustomTweaks $script:TwCatalog
        . (Join-Path $AppDir 'Presets.ps1')
        . (Join-Path $AppDir 'Cleanup.ps1')
        . (Join-Path $AppDir 'Mover.ps1')
        . (Join-Path $AppDir 'Repair.ps1')
        . (Join-Path $AppDir 'Apps.ps1')
        $presetIssues = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
        if ($presetIssues.Count) { throw ($presetIssues -join ', ') }
        foreach ($t in $script:TwCatalog) { $script:State.Tweaks[$t.Id] = 'Off' }
        foreach ($m in $script:TwMoves) { $script:State.Moves[$m.Id] = 'Absent' }
        $script:State.Suggestion = Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps @()

        # Verify basic mode hides advanced pages and tweaks
        $script:TwSettings.experience = 'basic'
        Set-TwLogExpanded $false
        Set-TwInterfaceLanguage
        $basicTags = @($ui.NavList.Items | Where-Object { $_.Tag } | ForEach-Object { $_.Tag })
        if ($basicTags.Count -lt 1 -or $basicTags[0] -ne 'health') { throw 'XAML: health not first in basic nav' }
        foreach ($hidden in 'services', 'tasks', 'move', 'oosu') {
            if ($hidden -in $basicTags) { throw "XAML: $hidden visible in basic" }
        }
        $ui.SearchBox.Text = 'sec.fileext'
        Show-TwPage 'search'
        $ui.SearchBox.Text = 'priv.telemetry'
        Show-TwPage 'search'
        if ($ui.ContentHost.Children.Count -lt 2) { throw 'XAML: basic search' }
        $ui.SearchBox.Text = ''

        # Verify full advanced mode layout and pages
        $script:TwSettings.experience = 'advanced'
        Set-TwLogExpanded $true
        Set-TwInterfaceLanguage
        if ($ui.BtnSupport.Visibility -ne 'Visible') { throw 'Support button visibility' }
        $navHeaders = @($ui.NavList.Items | Where-Object { -not $_.Tag })
        $navPages = @($ui.NavList.Items | Where-Object { $_.Tag })
        if ('about' -notin $navPages.Tag -or 'results' -notin $navPages.Tag -or 'settings' -notin $navPages.Tag -or 'software' -notin $navPages.Tag -or $navHeaders.Count -ne 3 -or $navPages[0].Tag -ne 'health' -or 'presets' -notin $navPages.Tag -or ($navPages.Tag -notcontains 'repair')) {
            throw 'XAML: nav groups or health/presets/repair/software missing'
        }
        $win.Width = 1240; $win.Height = 800
        $win.Measure([Windows.Size]::new(1240, 800))
        $win.Arrange([Windows.Rect]::new(0, 0, 1240, 800))
        $win.UpdateLayout()
        if ([Windows.Media.VisualTreeHelper]::GetChildrenCount($ui.NavList) -gt 0) {
            $borderNode = [Windows.Media.VisualTreeHelper]::GetChild($ui.NavList, 0)
            if ([Windows.Media.VisualTreeHelper]::GetChildrenCount($borderNode) -gt 0) {
                $navSv = [Windows.Media.VisualTreeHelper]::GetChild($borderNode, 0)
                if ($navSv -is [Windows.Controls.ScrollViewer] -and $navSv.ExtentHeight -gt $navSv.ViewportHeight) {
                    throw "XAML: NavList overflows at 1080p/800px ($($navSv.ExtentHeight) > $($navSv.ViewportHeight))"
                }
            }
        }
        foreach ($item in $navPages) {
            Show-TwPage $item.Tag
            if ($item.Tag -eq 'about') {
                $buttons = $ui.ContentHost.Children[0].Children
                if (-not $ui.PageHint.Text.Contains($script:TwVersion) -or -not $ui.PageHint.Text.Contains('MIT') -or
                    $buttons.Count -ne 2 -or $buttons[0].IsEnabled -ne [bool](Get-TwReleaseRepo)) { throw 'About page' }
            }
            if ($item.Tag -eq 'overview') {
                $lines = $ui.ContentHost.Children[2].Child.Children.Text -join ' '
                if (-not $lines.Contains((Get-TwText 'overview.win10')) -or $lines -notmatch '19045') { throw 'XAML: OS' }
            }
            if ($item.Tag -eq 'presets') {
                $sugStack = $ui.ContentHost.Children[1].Child.Children[0]
                if ($sugStack.Children.Count -ne 2) { throw 'XAML: duplicate auto-suggest line on Modes' }
            }
            if ($item.Tag -eq 'health') {
                if ($null -ne $script:Job) { throw 'XAML: health executed during SelfTest' }
            }
            if ($item.Tag -eq 'repair') {
                if ($null -ne $script:Job) { throw 'XAML: repair executed during SelfTest' }
            }
            if (-not $ui.PageTitle.Text) { throw "XAML: $($item.Tag)" }
        }
        $script:State.Drift = @('sec.fileext')
        Update-TwDriftBanner
        if ($ui.DriftBanner.Visibility -ne 'Visible' -or $ui.DriftRestore.IsEnabled) { throw 'Drift banner' }
        $script:State.Drift = @()
        Update-TwDriftBanner
        if ($ui.DriftBanner.Visibility -ne 'Collapsed') { throw 'Drift banner reset' }
        $review = New-TwPreviewWindow @([pscustomobject]@{ Id='sec.fileext'; Type='Reg'; Path='HideFileExt'; Before='1'; After='0'; Reboot='Explorer' }) $true $true
        if ($review.Content.Children[2].Columns.Count -ne 6 -or $review.Content.Children[1].Children[1].IsEnabled) { throw 'Preview window' }
        $review.Close()
        if ($null -ne (New-TwSupportWindow @())) { throw 'Empty support window' }
        $fixtureNumber = '+7' + ('0' * 10)
        $supportTest = New-TwSupportWindow @(@{ Type='phone'; Title=(Get-TwText 'support.phone'); Number=$fixtureNumber })
        $row = $supportTest.Content.Children[2].Content.Children[0].Child.Children[1]
        foreach ($expected in @('•••• 0000', $fixtureNumber, '•••• 0000')) {
            if ($row.Children[0].Text -cne $expected) { throw 'Support disclosure' }
            $row.Children[1].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        }
        $supportTest.Close()
        $linkTest = New-TwLinkButton (Get-TwText 'about.repo') 'https://example.org'
        if (-not $linkTest.IsEnabled -or $linkTest.Tag -ne 'https://example.org') { throw 'Support URL' }
        $invalidLink = New-TwLinkButton (Get-TwText 'about.repo') 'http://example.org'
        if ($invalidLink.IsEnabled -or $invalidLink.Tag) { throw 'Unsafe support URL' }
        $wizTest = New-TwWizardWindow
        foreach ($step in 1, 2, 3, 4) {
            & $wizTest.RenderStep $wizTest.Window $step
            if ($step -eq 1 -and $wizTest.Window.Tag.BodyHost.Children.Count -ne (Get-TwLanguages).Count) { throw 'Wizard languages' }
            if ($step -eq 2 -and $wizTest.Window.Tag.BodyHost.Children.Count -ne 2) { throw 'Wizard levels' }
            if ($step -eq 3 -and $wizTest.Window.Tag.BodyHost.Children[0].Child -isnot [Windows.Controls.TextBlock]) {
                throw 'XAML: duplicate auto-suggest line in Wizard step 3'
            }
        }
        if ($wizTest.Window.Tag.BtnApply.IsEnabled) { throw 'XAML: wizard apply enabled without admin' }
        $wizTest.Window.Close()
        $ui.SearchBox.Text = 'sec.fileext'
        Show-TwPage 'search'
        if ($ui.ContentHost.Children.Count -lt 2) { throw 'XAML: search' }
        $ui.SearchBox.Text = ''
        $cautionHits = @(Select-TwTweaks -Items $script:TwCatalog -Risk 'Caution' -Sort 'NameAsc')
        $win10Hits = @(Select-TwTweaks -Items $script:TwCatalog -Os 'Win10')
        if (-not $cautionHits.Count -or -not $win10Hits.Count) { throw 'XAML: tweak filters' }
        # Stage 10 SelfTest: live theme switching & AutomationProperties.Name
        Set-TwTheme 'light'
        if ($script:ActiveTheme -cne 'light' -or $win.Resources['BgBase'].Color.ToString() -cne '#FFF3F3F3') { throw 'XAML: light theme switch' }
        Set-TwTheme 'dark'
        if ($script:ActiveTheme -cne 'dark' -or $win.Resources['BgBase'].Color.ToString() -cne '#FF1C1C1C') { throw 'XAML: dark theme switch' }
        Set-TwTheme 'dark' -ForceHighContrast -NoRedraw
        if ($script:ActiveTheme -cne 'highcontrast') { throw 'XAML: high contrast theme' }
        Set-TwTheme 'dark' -NoRedraw
        foreach ($el in @($ui.SearchBox, $ui.LanguageButton, $ui.BtnRefresh, $ui.BtnResultClose, $ui.NavList)) {
            if (-not [Windows.Automation.AutomationProperties]::GetName($el)) { throw "XAML: missing AutomationProperties.Name on $($el.Name)" }
        }
        foreach ($ni in @($ui.NavList.Items | Where-Object { $_.Tag })) {
            if (-not [Windows.Automation.AutomationProperties]::GetName($ni)) { throw "XAML: missing AutomationProperties.Name on nav $($ni.Tag)" }
        }
        Show-TwPage 'interface'
        $tsRow = $script:TweakRowControls['ui.textscale']
        if (-not $tsRow -or -not [Windows.Automation.AutomationProperties]::GetName($tsRow.Switch)) { throw 'XAML: missing AutomationProperties.Name on ui.textscale switch' }
        # Stage 11 SelfTest: support page, software opt-in, new PC wizard skippable steps
        Show-TwPage 'support'
        if (-not $ui.PageTitle.Text) { throw 'XAML: support page' }
        $nwTest = New-TwNewPcWizardWindow
        try {
            foreach ($step in 1, 2, 3, 4) {
                $nwTest.Window.Tag.BtnSkipStep.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            }
            if ($nwTest.Window.Tag.Step -ne 5) { throw 'XAML: newpc wizard skip steps' }
        } finally { $nwTest.Window.Close() }
    }
    $script:TwSettings.language = $previousLanguage
    $script:TwSettings.experience = $previousExperience
    if ($Screenshot) {
        $shotCount = Export-TwScreenshots $Screenshot
        $win.Close()
        "Screenshots: $shotCount PNGs -> $Screenshot"
        'SelfTest: OK'
        exit 0
    }
    $script:TwSettings.experience = 'advanced'
    Set-TwInterfaceLanguage
    $script:TwVolumes = @()
    Update-TwMoveNavigation
    $entry = $ui.NavList.Items | Where-Object { $_.Tag -eq 'move' }
    if ($entry.IsEnabled -or -not $entry.ToolTip) { throw 'XAML: missing target drive' }
    $script:TwSettings.experience = $previousExperience
    $win.Close()
    (Get-TwText 'cli.summary') -f $script:TwCatalog.Count, @($script:TwCatalog | Where-Object { $_.Rec }).Count, $script:TwCleanup.Count, $script:TwMoves.Count
    "WPF: $($ui.NavList.Items.Count) + 1 ($((Get-TwLanguages).Code -join ', '))"
    'SelfTest: OK'
    exit 0
}

function Invoke-TwRecommendedPrompt([string]$Category) {
    if (-not $script:IsAdmin) { [void](Show-TwMessage (Get-TwText 'admin.required')); return }
    $isBasic = Test-TwBasicMode
    $rec = @($script:TwCatalog | Where-Object {
        $_.Rec -and (-not $isBasic -or $_.Level -eq 'Basic') -and (-not $Category -or $_.Cat -eq $Category) -and (Get-TwItemState $_.Id) -in 'Off', 'Partial'
    })
    if (-not $rec.Count) { [void](Show-TwMessage (Get-TwText 'rec.done')); return }
    $skippedAdv = if ($isBasic) {
        @($script:TwCatalog | Where-Object {
            $_.Rec -and $_.Level -ne 'Basic' -and (-not $Category -or $_.Cat -eq $Category) -and (Get-TwItemState $_.Id) -in 'Off', 'Partial'
        })
    } else { @() }
    foreach ($t in $rec) { $script:Pending[$t.Id] = 'On' }
    $script:PendingMeta = @{ Kind = 'Recommended'; Skipped = $skippedAdv; HintKey = 'pending.checkHint' }
    foreach ($t in $rec) { Update-TwTweakRowVisual $t.Id }
    Update-TwApplyBar
}

function Set-TwLanguage([string]$Code) {
    $resolved = Resolve-TwLanguageCode $Code
    if (-not $resolved) { throw "Unknown language: $Code" }
    $old = $script:TwSettings.language
    if ($old -ceq $resolved) { return }
    $script:TwSettings.language = $resolved
    try { Save-TwSettings } catch {
        $script:TwSettings.language = $old
        [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
        return
    }
    # Reload the display objects in script scope. The next worker receives the same settings.
    . (Join-Path $AppDir 'Cleanup.ps1')
    . (Join-Path $AppDir 'Mover.ps1')
    . (Join-Path $AppDir 'Repair.ps1')
    if ($script:TwCatalog) { Sync-TwCatalogLanguage }
    $script:State = $null
    Set-TwInterfaceLanguage
    Show-TwPage $script:Page
    Update-TwState
}

function Connect-TwControls {
    $ui.BtnSupport.Add_Click({ Show-TwPage 'support' })
    $ui.LanguageButton.Add_Click({
        $menu = [Windows.Controls.ContextMenu]::new()
        $menu.PlacementTarget = $ui.LanguageButton
        $menu.Placement = 'Bottom'
        foreach ($langInfo in Get-TwLanguages) {
            $option = [Windows.Controls.MenuItem]::new()
            $option.Header = $langInfo.Display
            if ($langInfo.Font) { $option.FontFamily = [Windows.Media.FontFamily]::new($langInfo.Font) }
            $option.Tag = $langInfo.Code
            $option.IsChecked = [string]::Equals($langInfo.Code, $script:TwSettings.language, [StringComparison]::OrdinalIgnoreCase)
            $option.Add_Click({ param($sender,$e) Set-TwLanguage $sender.Tag })
            [void]$menu.Items.Add($option)
        }
        $menu.IsOpen = $true
    })
    $ui.NavList.Add_SelectionChanged({
        $sel = $ui.NavList.SelectedItem
        if ($sel -and $sel.Tag) { if ($ui.SearchBox.Text) { $ui.SearchBox.Text = '' }; Show-TwPage ([string]$sel.Tag) }
    })
    $ui.SearchBox.Add_TextChanged({
        $q = $ui.SearchBox.Text
        $ui.SearchHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
        if ($q.Trim().Length -ge 1) { Show-TwPage 'search' }
        elseif ($script:Page -eq 'search') { $sel = $ui.NavList.SelectedItem; Show-TwPage $(if ($sel -and $sel.Tag) { [string]$sel.Tag } else { 'overview' }) }
    })
    $ui.BtnCancelJob.Add_Click({
        if ($script:JobCancel) {
            $ui.BtnCancelJob.IsEnabled = $false
            try { $script:JobCancel.Cancel() } catch {}
        }
    })
    $ui.BtnToggleLog.Add_Click({
        Set-TwLogExpanded ($ui.LogBox.Visibility -ne 'Visible')
    })

    # ------------------------------------------------------------ верхние кнопки
    $ui.DriftRestore.Add_Click({
        if ($script:State.Drift.Count) { Start-TwPreview @{ Kind = 'Drift'; Ids = @($script:State.Drift); Batch = $true } }
    })
    $ui.BtnRefresh.Add_Click({ Update-TwState })
    $ui.BtnApplyDetails.Add_Click({
        $script:PendingExpanded = -not $script:PendingExpanded
        Update-TwApplyBar
    })
    $ui.BtnApplyCancel.Add_Click({ Clear-TwPending })
    $ui.BtnApplyCommit.Add_Click({ [void](Invoke-TwApplyPending) })
    $ui.BtnRestartNow.Add_Click({
        if ($script:PendingRestart -and $script:PendingRestart.Mode -in 'Reboot', 'Logoff') {
            [void](Invoke-TwRestartPrompt $script:PendingRestart.Mode)
        }
    })
    $ui.BtnResultExplorer.Add_Click({
        if ($SelfTest -or $script:Job) { return }
        Start-TwJob (Get-TwText 'explorer.restart') 'Restart-TwExplorer; $true' @{} {
            if ($ui.BtnResultExplorer) { $ui.BtnResultExplorer.Visibility = 'Collapsed' }
            if ($script:LastApplyResult) { $script:LastApplyResult.RestartNeed = 'None' }
        }
    })
    $ui.BtnResultLog.Add_Click({ Set-TwLogExpanded $true })
    $ui.BtnResultClose.Add_Click({ Hide-TwResultBanner })
    Enable-TwSmoothScroll $ui.ContentScroll
    Enable-TwSmoothScroll $ui.ApplyDetailsScroll
    $win.Add_PreviewKeyDown({
        param($sender, $e)
        $mods = [Windows.Input.Keyboard]::Modifiers
        if (($mods -band [Windows.Input.ModifierKeys]::Control) -and $e.Key -eq [Windows.Input.Key]::F) {
            if ($ui -and $ui.SearchBox) {
                $ui.SearchBox.Focus() | Out-Null
                $ui.SearchBox.SelectAll()
                $e.Handled = $true
            }
        } elseif ($e.Key -eq [Windows.Input.Key]::Escape) {
            if ($ui -and $ui.SearchBox -and $ui.SearchBox.Text) {
                $ui.SearchBox.Text = ''
                $e.Handled = $true
            }
        }
    })
}

# ------------------------------------------------------------ таймер: лог и задания
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(50)
$onTick = {
    if ($MeasureStartup -and ($script:StartupWatch.Elapsed.TotalSeconds -gt 60 -or
        $script:RefreshWatch.Elapsed.TotalSeconds -gt 60)) {
        if ($script:Job) {
            $script:Job.PS.Dispose()
            $script:Job.RS.Dispose()
            $script:Job = $null
        }
        $win.Close()
        return
    }
    if ($script:Queue.IsEmpty -and -not $script:Job) { return }
    $line = $null; $sb = [Text.StringBuilder]::new()
    while ($script:Queue.TryDequeue([ref]$line)) {
        if ($line.StartsWith('##PROGRESS|')) {
            $parts = $line.Split('|', 3)
            $ui.Progress.IsIndeterminate = $false; $ui.Progress.Value = [int]$parts[1]; $ui.StatusText.Text = "$($parts[2])"
        } else { [void]$sb.AppendLine($line) }
    }
    if ($sb.Length -and $ui.LogBox) { $ui.LogBox.AppendText($sb.ToString()); $ui.LogBox.ScrollToEnd() }
    if ($script:Job -and $script:Job.Handle.IsCompleted) {
        $j = $script:Job; $script:Job = $null; $res = $null
        try { $out = $j.PS.EndInvoke($j.Handle); if ($out.Count) { $res = $out[$out.Count - 1] } } catch { Write-TwLog ((Get-TwText 'tools.job') -f $j.Title, $_.Exception.Message) 'ERR' }
        foreach ($er in $j.PS.Streams.Error) { Write-TwLog "[$($j.Title)] $er" 'ERR' }
        $j.PS.Dispose(); $j.RS.Dispose()
        if ($script:JobCancel) { try { $script:JobCancel.Dispose() } catch {}; $script:JobCancel = $null }
        Set-TwBusy $false
        if ($j.OnDone) { try { & $j.OnDone $res } catch { Write-TwLog "UI: $($_.Exception.Message)" 'ERR' } }
    }
}
$timer.Add_Tick($onTick)

$win.Dispatcher.Add_UnhandledException({ param($s, $e) Write-TwLog "UI: $($e.Exception.Message)" 'ERR'; $e.Handled = $true })
$win.Add_Closing({ param($s, $e) Invoke-TwWindowClosing $e })
if (-not $script:IsAdmin) { $ui.Banner.Visibility = 'Visible' }
Set-TwLogExpanded (-not (Test-TwBasicMode))
Set-TwInterfaceLanguage
Connect-TwControls
$ui.PageTitle.Text = Get-TwText 'nav.presets'
$ui.PageHint.Text = Get-TwText 'tools.loading'
$script:NavMs = $script:StartupWatch.ElapsedMilliseconds
$win.Content = $script:Workspace
Write-TwLog ((Get-TwText 'tools.start') -f $(if ($script:IsAdmin) { Get-TwText 'tools.admin' } else { Get-TwText 'tools.viewer' }))
Set-TwBusy $true (Get-TwText 'tools.loading')
$win.UpdateLayout()
if ($MeasureStartup -and ($win.Content.ActualWidth -le 0 -or $ui.NavList.ActualHeight -le 0)) { throw 'Startup layout missing' }
$script:LayoutMs = $script:StartupWatch.ElapsedMilliseconds
Write-TwLog ((Get-TwText 'tools.layoutTime') -f $script:LayoutMs)
# On a cold WPF layout the worker can finish before the dispatcher starts polling.
if ($script:Job -and $script:Job.Handle.IsCompleted) { & $onTick }
if (-not $script:WindowClosed) {
    $timer.Start()
    $frame = [Windows.Threading.DispatcherFrame]::new()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}
$timer.Stop()
if ($MeasureStartup) {
    if (-not $script:State -or $script:StartupWatch.IsRunning -or $script:State.Tweaks.Count -ne $script:TwCatalog.Count) { throw 'Startup test failed' }
    "ContentRendered $script:RenderedMs ms"
    "Layout $script:LayoutMs ms"
    if (-not $script:RefreshWatch -or $script:RefreshWatch.IsRunning) { throw 'Refresh test failed' }
    $script:InitialRefreshText
    "Refresh $($script:RefreshWatch.ElapsedMilliseconds) ms"
    "FullState $($script:StartupWatch.ElapsedMilliseconds) ms ($($script:State.Tweaks.Count) tweaks, $($script:State.Guard.Count) guard)"
    exit 0
}
}
catch {
    if (-not $startGui -and -not $SelfTest) {
        Write-Error $_ -ErrorAction Continue
        exit 1
    }
    if ($script:Job) {
        $script:Job.PS.Dispose()
        $script:Job.RS.Dispose()
        $script:Job = $null
    }
    if ($win -and -not $script:WindowClosed) { $win.Close() }
    if (-not $script:TwStrings) {
        $msg = "Startup failed (LanguageMode: $($ExecutionContext.SessionState.LanguageMode))`n$($_.Exception.Message)"
        if ($startGui -and -not $SelfTest) { Show-TwStartupError $msg }
        else { Write-Error $msg -ErrorAction Continue }
        exit 1
    }
    if ($SelfTest) {
        Write-Error ("{0} · {1} [{2}]" -f (Get-TwText 'cli.error'), $_.Exception.Message, $_.ScriptStackTrace) -ErrorAction Continue
        exit 1
    }
    $msg = (Get-TwText 'tools.startError') + [Environment]::NewLine + $_.Exception.Message + [Environment]::NewLine + $_.ScriptStackTrace
    try { Add-Content -LiteralPath (Join-Path $script:TwLogDir 'crash.log') -Value $msg -Encoding UTF8 } catch {}
    try { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($msg, 'Win11 Tweaker', 'OK', 'Error') } catch { Write-Host $msg -ForegroundColor Red }
    exit 1
}
