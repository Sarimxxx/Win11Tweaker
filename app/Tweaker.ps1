#requires -Version 5.1
<#
    Win11 Tweaker. Without arguments opens WPF.
    Read only: -SelfTest [-MeasureStartup | -VisibleStartup], -Status [-Json] or -ListPresets [-Json].
    Preview only: -WhatIf [-Json] with -Apply, -Preset or -Revert.
    Changes: -RestorePoint -Backup -Apply Recommended -Preset gaming[,privacy] -Revert All
             -Cleanup id,id -Move id,id -Oosu
    Overrides for this invocation: -Language ru|en|kk -TargetDrive X -Log <path>
#>
param(
    [switch]$DriftCheck, [switch]$NotifyDrift, [switch]$WhatIf, [switch]$MeasureStartup, [switch]$VisibleStartup, [switch]$Status, [switch]$Json, [switch]$SelfTest, [switch]$ListPresets, [switch]$RestorePoint, [switch]$Backup, [switch]$Oosu,
    [string]$Apply, [string]$Preset, [string]$Revert, [string]$Cleanup, [string]$Move, [string]$Log,
    [ValidateSet('ru', 'en', 'kk')][string]$Language, [ValidatePattern('^[a-zA-Z]:?$')][string]$TargetDrive
)

$ErrorActionPreference = 'Continue'
$AppDir = $PSScriptRoot
if ($VisibleStartup) { $MeasureStartup = $true }
$changes = [bool]($Apply -or $Preset -or $Revert -or $Cleanup -or $Move -or $Oosu -or $RestorePoint -or $Backup)
$readOnly = [bool]($DriftCheck -or $NotifyDrift -or $WhatIf -or $Status -or $SelfTest -or $Json -or $MeasureStartup -or $ListPresets)
$startGui = -not $args.Count -and -not $changes -and
    ((-not $readOnly) -or ($MeasureStartup -and $SelfTest -and -not $WhatIf -and -not $DriftCheck -and -not $NotifyDrift -and -not $Status -and -not $Json -and -not $ListPresets))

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
    $win.Background = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(14, 16, 20))
    $mark = [Windows.Shapes.Path]::new()
    $mark.HorizontalAlignment = 'Center'; $mark.VerticalAlignment = 'Center'
    $mark.Fill = [Windows.Media.Brushes]::CornflowerBlue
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
    if (-not $DriftCheck -or $changes -or $WhatIf -or $Status -or $ListPresets -or $SelfTest -or $MeasureStartup) {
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
    if ($actions.Count -ne 1 -or $Status -or $SelfTest -or $MeasureStartup -or $ListPresets -or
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
    if (($MeasureStartup -and (-not $SelfTest -or $Status -or $ListPresets)) -or $changes -or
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

# ------------------------------------------------------------ помощники UI
function Get-TwBrush([string]$Hex) {
    if (-not $script:Brushes.ContainsKey($Hex)) {
        $solid = $script:Bc.ConvertFromString($Hex)
        $solid.Freeze()
        $script:Brushes[$Hex] = $solid
    }
    $script:Brushes[$Hex]
}
function New-TwThickness([double]$L, [double]$T, [double]$R, [double]$B) { [Windows.Thickness]::new($L, $T, $R, $B) }

function New-TwTextBlock([string]$Text, [double]$Size = 13, [string]$Color = '#E7E9EE', [string]$Weight = 'Normal', [switch]$NoWrap) {
    $t = [Windows.Controls.TextBlock]::new()
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-TwBrush $Color
    $t.FontWeight = [Windows.FontWeights]::$Weight
    if ($NoWrap) { $t.TextTrimming = 'CharacterEllipsis' } else { $t.TextWrapping = 'Wrap' }
    return $t
}
function New-TwCard([string]$Bg = '#161A21') {
    $b = [Windows.Controls.Border]::new()
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = [Windows.CornerRadius]::new(10)
    $b.Padding = New-TwThickness 16 12 16 12; $b.Margin = New-TwThickness 0 0 0 8
    $b.BorderBrush = Get-TwBrush '#1F2430'; $b.BorderThickness = New-TwThickness 1 1 1 1
    return $b
}
function New-TwBadge([string]$Text, [string]$Bg, [string]$Fg) {
    $b = [Windows.Controls.Border]::new()
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = [Windows.CornerRadius]::new(5)
    $b.Padding = New-TwThickness 7 2 7 2; $b.Margin = New-TwThickness 6 0 0 0; $b.VerticalAlignment = 'Center'
    $b.Child = New-TwTextBlock $Text 10.5 $Fg 'SemiBold' -NoWrap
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
function Add-TwHeader([string]$Text) { $t = New-TwTextBlock $Text 12 '#8A93A5' 'SemiBold'; $t.Margin = New-TwThickness 2 14 0 8; Add-TwContent $t }
function Show-TwMessage([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    if ($Buttons -eq 'YesNo') { return [string][Windows.MessageBox]::Show($win, $Text, 'Win11 Tweaker', $Buttons, $Icon, 'No') }
    return [string][Windows.MessageBox]::Show($win, $Text, 'Win11 Tweaker', $Buttons, $Icon)
}

# ------------------------------------------------------------ фоновые задания
function Set-TwBusy([bool]$Busy, [string]$Text = '', [bool]$Cancellable = $false) {
    $ui.LanguageButton.IsEnabled = -not $Busy
    $ui.BtnRefresh.IsEnabled = -not $Busy
    $ui.DriftRestore.IsEnabled = (-not $Busy) -and $script:IsAdmin
    $ui.BtnApplyRec.IsEnabled = (-not $Busy) -and $script:IsAdmin -and [bool]$script:State
    $ui.BtnRevertAll.IsEnabled = (-not $Busy) -and $script:IsAdmin -and [bool]$script:State
    $ui.ContentHost.IsEnabled = (-not $Busy) -and [bool]$script:State
    if ($ui.BtnCancelJob) {
        $ui.BtnCancelJob.Visibility = if ($Busy -and $Cancellable) { 'Visible' } else { 'Collapsed' }
        $ui.BtnCancelJob.IsEnabled = ($Busy -and $Cancellable)
    }
    if ($Busy) { $ui.StatusText.Text = "⏳ $Text…"; $ui.Progress.IsIndeterminate = $true }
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
# Do not send script blocks tied to the worker runspace back to WPF.
$display = foreach ($item in $script:TwCatalog) {
    [pscustomobject]@{
        Id = $item.Id; Cat = $item.Cat; Name = $item.Name; Desc = $item.Desc; Why = $item.Why; Tags = $item.Tags
        Rec = $item.Rec; Risk = $item.Risk; Reboot = $item.Reboot; Impact = $item.Impact
        Os = $item.Os; MinBuild = $item.MinBuild; MaxBuild = $item.MaxBuild
        NoPreset = [bool]$item.NoPreset; EnableOnly = [bool]$item.EnableOnly; ConfirmOnly = [bool]$item.ConfirmOnly; Appx = $item.Appx
    }
}
[pscustomobject]@{
    Catalog = $display; Categories = $script:TwCategories
    Tweaks = $tw; Moves = $mv; Guard = $guard; Startup = $startup; Timings = $times
    FreeSystem = $vol.AvailableFreeSpace; SizeSystem = $vol.TotalSize
    Volumes = $volumes; Target = $target; Sys = $sysInfo
    GamingApps = $gamingApps; Suggestion = $suggestion; Drift = $drift; Updated = $updated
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
    [void]$sp.Children.Add((New-TwTextBlock $whyLine 12.5 '#E7E9EE'))
    if ($Item.PSObject.Properties['Impact'] -or ($Item -is [hashtable] -and $Item.ContainsKey('Impact'))) {
        if ($Item.Impact -and $Item.Risk -and $Item.Os -and $Item.Reboot) {
            $meta = '{0}  ·  {1}: {2}  ·  {3}: {4}  ·  OS: {5}' -f $Item.Id,
                (Get-TwText 'filter.impactLabel'), (Get-TwText ('impact.' + $Item.Impact)),
                (Get-TwText 'filter.riskLabel'), (Get-TwText ('risk.' + $Item.Risk)), $Item.Os
            $mt = New-TwTextBlock $meta 11 '#8A93A5'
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

function New-TwTweakRow($t) {
    $state = Get-TwItemState $t.Id
    $card = New-TwCard; $g = New-TwGrid3
    Set-TwElementWhy $card $t
    $cb = New-Object Windows.Controls.CheckBox
    $cb.Style = $win.FindResource('Switch'); $cb.VerticalAlignment = 'Center'; $cb.Margin = New-TwThickness 0 0 16 0; $cb.Tag = $t.Id
    switch ($state) {
        'On'      { $cb.IsChecked = $true }
        'Partial' { $cb.IsChecked = $null }
        'Off'     { $cb.IsChecked = $false }
        default   { $cb.IsChecked = $false; $cb.IsEnabled = $false }
    }
    if (-not $script:IsAdmin -or ($t.EnableOnly -and $state -eq 'On')) { $cb.IsEnabled = $false }
    $cb.Add_Click({ param($s, $e) try { Invoke-TwToggle $s } catch { Write-TwLog "UI: $($_.Exception.Message)" 'ERR' } })
    [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)

    $txt = [Windows.Controls.StackPanel]::new()
    $name = New-TwTextBlock $t.Name 14 '#F2F4F8' 'SemiBold'
    $descText = $t.Desc
    if ($t.Id -eq 'game.powerthrottle' -and $script:TwSettings.powerThrottleExe) {
        $descText += '  [' + (Split-Path -Leaf $script:TwSettings.powerThrottleExe) + ']'
    }
    $desc = New-TwTextBlock $descText 12 '#8A93A5'; $desc.Margin = New-TwThickness 0 3 0 0
    [void]$txt.Children.Add($name); [void]$txt.Children.Add($desc)
    [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)

    $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.Margin = New-TwThickness 12 0 0 0; $right.VerticalAlignment = 'Center'
    if ($t.Id -eq 'game.powerthrottle') {
        $btnExe = New-TwButton (Get-TwText 'game.powerthrottle.pick') 'Btn'
        $btnExe.Padding = New-TwThickness 9 4 9 4; $btnExe.FontSize = 11.5; $btnExe.IsEnabled = $script:IsAdmin
        $btnExe.Add_Click({
            if (Select-TwThrottleExe) { Update-TwState }
        })
        [void]$right.Children.Add($btnExe)
    }
    if ($t.Impact) {
        [void]$right.Children.Add((New-TwBadge (Get-TwText ('impact.' + $t.Impact)) '#182030' '#9DB2D8'))
    }
    if ($t.Rec) { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.rec') '#1A2742' '#8FB3FF')) }
    switch ($t.Reboot) {
        'Logoff'   { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.logoff') '#2B2440' '#C3A8FF')) }
        'Reboot'   { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.restart') '#2B2440' '#C3A8FF')) }
        'Explorer' { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.explorer') '#17302B' '#8FE0C8')) }
    }
    switch ($t.Risk) {
        'Security' { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.sec') '#3A1D24' '#FF9DAD')) }
        'Caution'  { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.caution') '#3A2A12' '#F3C46B')) }
    }
    $st = switch ($state) { 'On' { New-TwTextBlock (Get-TwText 'state.on') 12 '#6FD08C' -NoWrap } 'Partial' { New-TwTextBlock (Get-TwText 'state.partial') 12 '#F3C46B' -NoWrap }
                            'Off' { New-TwTextBlock (Get-TwText 'state.off') 12 '#5D6678' -NoWrap } 'NA' { New-TwTextBlock (Get-TwText 'state.na') 12 '#5D6678' -NoWrap } default { New-TwTextBlock '…' 12 '#5D6678' -NoWrap } }
    $st.Margin = New-TwThickness 12 0 0 0; $st.Width = 92; $st.TextAlignment = 'Right'; $st.VerticalAlignment = 'Center'
    [void]$right.Children.Add($st)
    [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
    $card.Child = $g
    return $card
}

function Invoke-TwToggle($cb) {
    $t = $script:TwCatalog | Where-Object { $_.Id -eq $cb.Tag } | Select-Object -First 1
    $enable = ($cb.IsChecked -eq $true)
    $selectedExe = $null
    if ($t.Id -eq 'game.powerthrottle' -and $enable -and (-not $script:TwSettings.powerThrottleExe -or -not (Test-Path -LiteralPath $script:TwSettings.powerThrottleExe -PathType Leaf))) {
        $selectedExe = Select-TwThrottleExe -Preview
        if (-not $selectedExe) { Show-TwPage $script:Page; return }
    }
    $ask = $null
    if ($t.Appx -and $enable) {
        $ask = (Get-TwText 'ask.remove') + [Environment]::NewLine + ($t.Appx -join [Environment]::NewLine)
    } elseif (($t.ConfirmOnly -or $t.Risk -in 'Caution', 'Security') -and $enable) {
        $ask = ((Get-TwText 'ask.apply') -f $t.Name) + [Environment]::NewLine + $t.Desc
    }
    if ($ask -and (Show-TwMessage $ask 'YesNo' 'Warning') -ne 'Yes') { Show-TwPage $script:Page; return }
    Start-TwPreview @{ Kind = $(if ($enable) { 'Apply' } else { 'Revert' }); Ids = @($t.Id); Batch = [bool]$t.Appx; Exe = $selectedExe }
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
        [hashtable]$StateMap = $null
    )
    $tokens = @($Query.Trim() -split '\s+' | Where-Object { $_ })
    $riskOrder = @{ Safe = 1; Explorer = 2; Reboot = 3; Caution = 4; Security = 5 }
    $stateOrder = @{ On = 1; Partial = 2; Off = 3; NA = 4 }
    $indexed = New-Object System.Collections.Generic.List[object]
    $idx = 0
    foreach ($t in @($Items)) {
        $idx++
        if (-not $t) { continue }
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
            $haystack = @($t.Name, $t.Desc, $t.Id, $t.Why, ($t.Tags -join ' '), $catText, $t.Impact, $t.Risk, $t.Os, $t.Reboot) -join ' '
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
    $allItems = @($script:TwCatalog | Where-Object { $_.Cat -eq $Key })
    $filtered = @(Select-TwTweaks -Items $allItems -Impact $script:FilterImpact -Risk $script:FilterRisk -Os $script:FilterOs -Reboot $script:FilterReboot -Sort $script:SortOrder)
    $ui.PageTitle.Text = $script:TwCategories[$Key]
    $on = if ($script:State) { @($allItems | Where-Object { (Get-TwItemState $_.Id) -eq 'On' }).Count } else { '…' }
    $hint = (Get-TwText 'section.hint') -f $on, $allItems.Count
    if ($filtered.Count -ne $allItems.Count) {
        $hint += '  ·  ' + ((Get-TwText 'filter.shown') -f $filtered.Count, $allItems.Count)
    }
    $ui.PageHint.Text = $hint
    if ($script:IsAdmin) {
        $b = New-TwButton (Get-TwText 'section.apply') 'Btn'; $b.Margin = New-TwThickness 0 0 0 0; $b.Tag = $Key
        $b.Add_Click({ param($s, $e) Invoke-TwRecommendedPrompt $s.Tag })
        Add-TwContent (New-TwRow @($b))
    }
    Add-TwContent (New-TwFilterBar)
    if (-not $filtered.Count) {
        Add-TwContent (New-TwTextBlock (Get-TwText 'filter.empty') 13 '#8A93A5')
        return
    }
    foreach ($t in $filtered) { Add-TwContent (New-TwTweakRow $t) }
}

function Show-TwSearch {
    $q = $ui.SearchBox.Text.Trim()
    $ui.PageTitle.Text = if ($q) { (Get-TwText 'section.search') -f $q } else { Get-TwText 'filter.allTitle' }
    $hits = @(Select-TwTweaks -Items $script:TwCatalog -Query $q -Impact $script:FilterImpact -Risk $script:FilterRisk -Os $script:FilterOs -Reboot $script:FilterReboot -Sort $script:SortOrder)
    $ui.PageHint.Text = (Get-TwText 'section.found') -f $hits.Count
    Add-TwContent (New-TwFilterBar)
    if (-not $hits.Count) {
        Add-TwContent (New-TwTextBlock (Get-TwText 'filter.empty') 13 '#8A93A5')
        return
    }
    if ($script:SortOrder -ne 'Default') {
        foreach ($t in $hits) { Add-TwContent (New-TwTweakRow $t) }
    } else {
        foreach ($grp in ($hits | Group-Object { $_.Cat })) {
            Add-TwHeader ($script:TwCategories[$grp.Name].ToUpper())
            foreach ($t in $grp.Group) { Add-TwContent (New-TwTweakRow $t) }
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
        } elseif ($t.PSObject.Properties['Name']) {
            $t.Name = Get-TwText ($t.Id + '.name')
            $t.Desc = Get-TwText ($t.Id + '.desc')
            $t.Why = Get-TwText ($t.Id + '.why')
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
    $mustPrompt = [bool](@($rawTweaks | Where-Object { $_.Appx -or $_.ConfirmOnly -or $_.Risk -eq 'Caution' }).Count -gt 0)
    $allowedTweaks = @($rawTweaks | Where-Object { -not ($_.ConfirmOnly -or $_.Appx -or $_.Risk -eq 'Security' -or $_.EnableOnly -or $_.NoPreset) })
    if (-not $allowedTweaks.Count) {
        if ($rawTweaks.Count -gt 0) {
            $blockedIds = ($rawTweaks | ForEach-Object { $_.Id }) -join ', '
            [void](Show-TwMessage ((Get-TwText 'cli.manual') -f $blockedIds) 'OK' 'Warning')
        }
        return $false
    }
    $names = @($Selection.Presets | ForEach-Object { Get-TwText $_.Name }) -join ' + '
    $todo = @($allowedTweaks | Where-Object { (Get-TwItemState $_.Id) -in 'Off', 'Partial' })
    $primary = if ($PresetIds.Count) { $PresetIds[0] } else { '' }
    $addons = @($PresetIds | Select-Object -Skip 1)
    if (-not $todo.Count) {
        Save-TwPresetSettings -Primary $primary -Addons $addons
        [void](Show-TwMessage (Get-TwText 'preset.alreadyDone'))
        Show-TwPage $script:Page
        return $true
    }
    $effectiveSkip = $SkipPrompt -and (-not $mustPrompt)
    if (-not $effectiveSkip) {
        $icon = if ($mustPrompt) { 'Warning' } else { 'Question' }
        $msg = ((Get-TwText 'preset.applyAsk') -f $names, $todo.Count) + [Environment]::NewLine + (($todo | ForEach-Object { $_.Name }) -join ' · ')
        if ((Show-TwMessage $msg 'YesNo' $icon) -ne 'Yes') { return $false }
    }
    Start-TwPreview @{ Kind = 'Preset'; Ids = @($todo.Id); Modes = @($PresetIds); Batch = $true }
    return $true
}

function Show-TwPresets {
    $ui.ContentHost.Children.Clear()
    $ui.PageTitle.Text = Get-TwText 'nav.presets'
    $ui.PageHint.Text = Get-TwText 'preset.hint'
    if (-not $script:State) { Add-TwContent (New-TwTextBlock (Get-TwText 'tools.loading') 14 '#8A93A5'); return }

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

    $btnWiz = New-TwButton (Get-TwText 'preset.openWizard') 'Btn'
    $btnWiz.Add_Click({ Show-TwWizard })
    $btnExport = New-TwButton (Get-TwText 'profile.export')
    $btnExport.Add_Click({ param($sender,$e) Show-TwProfileDialog -Export -Checks $sender.Tag })
    $btnImport = New-TwButton (Get-TwText 'profile.import')
    $btnImport.Add_Click({ Show-TwProfileDialog })
    Add-TwContent (New-TwRow @($btnWiz,$btnExport,$btnImport))

    # Auto-suggestion banner
    $sugPreset = Get-TwPreset $suggestion.PresetId
    if ($sugPreset) {
        $recCard = New-TwCard '#13203A'
        $recGrid = New-TwGrid3
        $recInfo = [Windows.Controls.StackPanel]::new()
        [void]$recInfo.Children.Add((New-TwTextBlock ((Get-TwText 'preset.recommendTitle') -f (Get-TwText $sugPreset.Name)) 15 'White' 'SemiBold'))
        $rsnColor = if ($suggestion.Warning) { '#F3C46B' } else { '#A9C1F5' }
        $rsn = New-TwTextBlock $suggestion.Reason 12.5 $rsnColor; $rsn.Margin = New-TwThickness 0 4 0 0
        [void]$recInfo.Children.Add($rsn)
        [Windows.Controls.Grid]::SetColumn($recInfo, 1); [void]$recGrid.Children.Add($recInfo)
        $btnUseRec = New-TwButton (Get-TwText 'preset.useRecommended') 'BtnAccent'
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
    foreach ($p in $script:TwPresets) {
        $isSelected = ($p.Id -eq $script:SelectedPreset)
        $isSuggested = ($suggestion -and $p.Id -eq $suggestion.PresetId)
        $isActive = ($p.Id -eq $script:TwSettings.activePreset)
        # The worker validated every preset. Count badges directly from its state map.
        $availableCount = 0; $onCount = 0
        foreach ($id in Get-TwPresetTweaks $p) {
            if (-not $s.Tweaks.ContainsKey($id) -or $s.Tweaks[$id] -eq 'NA') { continue }
            $availableCount++
            if ($s.Tweaks[$id] -eq 'On') { $onCount++ }
        }
        $percent = if ($availableCount) { [int][math]::Round(100 * $onCount / $availableCount) } else { 0 }

        $card = New-TwCard $(if ($isSelected) { '#162238' } else { '#161A21' })
        if ($isSelected) { $card.BorderBrush = Get-TwBrush '#4F8CFF' }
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
        $ic.Foreground = Get-TwBrush $(if ($isSelected) { '#4F8CFF' } else { '#9AA3B5' })
        $ic.VerticalAlignment = 'Center'; $ic.Margin = New-TwThickness 0 0 14 0
        [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$g.Children.Add($ic)

        $info = [Windows.Controls.StackPanel]::new()
        $titleRow = [Windows.Controls.WrapPanel]::new()
        [void]$titleRow.Children.Add((New-TwTextBlock (Get-TwText $p.Name) 14 'White' 'SemiBold' -NoWrap))
        [void]$titleRow.Children.Add((New-TwBadge ((Get-TwText 'preset.countBadge') -f $availableCount) '#1E2534' '#C9D2E3'))
        if ($availableCount -gt 0 -and $percent -gt 0) {
            [void]$titleRow.Children.Add((New-TwBadge ((Get-TwText 'preset.progressBadge') -f $percent) '#1C3B2A' '#6FD08C'))
        }
        if ($isSuggested) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.suggestedBadge') '#1E3A5F' '#93C5FD'))
        }
        if ($isActive) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.activeBadge') '#1C3B2A' '#6FD08C'))
        }
        if ($p.NotOnBattery) {
            [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'preset.acOnlyBadge') '#3A2A12' '#F3C46B'))
        }
        [void]$info.Children.Add($titleRow)
        $desc = New-TwTextBlock (Get-TwText $p.Desc) 12.5 '#9BA4B5'; $desc.Margin = New-TwThickness 0 4 0 0
        [void]$info.Children.Add($desc)
        [Windows.Controls.Grid]::SetColumn($info, 1); [void]$g.Children.Add($info)

        $mark = New-TwTextBlock $(if ($isSelected) { '●' } else { '○' }) 16 $(if ($isSelected) { '#4F8CFF' } else { '#4A5468' }) 'Bold'
        $mark.VerticalAlignment = 'Center'; $mark.Margin = New-TwThickness 12 0 0 0
        [Windows.Controls.Grid]::SetColumn($mark, 2); [void]$g.Children.Add($mark)

        $card.Child = $g
        Add-TwContent $card
    }

    # Custom preset editor when 'custom' is selected
    if ($script:SelectedPreset -eq 'custom') {
        Add-TwHeader (Get-TwText 'preset.custom.header')
        $customCard = New-TwCard
        $customSp = [Windows.Controls.StackPanel]::new()
        [void]$customSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.custom.hint') 12.5 '#9BA4B5'))
        $customChecks = New-Object System.Collections.Generic.List[object]
        $sv = [Windows.Controls.ScrollViewer]::new()
        $sv.MaxHeight = 220; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = New-TwThickness 0 8 0 10
        $listPanel = [Windows.Controls.StackPanel]::new()
        foreach ($t in $script:TwCatalog) {
            if ($t.Risk -eq 'Security' -or $t.EnableOnly -or $t.NoPreset -or $t.ConfirmOnly -or $t.Appx) { continue }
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
    [void]$addonSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.addonsHint') 12.5 '#9BA4B5'))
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
    $selection = Resolve-TwPresetSelection -PresetIds $selectedIds -Catalog $script:TwCatalog -StateMap $s.Tweaks

    # Conflict banner
    if ($selection.Conflicts.Count -gt 0) {
        $errCard = New-TwCard '#3A1D24'
        $errCard.BorderBrush = Get-TwBrush '#6B2B37'
        $errSp = [Windows.Controls.StackPanel]::new()
        [void]$errSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.conflict.title') 14 '#FF9AA8' 'SemiBold'))
        foreach ($cf in $selection.Conflicts) {
            $cfLine = New-TwTextBlock $cf.Message 12.5 '#FFD0D6'; $cfLine.Margin = New-TwThickness 0 3 0 0
            [void]$errSp.Children.Add($cfLine)
        }
        $blk = New-TwTextBlock (Get-TwText 'preset.conflict.blocked') 12 '#FF9AA8' 'SemiBold'; $blk.Margin = New-TwThickness 0 5 0 0
        [void]$errSp.Children.Add($blk)
        $errCard.Child = $errSp
        Add-TwContent $errCard
    }

    # Battery warning
    if ($selection.NotOnBattery -and $s.Sys.DeviceType -eq 'Laptop') {
        $batCard = New-TwCard '#3A2A12'
        $batCard.BorderBrush = Get-TwBrush '#7A5A20'
        $batCard.Child = New-TwTextBlock (Get-TwText 'preset.batteryWarn') 12.5 '#F3D9A4' 'SemiBold'
        Add-TwContent $batCard
    }

    # Preview & Apply
    Add-TwHeader (Get-TwText 'preset.previewHeader')
    $prevCard = New-TwCard
    $prevSp = [Windows.Controls.StackPanel]::new()
    $todoCount = @($selection.Tweaks | Where-Object { (Get-TwItemState $_.Id) -in 'Off', 'Partial' }).Count
    if ($selection.AvailableCount -eq 0) {
        [void]$prevSp.Children.Add((New-TwTextBlock (Get-TwText 'preset.previewEmpty') 13 '#9BA4B5'))
    } else {
        [void]$prevSp.Children.Add((New-TwTextBlock ((Get-TwText 'preset.previewSummary') -f $selection.AvailableCount, $todoCount, $selection.AppliedCount) 13 'White' 'SemiBold'))
        $pvScroll = [Windows.Controls.ScrollViewer]::new()
        $pvScroll.MaxHeight = 220; $pvScroll.VerticalScrollBarVisibility = 'Auto'; $pvScroll.Margin = New-TwThickness 0 8 0 10
        $pvList = [Windows.Controls.StackPanel]::new()
        foreach ($t in $selection.Tweaks) {
            $row = [Windows.Controls.DockPanel]::new(); $row.Margin = New-TwThickness 0 2 0 2
            $st = Get-TwItemState $t.Id
            $stColor = if ($st -eq 'On') { '#6FD08C' } elseif ($st -eq 'Partial') { '#F3C46B' } else { '#8A93A5' }
            $stBg = if ($st -eq 'On') { '#1C3B2A' } elseif ($st -eq 'Partial') { '#3A2E14' } else { '#1E2534' }
            $b = New-TwBadge (Get-TwStateLabel $st) $stBg $stColor
            [Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$row.Children.Add($b)
            [void]$row.Children.Add((New-TwTextBlock "$($t.Name)  ·  $($script:TwCategories[$t.Cat])" 12.5 '#D5DAE4'))
            [void]$pvList.Children.Add($row)
        }
        $pvScroll.Content = $pvList
        [void]$prevSp.Children.Add($pvScroll)
    }
    if (-not $script:IsAdmin) {
        $ro = New-TwTextBlock (Get-TwText 'wizard.readonly') 12 '#F3C46B'; $ro.Margin = New-TwThickness 0 0 0 8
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
    $wizWin.Background = Get-TwBrush '#0E1014'
    $wizWin.Foreground = Get-TwBrush '#E7E9EE'
    $wizWin.FontFamily = [Windows.Media.FontFamily]::new('Segoe UI Variable Text, Segoe UI')
    $wizWin.FontSize = 13
    $wizWin.Resources = $win.Resources

    $suggestion = if ($script:State -and $script:State.Suggestion) { $script:State.Suggestion }
                  elseif ($script:State -and $script:State.Sys) { Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps @() }
                  else { [pscustomobject]@{ PresetId = 'safe'; Reason = ''; Warning = ''; GamingApps = @() } }
    $initialPreset = if ($suggestion -and $suggestion.PresetId) { $suggestion.PresetId } else { 'safe' }

    $root = [Windows.Controls.Grid]::new()
    foreach ($h in @([Windows.GridLength]::Auto, (New-Object Windows.GridLength(1, 'Star')), [Windows.GridLength]::Auto)) {
        $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = $h; [void]$root.RowDefinitions.Add($rd)
    }

    # Top header
    $topBar = [Windows.Controls.DockPanel]::new(); $topBar.Margin = New-TwThickness 22 18 22 10
    $btnSkip = New-TwButton '' 'Btn'
    [Windows.Controls.DockPanel]::SetDock($btnSkip, 'Right')
    $hdrStack = [Windows.Controls.StackPanel]::new()
    $stepLabel = New-TwTextBlock '' 12 '#4F8CFF' 'SemiBold'
    $titleLabel = New-TwTextBlock '' 21 'White' 'SemiBold'
    $descLabel = New-TwTextBlock '' 13 '#9BA4B5'; $descLabel.Margin = New-TwThickness 0 4 0 0
    [void]$hdrStack.Children.Add($stepLabel); [void]$hdrStack.Children.Add($titleLabel); [void]$hdrStack.Children.Add($descLabel)
    [void]$topBar.Children.Add($btnSkip); [void]$topBar.Children.Add($hdrStack)
    [Windows.Controls.Grid]::SetRow($topBar, 0); [void]$root.Children.Add($topBar)

    # Scrollable step body
    $bodyScroll = [Windows.Controls.ScrollViewer]::new()
    $bodyScroll.VerticalScrollBarVisibility = 'Auto'; $bodyScroll.Padding = New-TwThickness 22 6 22 10
    $bodyHost = [Windows.Controls.StackPanel]::new()
    $bodyScroll.Content = $bodyHost
    [Windows.Controls.Grid]::SetRow($bodyScroll, 1); [void]$root.Children.Add($bodyScroll)

    # Bottom footer
    $footer = [Windows.Controls.Border]::new()
    $footer.Background = Get-TwBrush '#0B0D11'; $footer.BorderBrush = Get-TwBrush '#232935'
    $footer.BorderThickness = New-TwThickness 0 1 0 0; $footer.Padding = New-TwThickness 22 12 22 12
    $footDock = [Windows.Controls.DockPanel]::new()
    $btnBack = New-TwButton '' 'Btn'
    [Windows.Controls.DockPanel]::SetDock($btnBack, 'Left')
    $rightBtns = [Windows.Controls.StackPanel]::new(); $rightBtns.Orientation = 'Horizontal'
    [Windows.Controls.DockPanel]::SetDock($rightBtns, 'Right')
    $btnNext = New-TwButton '' 'BtnAccent'
    $btnApply = New-TwButton '' 'BtnAccent'
    [void]$rightBtns.Children.Add($btnNext); [void]$rightBtns.Children.Add($btnApply)
    [void]$footDock.Children.Add($btnBack); [void]$footDock.Children.Add($rightBtns)
    $footer.Child = $footDock
    [Windows.Controls.Grid]::SetRow($footer, 2); [void]$root.Children.Add($footer)

    $wizWin.Content = $root

    $state = @{
        Window = $wizWin; Step = 1; SelectedPreset = $initialPreset; Suggestion = $suggestion
        StepLabel = $stepLabel; TitleLabel = $titleLabel; DescLabel = $descLabel
        BodyHost = $bodyHost; BodyScroll = $bodyScroll
        BtnSkip = $btnSkip; BtnBack = $btnBack; BtnNext = $btnNext; BtnApply = $btnApply
        Render = $null
    }
    $wizWin.Tag = $state

    $renderStep = {
        param($TargetWin, [int]$StepNum)
        $st = $TargetWin.Tag
        $st.Step = $StepNum
        $TargetWin.Title = Get-TwText 'wizard.title'
        $st.StepLabel.Text = (Get-TwText 'wizard.step') -f $StepNum, 3
        $st.BtnSkip.Content = Get-TwText 'wizard.skip'
        $st.BtnBack.Content = Get-TwText 'wizard.back'
        $st.BtnNext.Content = Get-TwText 'wizard.next'
        $st.BtnApply.Content = Get-TwText 'wizard.apply'
        $st.BodyHost.Children.Clear()

        if ($StepNum -eq 1) {
            $st.TitleLabel.Text = Get-TwText 'wizard.step1.title'
            $st.DescLabel.Text = Get-TwText 'wizard.step1.desc'
            $st.BtnBack.Visibility = 'Collapsed'
            $st.BtnNext.Visibility = 'Visible'
            $st.BtnApply.Visibility = 'Collapsed'
            foreach ($pair in $script:LanguageOptions) {
                $langCode = $pair[0]
                $isCur = ($script:TwSettings.language -eq $langCode)
                $c = New-TwCard $(if ($isCur) { '#162238' } else { '#161A21' })
                if ($isCur) { $c.BorderBrush = Get-TwBrush '#4F8CFF' }
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Code = $langCode; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    $newLang = $info.Code
                    if ($script:TwSettings.language -ne $newLang) {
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
                $lbl = New-TwTextBlock (Get-TwText $pair[1]) 16 'White' 'SemiBold'
                [Windows.Controls.Grid]::SetColumn($lbl, 1); [void]$g.Children.Add($lbl)
                $mk = New-TwTextBlock $(if ($isCur) { '●' } else { '○' }) 16 $(if ($isCur) { '#4F8CFF' } else { '#4A5468' }) 'Bold'
                [Windows.Controls.Grid]::SetColumn($mk, 2); [void]$g.Children.Add($mk)
                $c.Child = $g
                [void]$st.BodyHost.Children.Add($c)
            }
        } elseif ($StepNum -eq 2) {
            $st.TitleLabel.Text = Get-TwText 'wizard.step2.title'
            $st.DescLabel.Text = Get-TwText 'wizard.step2.desc'
            $st.BtnBack.Visibility = 'Visible'
            $st.BtnNext.Visibility = 'Visible'
            $st.BtnApply.Visibility = 'Collapsed'
            $sug = $st.Suggestion
            if ($sug -and $sug.Reason) {
                $rc = New-TwCard '#13203A'
                $rsnColor = if ($sug.Warning) { '#F3C46B' } else { '#A9C1F5' }
                $rc.Child = New-TwTextBlock $sug.Reason 13 $rsnColor 'SemiBold'
                [void]$st.BodyHost.Children.Add($rc)
            }
            $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            foreach ($p in $script:TwPresets) {
                if ($p.Id -eq 'custom' -and -not @($script:TwSettings.customTweaks).Count) { continue }
                $isSel = ($p.Id -eq $st.SelectedPreset)
                $isSug = ($sug -and $p.Id -eq $sug.PresetId)
                $pRes = Resolve-TwPresetSelection -PresetIds @($p.Id) -Catalog $script:TwCatalog -StateMap $tweakStates
                $c = New-TwCard $(if ($isSel) { '#162238' } else { '#161A21' })
                if ($isSel) { $c.BorderBrush = Get-TwBrush '#4F8CFF' }
                $c.Cursor = [Windows.Input.Cursors]::Hand
                $c.Tag = @{ Id = $p.Id; Win = $TargetWin }
                $c.Add_MouseLeftButtonUp({
                    param($sender, $e)
                    $info = $sender.Tag
                    $info.Win.Tag.SelectedPreset = $info.Id
                    & $info.Win.Tag.Render $info.Win 2
                })
                $g = New-TwGrid3
                $ic = [Windows.Controls.TextBlock]::new()
                $ic.Text = [string]$p.Icon; $ic.FontFamily = $iconFont; $ic.FontSize = 18
                $ic.Foreground = Get-TwBrush $(if ($isSel) { '#4F8CFF' } else { '#9AA3B5' })
                $ic.VerticalAlignment = 'Center'; $ic.Margin = New-TwThickness 0 0 12 0
                [Windows.Controls.Grid]::SetColumn($ic, 0); [void]$g.Children.Add($ic)

                $sp = [Windows.Controls.StackPanel]::new()
                $tr = [Windows.Controls.WrapPanel]::new()
                [void]$tr.Children.Add((New-TwTextBlock (Get-TwText $p.Name) 14 'White' 'SemiBold' -NoWrap))
                [void]$tr.Children.Add((New-TwBadge ((Get-TwText 'preset.countBadge') -f $pRes.AvailableCount) '#1E2534' '#C9D2E3'))
                if ($isSug) { [void]$tr.Children.Add((New-TwBadge (Get-TwText 'preset.suggestedBadge') '#1E3A5F' '#93C5FD')) }
                if ($p.NotOnBattery) { [void]$tr.Children.Add((New-TwBadge (Get-TwText 'preset.acOnlyBadge') '#3A2A12' '#F3C46B')) }
                [void]$sp.Children.Add($tr)
                $ds = New-TwTextBlock (Get-TwText $p.Desc) 12.5 '#9BA4B5'; $ds.Margin = New-TwThickness 0 3 0 0
                [void]$sp.Children.Add($ds)
                [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)

                $mk = New-TwTextBlock $(if ($isSel) { '●' } else { '○' }) 16 $(if ($isSel) { '#4F8CFF' } else { '#4A5468' }) 'Bold'
                $mk.VerticalAlignment = 'Center'; $mk.Margin = New-TwThickness 10 0 0 0
                [Windows.Controls.Grid]::SetColumn($mk, 2); [void]$g.Children.Add($mk)
                $c.Child = $g
                [void]$st.BodyHost.Children.Add($c)
            }
        } else {
            $presetObj = Get-TwPreset $st.SelectedPreset
            if (-not $presetObj) { $presetObj = Get-TwPreset 'safe' }
            $tweakStates = if ($script:State) { $script:State.Tweaks } else { $null }
            $res = Resolve-TwPresetSelection -PresetIds @($presetObj.Id) -Catalog $script:TwCatalog -StateMap $tweakStates
            $st.TitleLabel.Text = Get-TwText 'wizard.step3.title'
            $st.DescLabel.Text = (Get-TwText 'wizard.step3.desc') -f (Get-TwText $presetObj.Name), $res.AvailableCount
            $st.BtnBack.Visibility = 'Visible'
            $st.BtnNext.Visibility = 'Collapsed'
            $st.BtnApply.Visibility = 'Visible'
            $st.BtnApply.IsEnabled = $script:IsAdmin -and ($res.AvailableCount -gt 0)
            $st.BtnApply.Tag = @{ Id = $presetObj.Id; Selection = $res; Win = $TargetWin }

            if (-not $script:IsAdmin) {
                $roCard = New-TwCard '#3A2A12'
                $roCard.BorderBrush = Get-TwBrush '#7A5A20'
                $roCard.Child = New-TwTextBlock (Get-TwText 'wizard.readonly') 12.5 '#F3D9A4' 'SemiBold'
                [void]$st.BodyHost.Children.Add($roCard)
            }
            if ($res.NotOnBattery -and $script:State -and $script:State.Sys.DeviceType -eq 'Laptop') {
                $btCard = New-TwCard '#3A2A12'
                $btCard.BorderBrush = Get-TwBrush '#7A5A20'
                $btCard.Child = New-TwTextBlock (Get-TwText 'preset.batteryWarn') 12.5 '#F3D9A4' 'SemiBold'
                [void]$st.BodyHost.Children.Add($btCard)
            }
            if ($res.AvailableCount -eq 0) {
                [void]$st.BodyHost.Children.Add((New-TwTextBlock (Get-TwText 'preset.previewEmpty') 13 '#9BA4B5'))
            } else {
                foreach ($t in $res.Tweaks) {
                    $c = New-TwCard
                    Set-TwElementWhy $c $t
                    $g = New-TwGrid3
                    $sp = [Windows.Controls.StackPanel]::new()
                    [void]$sp.Children.Add((New-TwTextBlock $t.Name 13.5 'White' 'SemiBold'))
                    $catName = if ($script:TwCategories -and $script:TwCategories.Contains($t.Cat)) { $script:TwCategories[$t.Cat] } else { $t.Cat }
                    [void]$sp.Children.Add((New-TwTextBlock "$catName · $($t.Desc)" 12 '#8A93A5'))
                    [Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)
                    $cur = Get-TwItemState $t.Id
                    $badge = New-TwBadge (Get-TwStateLabel $cur) $(if ($cur -eq 'On') { '#1C3B2A' } else { '#1E2534' }) $(if ($cur -eq 'On') { '#6FD08C' } else { '#C9D2E3' })
                    [Windows.Controls.Grid]::SetColumn($badge, 2); [void]$g.Children.Add($badge)
                    $c.Child = $g
                    [void]$st.BodyHost.Children.Add($c)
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
        if ($w.Tag.Step -lt 3) { & $w.Tag.Render $w ($w.Tag.Step + 1) }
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

function Show-TwOverview {
    $ui.PageTitle.Text = (Get-TwText 'nav.overview')
    $ui.PageHint.Text = Get-TwText 'overview.hint'
    if (-not $script:State) { Add-TwContent (New-TwTextBlock (Get-TwText 'tools.loading') 14 '#8A93A5'); return }
    $s = $script:State

    $rec = @($script:TwCatalog | Where-Object { $_.Rec -and (Get-TwItemState $_.Id) -ne 'NA' })
    $done = @($rec | Where-Object { (Get-TwItemState $_.Id) -eq 'On' }).Count
    $card = New-TwCard '#13203A'
    $sp = [Windows.Controls.StackPanel]::new()
    $activeIds = @(Get-TwActivePresetIds)
    if ($activeIds.Count -gt 0) {
        $modeRes = Resolve-TwPresetSelection -PresetIds $activeIds -Catalog $script:TwCatalog -StateMap $s.Tweaks
        $modeNames = @($modeRes.Presets | ForEach-Object { Get-TwText $_.Name }) -join ' + '
        [void]$sp.Children.Add((New-TwTextBlock ((Get-TwText 'overview.mode') -f $modeNames, $modeRes.Percent, $modeRes.AppliedCount, $modeRes.AvailableCount) 17 'White' 'SemiBold'))
        $mb = [Windows.Controls.ProgressBar]::new()
        $mb.Height = 6; $mb.Maximum = 100; $mb.Value = $modeRes.Percent
        $mb.Background = Get-TwBrush '#232935'; $mb.Foreground = Get-TwBrush '#4F8CFF'
        $mb.BorderThickness = New-TwThickness 0 0 0 0; $mb.Margin = New-TwThickness 0 6 0 10
        [void]$sp.Children.Add($mb)
    } else {
        $modeRow = [Windows.Controls.DockPanel]::new(); $modeRow.Margin = New-TwThickness 0 0 0 10
        $btnMode = New-TwButton (Get-TwText 'overview.modeOpen') 'Btn'
        [Windows.Controls.DockPanel]::SetDock($btnMode, 'Right')
        $btnMode.Add_Click({
            foreach ($nav in $ui.NavList.Items) {
                if ($nav.Tag -eq 'presets') { $ui.NavList.SelectedItem = $nav; break }
            }
        })
        [void]$modeRow.Children.Add($btnMode)
        $mn = New-TwTextBlock (Get-TwText 'overview.modeNone') 14 '#C9D8F5' 'SemiBold'
        $mn.VerticalAlignment = 'Center'
        [void]$modeRow.Children.Add($mn)
        [void]$sp.Children.Add($modeRow)
    }
    [void]$sp.Children.Add((New-TwTextBlock ((Get-TwText 'overview.recs') -f $done, $rec.Count) 18 'White' 'SemiBold'))
    $left = @($rec | Where-Object { (Get-TwItemState $_.Id) -ne 'On' } | ForEach-Object { $_.Name })
    $hint = if ($left.Count) { (Get-TwText 'overview.left') + ' · ' + ($left -join ' · ') } else { Get-TwText 'rec.done' }
    $h = New-TwTextBlock $hint 12.5 '#A9C1F5'; $h.Margin = New-TwThickness 0 4 0 0; [void]$sp.Children.Add($h)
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
        $row = [Windows.Controls.StackPanel]::new(); $row.Orientation = 'Horizontal'; $row.Margin = New-TwThickness 0 3 0 3
        $mark = if ($g.Ok -eq $true) { New-TwTextBlock '✓' 14 '#6FD08C' 'Bold' } elseif ($null -eq $g.Ok) { New-TwTextBlock '?' 14 '#F3C46B' 'Bold' } else { New-TwTextBlock '✗' 14 '#FF6B81' 'Bold' }
        $mark.Width = 24
        [void]$row.Children.Add($mark)
        $n = New-TwTextBlock $g.Name 13 '#E7E9EE' 'SemiBold' -NoWrap; $n.Width = 230; [void]$row.Children.Add($n)
        [void]$row.Children.Add((New-TwTextBlock $g.Detail 13 '#8A93A5' -NoWrap))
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
        $cb.IsChecked = [bool]$it.Enabled; $cb.Tag = $i; $cb.IsEnabled = $script:IsAdmin -and -not (Test-TwStartupProtected $it)
        $cb.Add_Click({ param($s, $e)
            $item = $script:State.Startup[[int]$s.Tag]
            Start-TwJob ((Get-TwText 'nav.startup') + ' · ' + $item.Name) 'Set-TwStartupItem $TwItem $TwEnable' @{ TwItem = $item; TwEnable = ($s.IsChecked -eq $true) } { Update-TwState } })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)
        $txt = [Windows.Controls.StackPanel]::new()
        [void]$txt.Children.Add((New-TwTextBlock $it.Name 14 '#F2F4F8' 'SemiBold' -NoWrap))
        $cmd = New-TwTextBlock ([string]$it.Command) 11.5 '#6F788A' -NoWrap; $cmd.Margin = New-TwThickness 0 3 0 0; $cmd.ToolTip = [string]$it.Command
        [void]$txt.Children.Add($cmd)
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)
        $b = New-TwBadge $it.Scope '#1D2330' '#AEB6C6'
        [Windows.Controls.Grid]::SetColumn($b, 2); [void]$g.Children.Add($b)
        $card.Child = $g; Add-TwContent $card
        $i++
    }
}

function Show-TwCleanup {
    $ui.PageTitle.Text = (Get-TwText 'nav.cleanup')
    $ui.PageHint.Text = Get-TwText 'clean.hint'
    $bSize = New-TwButton (Get-TwText 'clean.size'); $bSize.Margin = New-TwThickness 0 0 0 0
    $bSize.Add_Click({ Start-TwJob (Get-TwText 'clean.calculate') '$r = @{}; $i = 0; foreach ($c in $script:TwCleanup) { if (-not (Test-TwAvailable $c)) { continue }; $i++; Send-TwProgress ([int](100 * $i / $script:TwCleanup.Count)) $c.Name; try { $r[$c.Id] = [int64](@(& $c.Size) | Select-Object -Last 1) } catch { $r[$c.Id] = [int64]0 } }; $r' @{} { param($r) $script:CleanSize = $r; Show-TwPage 'cleanup' } })
    $bRun = New-TwButton (Get-TwText 'clean.submit') 'BtnAccent'; $bRun.IsEnabled = $script:IsAdmin
    $bRun.Add_Click({
        $picked = @($script:TwCleanup | Where-Object { $script:CleanSel[$_.Id] -and (Test-TwAvailable $_) })
        $ids = @($picked | ForEach-Object { $_.Id })
        if (-not $ids.Count) { return }
        $danger = @($picked | Where-Object { $_.Danger })
        $msg = (Get-TwText 'clean.ask') + [Environment]::NewLine + ($picked.Name -join [Environment]::NewLine)
        if ((Show-TwMessage $msg 'YesNo' $(if ($danger.Count) { 'Warning' } else { 'Question' })) -ne 'Yes') { return }
        Start-TwJob (Get-TwText 'nav.cleanup') 'if ($TwIds.Count -gt 1) { Protect-TwBatch $script:TwCatalog }; $null = Invoke-TwCleanup $TwIds' @{ TwIds = $ids } { $script:CleanSize = @{}; Update-TwState } })
    Add-TwContent (New-TwRow @($bSize, $bRun))
    $total = [int64]0
    foreach ($c in $script:TwCleanup) {
        if (-not (Test-TwAvailable $c)) { continue }
        $card = New-TwCard $(if ($c.Danger) { '#1C1519' } else { '#161A21' }); $g = New-TwGrid3
        $cb = New-Object Windows.Controls.CheckBox; $cb.Style = $win.FindResource('Check'); $cb.Margin = New-TwThickness 0 0 14 0
        $cb.IsChecked = [bool]$script:CleanSel[$c.Id]; $cb.Tag = $c.Id
        $cb.Add_Click({ param($s, $e) $script:CleanSel[$s.Tag] = ($s.IsChecked -eq $true) })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)
        $txt = [Windows.Controls.StackPanel]::new()
        [void]$txt.Children.Add((New-TwTextBlock $c.Name 14 '#F2F4F8' 'SemiBold'))
        $d = New-TwTextBlock $c.Desc 12 '#8A93A5'; $d.Margin = New-TwThickness 0 3 0 0; [void]$txt.Children.Add($d)
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)
        $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        if ($c.Danger) { [void]$right.Children.Add((New-TwBadge (Get-TwText 'badge.danger') '#4A1B25' '#FF9DAD')) }
        $sizeText = if ($script:CleanSize.ContainsKey($c.Id)) { $v = [int64]$script:CleanSize[$c.Id]; if ($v -lt 0) { (Get-TwText 'clean.actual') } else { $total += $v; Format-TwSize $v } } else { '—' }
        $sz = New-TwTextBlock $sizeText 13 '#E7E9EE' 'SemiBold' -NoWrap; $sz.Width = 90; $sz.TextAlignment = 'Right'; $sz.Margin = New-TwThickness 12 0 0 0
        [void]$right.Children.Add($sz)
        [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
        $card.Child = $g; Add-TwContent $card
    }
    if ($script:CleanSize.Count) { $ui.PageHint.Text += '  ' + ((Get-TwText 'clean.total') -f (Format-TwSize $total)) }
}

function Show-TwMove {
    $ui.PageTitle.Text = Get-TwText 'nav.move'
    $ui.PageHint.Text = Get-TwText 'move.hint'
    if (-not $script:State) { return }
    if (-not $script:TwVolumes.Count) { $ui.PageHint.Text = Get-TwText 'move.none'; return }
    $label = New-TwTextBlock (Get-TwText 'move.drive') 13 '#AEB6C6' 'SemiBold'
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
        $cb.Add_Click({ param($s, $e) $script:MoveSel[$s.Tag] = ($s.IsChecked -eq $true) })
        [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)
        $txt = [Windows.Controls.StackPanel]::new()
        [void]$txt.Children.Add((New-TwTextBlock $m.Name 14 '#F2F4F8' 'SemiBold'))
        $d = New-TwTextBlock $m.Desc 12 '#8A93A5'; $d.Margin = New-TwThickness 0 3 0 0; [void]$txt.Children.Add($d)
        if ($m.Kind -ne 'Setting') {
            $dest = if ($state -eq 'Moved') { Get-TwMovedPath $m } else { Get-TwMoveDest $m.Src }
            $pth = New-TwTextBlock ("$($m.Src)  →  $dest") 11.5 '#8A93A5' -NoWrap
            $pth.ToolTip = $pth.Text; $pth.Margin = New-TwThickness 0 3 0 0; [void]$txt.Children.Add($pth)
        }
        [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)
        $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
        $badge = if ($state -eq 'Moved') { New-TwBadge (Get-TwText 'state.moved') '#16301F' '#6FD08C' }
                 else { New-TwBadge (Get-TwText 'state.source') '#3A2A12' '#F3C46B' }
        [void]$right.Children.Add($badge)
        $sizeText = if ($script:MoveSize.ContainsKey($m.Id)) { Format-TwSize ([int64]$script:MoveSize[$m.Id]) } else { '' }
        $sz = New-TwTextBlock $sizeText 13 '#E7E9EE' 'SemiBold' -NoWrap; $sz.Width = 80; $sz.TextAlignment = 'Right'; $sz.Margin = New-TwThickness 12 0 0 0
        [void]$right.Children.Add($sz)
        [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
        $card.Child = $g; Add-TwContent $card
    }
    if (-not $shown) { Add-TwContent (New-TwTextBlock (Get-TwText 'move.empty')) }
    $c = New-TwCard '#12161D'
    $c.Child = New-TwTextBlock (Get-TwText 'move.note') 12 '#8A93A5'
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
    Add-TwContent (New-TwRow @($b1, $b2, $b3, $b4, $b5))
    Add-TwHeader (Get-TwText 'backup.heading')
    . (Join-Path $AppDir 'History.ps1')
    $dirs = @(Get-TwBackupHistory)
    if (-not $dirs.Count) { Add-TwContent (New-TwTextBlock (Get-TwText 'backup.empty') 13 '#8A93A5') }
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
    Add-TwContent (New-TwTextBlock (Get-TwText 'history.hint') 12.5 '#A9C1F5')
    $c = New-TwCard '#12161D'
    $c.Child = New-TwTextBlock (Get-TwText 'backup.note') 12.5 '#8A93A5'
    Add-TwContent $c
}

function Show-TwRepair {
    $ui.PageTitle.Text = Get-TwText 'nav.repair'
    $ui.PageHint.Text = Get-TwText 'repair.hint'
    $noteCard = New-TwCard '#12161D'
    $noteCard.Child = New-TwTextBlock (Get-TwText 'repair.note') 12.5 '#9BA4B5'
    Add-TwContent $noteCard

    $groups = @('system', 'network', 'storage', 'reports')
    foreach ($grp in $groups) {
        $items = @($script:TwRepairs | Where-Object { $_.Group -eq $grp })
        if (-not $items.Count) { continue }
        Add-TwHeader ((Get-TwText ('repair.group.' + $grp)).ToUpperInvariant())
        foreach ($r in $items) {
            $avail = $true
            if ($r.Id -eq 'rep.battery' -and $script:State -and $script:State.Sys) {
                $avail = ($script:State.Sys.HasBattery -eq $true)
            } elseif ($r.Id -eq 'rep.trim' -and $script:State -and $script:State.Sys) {
                $avail = ($script:State.Sys.SystemDisk -ne 'HDD')
            }
            $card = New-TwCard $(if ($r.Caution) { '#1C1519' } else { '#161A21' })
            Set-TwElementWhy $card $r
            $g = New-TwGrid3
            $txt = [Windows.Controls.StackPanel]::new()
            $titleRow = [Windows.Controls.WrapPanel]::new()
            [void]$titleRow.Children.Add((New-TwTextBlock $r.Name 14 '#F2F4F8' 'SemiBold'))
            if ($r.Caution) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'badge.caution') '#3A2A12' '#F3C46B')) }
            if ($r.ReadOnly) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.diag') '#17302B' '#8FE0C8')) }
            if ($r.Cancellable) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.cancel') '#1E2534' '#AEB6C6')) }
            if ($r.Admin) { [void]$titleRow.Children.Add((New-TwBadge (Get-TwText 'repair.badge.admin') '#252038' '#C3A8FF')) }
            [void]$txt.Children.Add($titleRow)
            $d = New-TwTextBlock $r.Desc 12 '#8A93A5'; $d.Margin = New-TwThickness 0 3 0 0
            [void]$txt.Children.Add($d)
            if (-not $avail) {
                $un = New-TwTextBlock (Get-TwText 'state.na') 11.5 '#F3C46B'; $un.Margin = New-TwThickness 0 3 0 0
                [void]$txt.Children.Add($un)
            }
            if ($script:RepairResults.ContainsKey($r.Id) -and $script:RepairResults[$r.Id].Text) {
                $resBox = New-TwTextBlock $script:RepairResults[$r.Id].Text 11.5 '#93C5FD'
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
    $ui.ContentHost.Children.Clear()
    if (-not $script:State -and $Key -notin 'overview', 'presets', 'repair') {
        $ui.PageTitle.Text = Get-TwText 'tools.loading'
        $ui.PageHint.Text = ''
        return
    }
    try {
        switch ($Key) {
            'presets' { Show-TwPresets } 'overview' { Show-TwOverview } 'startup' { Show-TwStartup }
            'repair' { Show-TwRepair } 'cleanup' { Show-TwCleanup } 'move' { Show-TwMove }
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
    $ui.BtnSupport.Content = Get-TwText 'support.nav'
    $ui.BtnSupport.Visibility = if ($script:DonationMethods.Count) { 'Visible' } else { 'Collapsed' }
    $ui.LanguageButton.Content = (Get-TwText 'tools.locale') -f $script:TwSettings.language.ToUpperInvariant()
    $ui.LanguageButton.ToolTip = Get-TwText 'tools.lang'
    $ui.SearchHint.Text = Get-TwText 'tools.search'
    $ui.BtnRefresh.Content = Get-TwText 'tools.refresh'
    $ui.BtnRevertAll.Content = Get-TwText 'tools.revert'
    $ui.BtnApplyRec.Content = Get-TwText 'tools.apply'
    $ui.BtnCancelJob.Content = Get-TwText 'repair.cancelBtn'
    $ui.LogTitle.Text = Get-TwText 'tools.log'
    $ui.DiskLabel.Text = (Get-TwText 'tools.disk') -f $env:SystemDrive
    $ui.BannerText.Text = Get-TwText 'tools.readonly'
    $ui.DriftRestore.Content = Get-TwText 'drift.restore'
    Update-TwDriftBanner
    $mode = if ($script:IsAdmin) { Get-TwText 'tools.admin' } else { Get-TwText 'tools.viewer' }
    $ui.SubTitle.Text = 'v' + $script:TwVersion + ' · ' + $mode
    $ui.NavList.Items.Clear()
    $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
    $navGroups = @(
        @('nav.group.optimize', @(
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
    $firstGroup = $true
    foreach ($grp in $navGroups) {
        $hdr = [Windows.Controls.ListBoxItem]::new()
        $hdr.Style = $win.FindResource('NavHeader')
        $hdr.Tag = $null
        $hdr.IsEnabled = $false
        if ($firstGroup) { $hdr.Padding = New-TwThickness 10 2 6 2; $firstGroup = $false }
        $hdr.Content = (Get-TwText $grp[0]).ToUpperInvariant()
        [void]$ui.NavList.Items.Add($hdr)
        foreach ($n in $grp[1]) {
            $item = [Windows.Controls.ListBoxItem]::new(); $item.Tag = $n[0]
            $sp = [Windows.Controls.StackPanel]::new(); $sp.Orientation = 'Horizontal'
            $ic = [Windows.Controls.TextBlock]::new(); $ic.Text = [string]$n[1]; $ic.FontFamily = $iconFont
            $ic.FontSize = 13.5; $ic.Width = 24; $ic.VerticalAlignment = 'Center'
            $lb = [Windows.Controls.TextBlock]::new(); $lb.Text = $n[2]; $lb.VerticalAlignment = 'Center'; $lb.FontSize = 12.5
            [void]$sp.Children.Add($ic); [void]$sp.Children.Add($lb); $item.Content = $sp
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
    if ($startGui) { $script:Workspace.Background = $win.Background }
    $script:Bc = [Windows.Media.BrushConverter]::new()
    $script:Brushes = @{}
    $script:ui = @{}
    foreach ($n in 'LanguageButton', 'BtnSupport', 'DiskLabel', 'LogTitle', 'SubTitle', 'DiskText', 'DiskBar', 'NavList', 'PageTitle', 'PageHint', 'SearchHint', 'SearchBox', 'BtnRefresh',
                   'BtnRevertAll', 'BtnApplyRec', 'DriftBanner', 'DriftText', 'DriftRestore', 'Banner', 'BannerText', 'ContentScroll', 'ContentHost', 'StatusText', 'Progress', 'BtnCancelJob', 'LogBox') {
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
$script:LanguageOptions = @(@('ru','wizard.langRu'), @('en','wizard.langEn'), @('kk','wizard.langKk'))
$script:DonationMethods = @(Get-TwDonationMethods)
. "$AppDir\Options.ps1"
$script:ModulesMs = $script:StartupWatch.ElapsedMilliseconds

if ($SelfTest -and -not $MeasureStartup) {
    $win.Content = $script:Workspace
    Test-TwLanguage
    if (-not (Test-TwOosuProfile)) { throw (Get-TwText 'oosu.invalid') }
    if (-not (Get-TwOosuExe)) { (Get-TwText 'oosu.missing') -f $script:TwOosuSite }
    $previousLanguage = $script:TwSettings.language
    $script:State = @{ Tweaks = @{}; Moves = @{}; Guard = @(); Startup = @(); FreeSystem = 0; SizeSystem = 0; GamingApps = @(); Suggestion = $null
        Sys = @{ Os = 'Win10'; Build = 19045; UBR = 0; Edition = 'Pro'; DisplayVersion = '22H2'; Architecture = 'x64'
                 Language = 'en-US'; DeviceType = 'Laptop'; SystemDisk = 'SSD'; RamGB = 16; HybridGpu = $true; GpuVendors = @('Intel', 'NVIDIA') } }
    foreach ($locale in 'ru', 'en', 'kk') {
        $script:TwSettings.language = $locale
        . (Join-Path $AppDir 'Catalog.ps1')
        Sync-TwCustomTweaks $script:TwCatalog
        . (Join-Path $AppDir 'Presets.ps1')
        . (Join-Path $AppDir 'Cleanup.ps1')
        . (Join-Path $AppDir 'Mover.ps1')
        . (Join-Path $AppDir 'Repair.ps1')
        $presetIssues = @(Test-TwPresets $script:TwPresets $script:TwCatalog)
        if ($presetIssues.Count) { throw ($presetIssues -join ', ') }
        foreach ($t in $script:TwCatalog) { $script:State.Tweaks[$t.Id] = 'Off' }
        foreach ($m in $script:TwMoves) { $script:State.Moves[$m.Id] = 'Absent' }
        $script:State.Suggestion = Get-TwPresetSuggestion -SystemInfo $script:State.Sys -GamingApps @()
        Set-TwInterfaceLanguage
        if (($ui.BtnSupport.Visibility -eq 'Visible') -ne ($script:DonationMethods.Count -gt 0)) { throw 'Support button visibility' }
        # Measure the most crowded layout even when the distribution has no donation config.
        $ui.BtnSupport.Visibility = 'Visible'
        $navHeaders = @($ui.NavList.Items | Where-Object { -not $_.Tag })
        $navPages = @($ui.NavList.Items | Where-Object { $_.Tag })
        if ('about' -notin $navPages.Tag -or 'results' -notin $navPages.Tag -or 'settings' -notin $navPages.Tag -or $navHeaders.Count -ne 3 -or $navPages[0].Tag -ne 'presets' -or ($navPages.Tag -notcontains 'repair')) {
            throw 'XAML: nav groups or presets/repair missing'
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
        foreach ($step in 1, 2, 3) {
            & $wizTest.RenderStep $wizTest.Window $step
            if ($step -eq 1 -and $wizTest.Window.Tag.BodyHost.Children.Count -ne 3) { throw 'Wizard languages' }
            if ($step -eq 2 -and $wizTest.Window.Tag.BodyHost.Children[0].Child -isnot [Windows.Controls.TextBlock]) {
                throw 'XAML: duplicate auto-suggest line in Wizard step 2'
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
    }
    $script:TwSettings.language = $previousLanguage
    $script:TwVolumes = @()
    Update-TwMoveNavigation
    $entry = $ui.NavList.Items | Where-Object { $_.Tag -eq 'move' }
    if ($entry.IsEnabled -or -not $entry.ToolTip) { throw 'XAML: missing target drive' }
    $win.Close()
    (Get-TwText 'cli.summary') -f $script:TwCatalog.Count, @($script:TwCatalog | Where-Object { $_.Rec }).Count, $script:TwCleanup.Count, $script:TwMoves.Count
    "WPF: $($ui.NavList.Items.Count) + 1 (ru, en, kk)"
    'SelfTest: OK'
    exit 0
}

function Invoke-TwRecommendedPrompt([string]$Category) {
    $rec = @($script:TwCatalog | Where-Object {
        $_.Rec -and (-not $Category -or $_.Cat -eq $Category) -and (Get-TwItemState $_.Id) -in 'Off', 'Partial'
    })
    if (-not $rec.Count) { [void](Show-TwMessage (Get-TwText 'rec.done')); return }
    $msg = ((Get-TwText 'ask.batch') -f $rec.Count) + [Environment]::NewLine + ($rec.Name -join ' · ')
    if ((Show-TwMessage $msg 'YesNo' 'Question') -ne 'Yes') { return }
    Start-TwPreview @{ Kind = 'Recommended'; Ids = @($rec.Id); Batch = $true }
}

function Set-TwLanguage([ValidateSet('ru','en','kk')][string]$Code) {
    $old = $script:TwSettings.language
    if ($old -eq $Code) { return }
    $script:TwSettings.language = $Code
    try { Save-TwSettings } catch {
        $script:TwSettings.language = $old
        [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
        return
    }
    # Reload the display objects in script scope. The next worker receives the same settings.
    . (Join-Path $AppDir 'Cleanup.ps1')
    . (Join-Path $AppDir 'Mover.ps1')
    . (Join-Path $AppDir 'Repair.ps1')
    $script:State = $null
    Set-TwInterfaceLanguage
    Show-TwPage $script:Page
    Update-TwState
}

function Connect-TwControls {
    $ui.BtnSupport.Add_Click({ Show-TwSupport })
    $ui.LanguageButton.Add_Click({
        $menu = [Windows.Controls.ContextMenu]::new()
        $menu.PlacementTarget = $ui.LanguageButton
        $menu.Placement = 'Bottom'
        foreach ($pair in $script:LanguageOptions) {
            $option = [Windows.Controls.MenuItem]::new()
            $option.Header = Get-TwText $pair[1]
            $option.Tag = $pair[0]
            $option.IsChecked = $pair[0] -eq $script:TwSettings.language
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

    # ------------------------------------------------------------ верхние кнопки
    $ui.DriftRestore.Add_Click({
        if ($script:State.Drift.Count) { Start-TwPreview @{ Kind = 'Drift'; Ids = @($script:State.Drift); Batch = $true } }
    })
    $ui.BtnRefresh.Add_Click({ Update-TwState })
    $ui.BtnApplyRec.Add_Click({ Invoke-TwRecommendedPrompt '' })
    $ui.BtnRevertAll.Add_Click({
        $question = if ($script:TwSystemInfo.Os -eq 'Win10') { Get-TwText 'ask.revert10' } else { Get-TwText 'ask.revert' }
        if ((Show-TwMessage $question 'YesNo' 'Warning') -ne 'Yes') { return }
        Start-TwPreview @{ Kind = 'RevertAll'; Batch = $true }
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
            $ui.Progress.IsIndeterminate = $false; $ui.Progress.Value = [int]$parts[1]; $ui.StatusText.Text = "⏳ $($parts[2])"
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
$win.Add_Closing({ param($s, $e)
    if ($script:Job) { $e.Cancel = $true; [void](Show-TwMessage (Get-TwText 'tools.closing')) }
})
if (-not $script:IsAdmin) { $ui.Banner.Visibility = 'Visible' }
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
