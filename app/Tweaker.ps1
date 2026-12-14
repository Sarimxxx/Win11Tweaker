#requires -Version 5.1
<#
    Win11 Tweaker. Without arguments opens WPF.
    Read only: -SelfTest [-MeasureStartup] or -Status [-Json].
    Changes: -RestorePoint -Backup -Apply Recommended -Revert All
             -Cleanup id,id -Move id,id -Oosu
    Overrides for this invocation: -Language ru|en -TargetDrive X -Log <path>
#>
param(
    [switch]$MeasureStartup, [switch]$Status, [switch]$Json, [switch]$SelfTest, [switch]$RestorePoint, [switch]$Backup, [switch]$Oosu,
    [string]$Apply, [string]$Revert, [string]$Cleanup, [string]$Move, [string]$Log,
    [ValidateSet('ru', 'en')][string]$Language, [ValidatePattern('^[a-zA-Z]:?$')][string]$TargetDrive
)

$script:StartupWatch = [Diagnostics.Stopwatch]::StartNew()
$ErrorActionPreference = 'Continue'
$AppDir = $PSScriptRoot
$changes = [bool]($Apply -or $Revert -or $Cleanup -or $Move -or $Oosu -or $RestorePoint -or $Backup)
$readOnly = [bool]($Status -or $SelfTest -or $Json -or $MeasureStartup)
$startGui = -not $args.Count -and -not $changes -and
    ((-not $readOnly) -or ($MeasureStartup -and $SelfTest -and -not $Status -and -not $Json))

# Paint the actual main window before loading any catalogs, translations or discovery code.
if ($startGui) {
    $null = [Reflection.Assembly]::Load('PresentationFramework, Version=4.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35')
    $win = [Windows.Window]::new()
    $win.Width = 1240; $win.Height = 800; $win.WindowStartupLocation = 'CenterScreen'
    $win.Background = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(14, 16, 20))
    if ($MeasureStartup) {
        $win.IsEnabled = $false; $win.Opacity = 0; $win.ShowActivated = $false; $win.ShowInTaskbar = $false
    }
    $mark = [Windows.Shapes.Path]::new()
    $mark.HorizontalAlignment = 'Center'; $mark.VerticalAlignment = 'Center'
    $mark.Fill = [Windows.Media.Brushes]::CornflowerBlue
    $mark.Data = [Windows.Media.Geometry]::Parse('F1 M0,4 H48 V7 H0 Z M0,20 H48 V23 H0 Z M0,36 H48 V39 H0 Z M9,0 H16 V11 H9 Z M32,16 H39 V27 H32 Z M19,32 H26 V43 H19 Z')
    $win.Content = $mark
    # Return to this script scope after the first frame. Jobs and handlers must outlive that event.
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $win.Add_Closed({ $script:WindowClosed = $true; $frame.Continue = $false })
    $win.Add_ContentRendered({
        if ($null -eq $script:RenderedMs) {
            $script:RenderedMs = $script:StartupWatch.ElapsedMilliseconds
            $frame.Continue = $false
        }
    })
    $win.Show()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
    if ($script:WindowClosed) { return }
}
try { . (Join-Path $AppDir 'Core.ps1') } catch {
    if ($startGui) { $win.Close() }
    Write-Error ("Core.ps1: {0} [{1}]" -f $_.Exception.Message, $ExecutionContext.SessionState.LanguageMode)
    exit 1
}
$script:IsAdmin = Test-TwAdmin
try {
    Initialize-TwSettings -DeferVolumes:($startGui -and -not $TargetDrive) -Writable:(-not $args.Count -and -not $readOnly -and (-not $changes -or $script:IsAdmin))
    if ($Language) { $script:TwSettings.language = $Language.ToLowerInvariant() }
    if ($startGui) { $win.Title = Get-TwText 'window.title' }
    if ($args.Count) { throw ((Get-TwText 'cli.unknown') -f ($args -join ', ')) }
    if ($TargetDrive) {
        $selected = $TargetDrive.Substring(0, 1).ToUpperInvariant() + ':'
        if ($selected -notin @($script:TwVolumes | ForEach-Object { $_.DeviceID })) { throw ((Get-TwText 'cli.drive') -f $selected) }
        $script:TwSettings.targetDrive = $selected
    }
    # The GUI consumes display data from the validated worker catalog.
    if (-not $startGui) {
        . (Join-Path $AppDir 'Catalog.ps1')
        $issues = @(Test-TwCatalog $script:TwCatalog)
        if ($issues.Count) { throw ($issues -join [Environment]::NewLine) }
    }
    . (Join-Path $AppDir 'Cleanup.ps1')
    . (Join-Path $AppDir 'Mover.ps1')
} catch {
    if ($startGui) { $win.Close() }
    if (-not ($readOnly -or $changes -or $args.Count)) {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Win11 Tweaker', 'OK', 'Error')
    } else { Write-Error ("{0} [{1}]" -f $_.Exception.Message, $_.ScriptStackTrace) }
    exit 1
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

if ($readOnly) {
    if (($MeasureStartup -and (-not $SelfTest -or $Status)) -or $changes -or ($Json -and -not $Status) -or ($Json -and $SelfTest)) { Write-Error (Get-TwText 'cli.readonly'); exit 2 }
    if ($Status) { Show-TwStatus }
    if (-not $SelfTest) { exit 0 }
    # The timing test additionally runs the read-only status worker in an invisible, disabled window.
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
        $undoItems = @()
        if ($Apply) {
            $ids = @(Resolve-TwIds $Apply $script:TwCatalog)
            $applyItems = @($script:TwCatalog | Where-Object { $ids -contains $_.Id })
            $manual = @($applyItems | Where-Object { $_.ConfirmOnly -or $_.Appx })
            if ($manual.Count) { throw ((Get-TwText 'cli.manual') -f ($manual.Id -join ', ')) }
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
        if ($Apply -eq 'Recommended' -or $Revert -eq 'All' -or ($applyItems.Count + $undoItems.Count) -gt 1 -or
            $Oosu -or $moveIds.Count -gt 1 -or $cleanIds.Count -gt 1) {
            Protect-TwBatch $script:TwCatalog -RestoreDone:$RestorePoint -BackupDone:$Backup
        }
        if ($Oosu -and -not (Invoke-TwOosu)) { $code = 1 }
        if ($Apply) {
            $result = if ($Apply -eq 'Recommended') { Invoke-TwRecommended $script:TwCatalog }
                      else { Invoke-TwTweakList $applyItems $true }
            if ($result.Failed) { $code = 1 }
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
try {
$script:GuiLog    = Join-Path $script:TwLogDir ('gui-' + (Get-Date -Format 'yyyy-MM-dd') + '.log')
$script:Queue     = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
if (-not $SelfTest) { Set-TwLog -File $script:GuiLog -Queue $script:Queue }
$script:Job       = $null
$script:State     = $null
$script:Page      = 'overview'
$script:CleanSize = @{}
$script:MoveSize  = @{}
$script:CleanSel  = @{}; foreach ($c in $script:TwCleanup) { $script:CleanSel[$c.Id] = [bool]$c.Rec }
$script:MoveSel   = @{}

# ------------------------------------------------------------ помощники UI
function Get-TwBrush([string]$Hex) { $script:Bc.ConvertFromString($Hex) }
function New-TwThickness([double]$L, [double]$T, [double]$R, [double]$B) { [Windows.Thickness]::new($L, $T, $R, $B) }

function New-TwTextBlock([string]$Text, [double]$Size = 13, [string]$Color = '#E7E9EE', [string]$Weight = 'Normal', [switch]$NoWrap) {
    $t = [Windows.Controls.TextBlock]::new()
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-TwBrush $Color
    $t.FontWeight = [Windows.FontWeights]::$Weight
    if ($NoWrap) { $t.TextTrimming = 'CharacterEllipsis' } else { $t.TextWrapping = 'Wrap' }
    return $t
}
function New-TwCard([string]$Bg = '#161A21') {
    $b = New-Object Windows.Controls.Border
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = New-Object Windows.CornerRadius(10)
    $b.Padding = New-TwThickness 16 12 16 12; $b.Margin = New-TwThickness 0 0 0 8
    $b.BorderBrush = Get-TwBrush '#1F2430'; $b.BorderThickness = New-TwThickness 1 1 1 1
    return $b
}
function New-TwBadge([string]$Text, [string]$Bg, [string]$Fg) {
    $b = New-Object Windows.Controls.Border
    $b.Background = Get-TwBrush $Bg; $b.CornerRadius = New-Object Windows.CornerRadius(5)
    $b.Padding = New-TwThickness 7 2 7 2; $b.Margin = New-TwThickness 6 0 0 0; $b.VerticalAlignment = 'Center'
    $b.Child = New-TwTextBlock $Text 10.5 $Fg 'SemiBold' -NoWrap
    return $b
}
function New-TwButton([string]$Text, [string]$Style = 'Btn') {
    $b = New-Object Windows.Controls.Button
    $b.Content = $Text; $b.Style = $win.FindResource($Style)
    return $b
}
function New-TwRow([object[]]$Children) {
    $p = New-Object Windows.Controls.WrapPanel
    $p.Orientation = 'Horizontal'; $p.Margin = New-TwThickness 0 4 0 12
    foreach ($c in $Children) { [void]$p.Children.Add($c) }
    return $p
}
function New-TwGrid3 {
    $g = New-Object Windows.Controls.Grid
    foreach ($w in @([Windows.GridLength]::Auto, (New-Object Windows.GridLength(1, 'Star')), [Windows.GridLength]::Auto)) {
        $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w; [void]$g.ColumnDefinitions.Add($cd)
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
function Set-TwBusy([bool]$Busy, [string]$Text = '') {
    $ui.LanguageButton.IsEnabled = -not $Busy
    $ui.BtnRefresh.IsEnabled = -not $Busy
    $ui.BtnApplyRec.IsEnabled = (-not $Busy) -and $script:IsAdmin -and [bool]$script:State
    $ui.BtnRevertAll.IsEnabled = (-not $Busy) -and $script:IsAdmin -and [bool]$script:State
    $ui.ContentHost.IsEnabled = (-not $Busy) -and [bool]$script:State
    if ($Busy) { $ui.StatusText.Text = "⏳ $Text…"; $ui.Progress.IsIndeterminate = $true }
    else { $ui.StatusText.Text = (Get-TwText 'ready'); $ui.Progress.IsIndeterminate = $false; $ui.Progress.Value = 0 }
}

function Start-TwJob([string]$Title, [string]$Code, [hashtable]$Vars = @{}, [scriptblock]$OnDone = $null) {
    if ($script:Job) { [void](Show-TwMessage (Get-TwText 'tools.wait')); return }
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('TwQueue', $script:Queue)
    $rs.SessionStateProxy.SetVariable('TwSessionSettings', $script:TwSettings)
    $rs.SessionStateProxy.SetVariable('TwSessionRoot', $script:TwDataRoot)
    $rs.SessionStateProxy.SetVariable('TwAppDir', $AppDir)
    if (-not $SelfTest) { $rs.SessionStateProxy.SetVariable('TwLogPath', $script:GuiLog) }
    $rs.SessionStateProxy.SetVariable('TwSystemInfo', $script:TwSystemInfo)
    foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $boot = @'
. (Join-Path $TwAppDir 'Core.ps1')
$script:TwSettings = $TwSessionSettings
Set-TwDataPaths $TwSessionRoot
. (Join-Path $TwAppDir 'Catalog.ps1')
. (Join-Path $TwAppDir 'Cleanup.ps1')
. (Join-Path $TwAppDir 'Mover.ps1')
Set-TwLog -File $TwLogPath -Queue $TwQueue
$issues = @(Test-TwCatalog $script:TwCatalog)
if ($issues.Count) { throw ($issues -join ', ') }
'@
    $boot += [Environment]::NewLine
    $null = $ps.AddScript($boot + $Code, $false)
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); OnDone = $OnDone; Title = $Title }
    if ($ui) { Set-TwBusy $true $Title }
}

$script:StatusCode = @'
$tw = @{}
# Load Appx and task providers concurrently with the read-only protection checks.
$reader = [powershell]::Create()
try {
    $null = $reader.AddScript({
        param($directory)
        . (Join-Path $directory 'Core.ps1')
        $null = Get-TwAppxNames
        $null = Get-TwTaskMap
        $script:TwCache
    }).AddArgument($TwAppDir)
    $pending = $reader.BeginInvoke()
    Initialize-TwStateCache
    $volumes = @(Get-TwTargetVolumes)
    foreach ($item in $script:TwCatalog) {
        if ($item.EnableOnly) { $tw[$item.Id] = Get-TwTweakState $item }
    }
    $inventory = $reader.EndInvoke($pending)[0]
    foreach ($key in 'Appx', 'Packages', 'Tasks', 'RootTasks') {
        if ($inventory -and $inventory.ContainsKey($key)) { $script:TwCache[$key] = $inventory[$key] }
    }
} finally { $reader.Dispose() }
$target = Get-TwTargetDrive $volumes $script:TwSettings.targetDrive
# Do not mutate the UI session from this runspace.
$script:TwSettings = [ordered]@{ language = $TwSessionSettings.language; targetDrive = $target; logDir = $TwSessionSettings.logDir }
foreach ($t in $script:TwCatalog) {
    if (-not $tw.ContainsKey($t.Id)) { $tw[$t.Id] = Get-TwTweakState $t }
}
$mv = @{}; foreach ($m in $script:TwMoves) { $mv[$m.Id] = Get-TwMoveState $m }
$vol = [IO.DriveInfo]::new($env:SystemDrive)
# Do not send script blocks tied to the worker runspace back to WPF.
$display = foreach ($item in $script:TwCatalog) {
    [pscustomobject]@{
        Id = $item.Id; Cat = $item.Cat; Name = $item.Name; Desc = $item.Desc; Why = $item.Why; Tags = $item.Tags
        Rec = $item.Rec; Risk = $item.Risk; Reboot = $item.Reboot; EnableOnly = $item.EnableOnly; Appx = $item.Appx
    }
}
[pscustomobject]@{
    Catalog = $display; Categories = $script:TwCategories
    Tweaks = $tw; Moves = $mv; Guard = @(Get-TwGuardStatus); Startup = @(Get-TwStartupItems)
    FreeSystem = $vol.AvailableFreeSpace; SizeSystem = $vol.TotalSize
    Volumes = $volumes; Target = $target; Sys = Get-TwSystemInfo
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

function Update-TwState {
    Start-TwJob (Get-TwText 'tools.loading') $script:StatusCode @{} {
        param($r)
        if (-not $r -or -not $r.Sys) {
            if ($MeasureStartup) { $win.Close() }
            return
        }
        $script:TwCatalog = $r.Catalog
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
        Set-TwBusy $false
        Show-TwPage $script:Page
        if ($script:StartupWatch.IsRunning) {
            $script:StartupWatch.Stop()
            Write-TwLog ((Get-TwText 'tools.stateTime') -f $script:StartupWatch.ElapsedMilliseconds)
            if ($MeasureStartup) { $win.Close() }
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
function New-TwTweakRow($t) {
    $state = Get-TwItemState $t.Id
    $card = New-TwCard; $g = New-TwGrid3
    $card.ToolTip = $t.Why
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
    $desc = New-TwTextBlock $t.Desc 12 '#8A93A5'; $desc.Margin = New-TwThickness 0 3 0 0
    [void]$txt.Children.Add($name); [void]$txt.Children.Add($desc)
    [Windows.Controls.Grid]::SetColumn($txt, 1); [void]$g.Children.Add($txt)

    $right = [Windows.Controls.StackPanel]::new(); $right.Orientation = 'Horizontal'; $right.Margin = New-TwThickness 12 0 0 0; $right.VerticalAlignment = 'Center'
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
    $st.Margin = New-TwThickness 12 0 0 0; $st.Width = 100; $st.TextAlignment = 'Right'; $st.VerticalAlignment = 'Center'
    [void]$right.Children.Add($st)
    [Windows.Controls.Grid]::SetColumn($right, 2); [void]$g.Children.Add($right)
    $card.Child = $g
    return $card
}

function Invoke-TwToggle($cb) {
    $t = $script:TwCatalog | Where-Object { $_.Id -eq $cb.Tag } | Select-Object -First 1
    $enable = ($cb.IsChecked -eq $true)
    $ask = $null
    if ($t.Appx -and $enable) {
        $ask = (Get-TwText 'ask.remove') + [Environment]::NewLine + ($t.Appx -join [Environment]::NewLine)
    } elseif ($t.Risk -in 'Caution', 'Security' -and $enable) {
        $ask = ((Get-TwText 'ask.apply') -f $t.Name) + [Environment]::NewLine + $t.Desc
    }
    if ($ask -and (Show-TwMessage $ask 'YesNo' 'Warning') -ne 'Yes') { Show-TwPage $script:Page; return }
    Start-TwJob $t.Name '$t = $script:TwCatalog | Where-Object { $_.Id -eq $TwId } | Select-Object -First 1; if ($t.Appx) { Protect-TwBatch $script:TwCatalog }; $null = Invoke-TwTweakList @($t) $TwEnable' @{ TwId = $t.Id; TwEnable = $enable } { Update-TwState }
}

function Show-TwCategory([string]$Key) {
    $items = @($script:TwCatalog | Where-Object { $_.Cat -eq $Key })
    $ui.PageTitle.Text = $script:TwCategories[$Key]
    $on = if ($script:State) { @($items | Where-Object { (Get-TwItemState $_.Id) -eq 'On' }).Count } else { '…' }
    $ui.PageHint.Text = (Get-TwText 'section.hint') -f $on, $items.Count
    if ($script:IsAdmin) {
        $b = New-TwButton (Get-TwText 'section.apply') 'Btn'; $b.Margin = New-TwThickness 0 0 0 0; $b.Tag = $Key
        $b.Add_Click({ param($s, $e) Invoke-TwRecommendedPrompt $s.Tag })
        Add-TwContent (New-TwRow @($b))
    }
    foreach ($t in $items) { Add-TwContent (New-TwTweakRow $t) }
}

function Show-TwSearch {
    $q = $ui.SearchBox.Text.Trim()
    $ui.PageTitle.Text = (Get-TwText 'section.search') -f $q
    $hits = @($script:TwCatalog | Where-Object {
        $text = @($_.Name, $_.Desc, $_.Id, $_.Why, ($_.Tags -join ' ')) -join ' '
        $text.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0
    })
    $ui.PageHint.Text = (Get-TwText 'section.found') -f $hits.Count
    foreach ($grp in ($hits | Group-Object { $_.Cat })) {
        Add-TwHeader ($script:TwCategories[$grp.Name].ToUpper())
        foreach ($t in $grp.Group) { Add-TwContent (New-TwTweakRow $t) }
    }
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
    [void]$sp.Children.Add((New-TwTextBlock ((Get-TwText 'overview.recs') -f $done, $rec.Count) 20 'White' 'SemiBold'))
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
    $dirs = @(Get-ChildItem -LiteralPath $script:TwBackupDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    if (-not $dirs.Count) { Add-TwContent (New-TwTextBlock (Get-TwText 'backup.empty') 13 '#8A93A5') }
    foreach ($d in $dirs | Select-Object -First 12) {
        $c = New-TwCard; $c.Padding = New-TwThickness 16 8 16 8
        $n = @(Get-ChildItem -LiteralPath $d.FullName -Filter *.reg -ErrorAction SilentlyContinue).Count
        $c.Child = New-TwTextBlock ((Get-TwText 'backup.entry') -f $d.Name, $n) 13
        Add-TwContent $c
    }
    $c = New-TwCard '#12161D'
    $c.Child = New-TwTextBlock (Get-TwText 'backup.note') 12.5 '#8A93A5'
    Add-TwContent $c
}

function Show-TwPage([string]$Key) {
    $script:Page = $Key
    $ui.ContentHost.Children.Clear()
    if (-not $script:State -and $Key -ne 'overview') {
        $ui.PageTitle.Text = Get-TwText 'tools.loading'
        $ui.PageHint.Text = ''
        return
    }
    try {
        switch ($Key) {
            'overview' { Show-TwOverview } 'startup' { Show-TwStartup } 'cleanup' { Show-TwCleanup } 'move' { Show-TwMove }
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
    $ui.LanguageButton.Content = if ($script:TwSettings.language -eq 'ru') { 'EN' } else { 'RU' }
    $ui.LanguageButton.ToolTip = Get-TwText 'tools.lang'
    $ui.SearchHint.Text = Get-TwText 'tools.search'
    $ui.BtnRefresh.Content = Get-TwText 'tools.refresh'
    $ui.BtnRevertAll.Content = Get-TwText 'tools.revert'
    $ui.BtnApplyRec.Content = Get-TwText 'tools.apply'
    $ui.LogTitle.Text = Get-TwText 'tools.log'
    $ui.DiskLabel.Text = (Get-TwText 'tools.disk') -f $env:SystemDrive
    $ui.BannerText.Text = Get-TwText 'tools.readonly'
    $mode = if ($script:IsAdmin) { Get-TwText 'tools.admin' } else { Get-TwText 'tools.viewer' }
    $ui.SubTitle.Text = 'v1.0.0 · ' + $mode
    $ui.NavList.Items.Clear()
    $iconFont = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
    $navDef = @(
        @('overview', [char]0xE80F, (Get-TwText 'nav.overview')), @('security', [char]0xEA18, (Get-TwText 'cat.security')), @('performance', [char]0xE945, (Get-TwText 'cat.performance')),
        @('games', [char]0xE7FC, (Get-TwText 'cat.games')), @('privacy', [char]0xE72E, (Get-TwText 'cat.privacy')), @('interface', [char]0xE771, (Get-TwText 'cat.interface')),
        @('explorer', [char]0xE8B7, (Get-TwText 'cat.explorer')), @('services', [char]0xE912, (Get-TwText 'cat.services')), @('tasks', [char]0xE823, (Get-TwText 'cat.tasks')),
        @('apps', [char]0xE71D, (Get-TwText 'cat.apps')), @('startup', [char]0xE7E8, (Get-TwText 'nav.startup')), @('cleanup', [char]0xE74D, (Get-TwText 'nav.cleanup')),
        @('move', [char]0xE8AB, (Get-TwText 'nav.move')), @('oosu', [char]0xE8D7, (Get-TwText 'nav.oosu')), @('backup', [char]0xE777, (Get-TwText 'nav.backup'))
    )
    foreach ($n in $navDef) {
        $item = [Windows.Controls.ListBoxItem]::new(); $item.Tag = $n[0]
        $sp = [Windows.Controls.StackPanel]::new(); $sp.Orientation = 'Horizontal'
        $ic = [Windows.Controls.TextBlock]::new(); $ic.Text = [string]$n[1]; $ic.FontFamily = $iconFont
        $ic.FontSize = 15; $ic.Width = 28; $ic.VerticalAlignment = 'Center'
        $lb = [Windows.Controls.TextBlock]::new(); $lb.Text = $n[2]; $lb.VerticalAlignment = 'Center'; $lb.FontSize = 13.5
        [void]$sp.Children.Add($ic); [void]$sp.Children.Add($lb); $item.Content = $sp
        [void]$ui.NavList.Items.Add($item)
    }
    Update-TwMoveNavigation
    foreach ($item in $ui.NavList.Items) {
        if ($item.Tag -eq $script:Page) { $ui.NavList.SelectedItem = $item; break }
    }
    Set-TwBusy $false
}

if ($startGui) {
    Write-TwLog ((Get-TwText 'tools.renderTime') -f $script:RenderedMs)
    Update-TwState
} else {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $win = [Windows.Window]::new()
}
$xaml = Get-Content -LiteralPath (Join-Path $AppDir 'UI.xaml') -Raw -Encoding UTF8
$win.Resources = [Windows.Markup.XamlReader]::Parse($xaml)
$win.Style = $win.FindResource('MainWindow')

function Initialize-TwLayout {
    $win.Content = $win.FindResource('Workspace').LoadContent()
    $script:Bc = New-Object Windows.Media.BrushConverter
    $script:ui = @{}
    foreach ($n in 'LanguageButton', 'DiskLabel', 'LogTitle', 'SubTitle', 'DiskText', 'DiskBar', 'NavList', 'PageTitle', 'PageHint', 'SearchHint', 'SearchBox', 'BtnRefresh',
                   'BtnRevertAll', 'BtnApplyRec', 'Banner', 'BannerText', 'ContentScroll', 'ContentHost', 'StatusText', 'Progress', 'LogBox') {
        $ui[$n] = $win.Content.FindName($n)
        if (-not $ui[$n]) { throw "XAML: $n" }
    }
}

if ($SelfTest -and -not $MeasureStartup) {
    Initialize-TwLayout
    Test-TwLanguage
    if (-not (Test-TwOosuProfile)) { throw (Get-TwText 'oosu.invalid') }
    if (-not (Get-TwOosuExe)) { (Get-TwText 'oosu.missing') -f $script:TwOosuSite }
    $previousLanguage = $script:TwSettings.language
    $script:State = @{ Tweaks = @{}; Moves = @{}; Guard = @(); Startup = @(); FreeSystem = 0; SizeSystem = 0
        Sys = @{ Os = 'Win10'; Build = 19045; UBR = 0; Edition = 'Pro'; DisplayVersion = '22H2'; Architecture = 'x64'
                 Language = 'en-US'; DeviceType = 'Laptop'; SystemDisk = 'SSD'; RamGB = 16; HybridGpu = $true } }
    foreach ($locale in 'ru', 'en') {
        $script:TwSettings.language = $locale
        . (Join-Path $AppDir 'Catalog.ps1')
        . (Join-Path $AppDir 'Cleanup.ps1')
        . (Join-Path $AppDir 'Mover.ps1')
        foreach ($t in $script:TwCatalog) { $script:State.Tweaks[$t.Id] = 'Off' }
        foreach ($m in $script:TwMoves) { $script:State.Moves[$m.Id] = 'Absent' }
        Set-TwInterfaceLanguage
        foreach ($item in $ui.NavList.Items) {
            Show-TwPage $item.Tag
            if ($item.Tag -eq 'overview') {
                $lines = $ui.ContentHost.Children[2].Child.Children.Text -join ' '
                if (-not $lines.Contains((Get-TwText 'overview.win10')) -or $lines -notmatch '19045') { throw 'XAML: OS' }
            }
            if (-not $ui.PageTitle.Text) { throw "XAML: $($item.Tag)" }
        }
        $ui.SearchBox.Text = 'sec.fileext'
        Show-TwPage 'search'
        if (-not $ui.ContentHost.Children.Count) { throw 'XAML: search' }
        $ui.SearchBox.Text = ''
    }
    $script:TwSettings.language = $previousLanguage
    $script:TwVolumes = @()
    Update-TwMoveNavigation
    $entry = $ui.NavList.Items | Where-Object { $_.Tag -eq 'move' }
    if ($entry.IsEnabled -or -not $entry.ToolTip) { throw 'XAML: missing target drive' }
    $win.Close()
    (Get-TwText 'cli.summary') -f $script:TwCatalog.Count, @($script:TwCatalog | Where-Object { $_.Rec }).Count, $script:TwCleanup.Count, $script:TwMoves.Count
    "WPF: $($ui.NavList.Items.Count) + 1 (ru, en)"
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
    Start-TwJob (Get-TwText 'tools.apply') 'Protect-TwBatch $script:TwCatalog; $null = Invoke-TwRecommended @($script:TwCatalog | Where-Object { $TwIds -contains $_.Id })' @{ TwIds = @($rec.Id) } { Update-TwState }
}

function Connect-TwControls {
    $ui.LanguageButton.Add_Click({
        $old = $script:TwSettings.language
        $script:TwSettings.language = if ($old -eq 'ru') { 'en' } else { 'ru' }
        try { Save-TwSettings } catch {
            $script:TwSettings.language = $old
            [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
            return
        }
        # Reload the display objects in script scope. The next worker receives the same settings.
        . (Join-Path $AppDir 'Cleanup.ps1')
        . (Join-Path $AppDir 'Mover.ps1')
        $script:State = $null
        Set-TwInterfaceLanguage
        Show-TwPage $script:Page
        Update-TwState
    })
    $ui.NavList.Add_SelectionChanged({
        $sel = $ui.NavList.SelectedItem
        if ($sel) { if ($ui.SearchBox.Text) { $ui.SearchBox.Text = '' }; Show-TwPage ([string]$sel.Tag) }
    })
    $ui.SearchBox.Add_TextChanged({
        $q = $ui.SearchBox.Text
        $ui.SearchHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
        if ($q.Trim().Length -ge 2) { Show-TwPage 'search' }
        elseif ($script:Page -eq 'search') { $sel = $ui.NavList.SelectedItem; Show-TwPage $(if ($sel) { [string]$sel.Tag } else { 'overview' }) }
    })

    # ------------------------------------------------------------ верхние кнопки
    $ui.BtnRefresh.Add_Click({ Update-TwState })
    $ui.BtnApplyRec.Add_Click({ Invoke-TwRecommendedPrompt '' })
    $ui.BtnRevertAll.Add_Click({
        $question = if ($script:TwSystemInfo.Os -eq 'Win10') { Get-TwText 'ask.revert10' } else { Get-TwText 'ask.revert' }
        if ((Show-TwMessage $question 'YesNo' 'Warning') -ne 'Yes') { return }
        Start-TwJob (Get-TwText 'tools.revert') 'Protect-TwBatch $script:TwCatalog; $null = Invoke-TwRevertAll $script:TwCatalog' @{} { Update-TwState }
    })
}

# ------------------------------------------------------------ таймер: лог и задания
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(50)
$timer.Add_Tick({
    if ($MeasureStartup -and $script:StartupWatch.Elapsed.TotalSeconds -gt 60) {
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
        Set-TwBusy $false
        if ($j.OnDone) { try { & $j.OnDone $res } catch { Write-TwLog "UI: $($_.Exception.Message)" 'ERR' } }
    }
})

$win.Dispatcher.Add_UnhandledException({ param($s, $e) Write-TwLog "UI: $($e.Exception.Message)" 'ERR'; $e.Handled = $true })
$win.Add_Closing({ param($s, $e)
    if ($script:Job) { $e.Cancel = $true; [void](Show-TwMessage (Get-TwText 'tools.closing')) }
})
Initialize-TwLayout
Connect-TwControls
if (-not $script:IsAdmin) { $ui.Banner.Visibility = 'Visible' }
Set-TwInterfaceLanguage
Write-TwLog ((Get-TwText 'tools.start') -f $(if ($script:IsAdmin) { Get-TwText 'tools.admin' } else { Get-TwText 'tools.viewer' }))
Set-TwBusy $true (Get-TwText 'tools.loading')
$win.UpdateLayout()
$script:LayoutMs = $script:StartupWatch.ElapsedMilliseconds
Write-TwLog ((Get-TwText 'tools.layoutTime') -f $script:LayoutMs)
$timer.Start()
if (-not $script:WindowClosed) {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}
$timer.Stop()
if ($MeasureStartup) {
    if (-not $script:State -or $script:StartupWatch.IsRunning -or $script:State.Tweaks.Count -ne $script:TwCatalog.Count) { throw 'Startup test failed' }
    "ContentRendered $script:RenderedMs ms"
    "Layout $script:LayoutMs ms"
    "FullState $($script:StartupWatch.ElapsedMilliseconds) ms ($($script:State.Tweaks.Count) tweaks, $($script:State.Guard.Count) guard)"
    exit 0
}
}
catch {
    if ($script:Job) {
        $script:Job.PS.Dispose()
        $script:Job.RS.Dispose()
        $script:Job = $null
    }
    if ($win -and -not $script:WindowClosed) { $win.Close() }
    if ($SelfTest) {
        Write-Error ("{0} · {1} [{2}]" -f (Get-TwText 'cli.error'), $_.Exception.Message, $_.ScriptStackTrace) -ErrorAction Continue
        exit 1
    }
    $msg = (Get-TwText 'tools.startError') + [Environment]::NewLine + $_.Exception.Message + [Environment]::NewLine + $_.ScriptStackTrace
    try { Add-Content -LiteralPath (Join-Path $script:TwLogDir 'crash.log') -Value $msg -Encoding UTF8 } catch {}
    try { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($msg, 'Win11 Tweaker', 'OK', 'Error') } catch { Write-Host $msg -ForegroundColor Red }
    exit 1
}
