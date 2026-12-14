#requires -Version 5.1
function Get-TwWheelScrollDelta([int]$Delta) {
    return (-1.0 * [double]$Delta * 0.4)
}

function Find-TwScrollViewer([Windows.DependencyObject]$Start) {
    $cur = $Start
    while ($null -ne $cur) {
        if ($cur -is [Windows.Controls.ScrollViewer]) { return $cur }
        $parent = $null
        if ($cur -is [Windows.Media.Visual] -or $cur -is [Windows.Media.Media3D.Visual3D]) {
            $parent = [Windows.Media.VisualTreeHelper]::GetParent($cur)
        }
        if ($null -eq $parent) {
            $parent = [Windows.LogicalTreeHelper]::GetParent($cur)
        }
        $cur = $parent
    }
    return $null
}

function Find-TwParentScrollViewer([Windows.DependencyObject]$Element) {
    if (-not $Element) { return $null }
    $parent = $null
    if ($Element -is [Windows.Media.Visual] -or $Element -is [Windows.Media.Media3D.Visual3D]) {
        $parent = [Windows.Media.VisualTreeHelper]::GetParent($Element)
    }
    if ($null -eq $parent) {
        $parent = [Windows.LogicalTreeHelper]::GetParent($Element)
    }
    return (Find-TwScrollViewer $parent)
}

function Invoke-TwSmoothWheelScroll($ScrollViewer, $EventArgs) {
    if (-not $ScrollViewer -or -not $EventArgs) { return }
    $step = Get-TwWheelScrollDelta ([int]$EventArgs.Delta)
    $maxOffset = [math]::Max(0.0, [double]$ScrollViewer.ScrollableHeight)
    $current = [double]$ScrollViewer.VerticalOffset
    $atTop = ($step -lt 0 -and $current -le 0.5)
    $atBottom = ($step -gt 0 -and $current -ge ($maxOffset - 0.5))
    if ($maxOffset -le 0.0 -or $atTop -or $atBottom) {
        $parent = Find-TwParentScrollViewer $ScrollViewer
        if ($null -ne $parent) {
            Invoke-TwSmoothWheelScroll $parent $EventArgs
            return
        }
        $EventArgs.Handled = $true
        return
    }
    $target = [math]::Max(0.0, [math]::Min($maxOffset, $current + $step))
    $ScrollViewer.ScrollToVerticalOffset($target)
    $EventArgs.Handled = $true
}

function Enable-TwSmoothScroll($ScrollViewer) {
    if (-not $ScrollViewer) { return }
    $ScrollViewer.Add_PreviewMouseWheel({
        param($s, $e)
        if ($e.Handled) { return }
        $orig = $e.OriginalSource -as [Windows.DependencyObject]
        if ($orig) {
            $inner = Find-TwScrollViewer $orig
            if ($inner -and -not [object]::ReferenceEquals($inner, $s)) { return }
        }
        Invoke-TwSmoothWheelScroll $s $e
    })
}

function New-TwTable([object[]]$Rows, $Headers) {
    $table = [Windows.Controls.DataGrid]::new()
    $table.IsReadOnly = $true; $table.AutoGenerateColumns = $false
    $table.CanUserAddRows = $false; $table.CanUserDeleteRows = $false; $table.CanUserReorderColumns = $false
    $table.HeadersVisibility = 'Column'; $table.GridLinesVisibility = 'Horizontal'
    $table.Foreground = Get-TwBrush 'TextPrimary'; $table.Background = Get-TwBrush 'BgChrome'
    $table.RowBackground = Get-TwBrush 'Card'; $table.AlternatingRowBackground = Get-TwBrush 'SurfaceSecondary'
    $table.HorizontalGridLinesBrush = Get-TwBrush 'Line'; $table.BorderThickness = New-TwThickness 1 1 1 1
    $table.BorderBrush = Get-TwBrush 'Line'
    $head = [Windows.Style]::new([Windows.Controls.Primitives.DataGridColumnHeader])
    $head.Setters.Add([Windows.Setter]::new([Windows.Controls.Control]::BackgroundProperty,(Get-TwBrush 'SurfaceSecondary')))
    $head.Setters.Add([Windows.Setter]::new([Windows.Controls.Control]::ForegroundProperty,(Get-TwBrush 'TextPrimary')))
    $head.Setters.Add([Windows.Setter]::new([Windows.Controls.Control]::FontWeightProperty,[Windows.FontWeights]::SemiBold))
    $head.Setters.Add([Windows.Setter]::new([Windows.Controls.Control]::PaddingProperty,(New-TwThickness 8 9 8 9)))
    $table.ColumnHeaderStyle = $head
    $cell = [Windows.Style]::new([Windows.Controls.TextBlock])
    $cell.Setters.Add([Windows.Setter]::new([Windows.Controls.TextBlock]::TextWrappingProperty,[Windows.TextWrapping]::Wrap))
    $cell.Setters.Add([Windows.Setter]::new([Windows.FrameworkElement]::MarginProperty,(New-TwThickness 7 6 7 6)))
    foreach ($name in $Headers.Keys) {
        $col = [Windows.Controls.DataGridTextColumn]::new()
        $col.Header = Get-TwText $Headers[$name]
        $col.Binding = [Windows.Data.Binding]::new($name)
        $weight = if ($name -eq 'Path') { 3.5 } elseif ($name -eq 'Type') { 0.8 } else { 1.25 }
        $col.Width = [Windows.Controls.DataGridLength]::new($weight, 'Star')
        $col.MinWidth = 75; $col.ElementStyle = $cell
        $table.Columns.Add($col)
    }
    $table.ItemsSource = $Rows
    $table.Add_PreviewMouseWheel({
        param($s, $e)
        if ($e.Handled) { return }
        $orig = $e.OriginalSource -as [Windows.DependencyObject]
        $sv = if ($orig) { Find-TwScrollViewer $orig } else { $null }
        if ($sv) { Invoke-TwSmoothWheelScroll $sv $e }
    })
    return $table
}

function New-TwPreviewWindow([object[]]$Rows, [bool]$Batch, [bool]$Manual, [object[]]$Skipped = @()) {
    $dialog = [Windows.Window]::new()
    if ($win.IsVisible) { $dialog.Owner = $win }
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 1060; $dialog.Height = 600; $dialog.MinWidth = 750; $dialog.MinHeight = 380
    $dialog.Title = Get-TwText 'plan.title'; $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $dialog.FontFamily = [Windows.Media.FontFamily]::new('Segoe UI Variable, Segoe UI')
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 16
    $header = [Windows.Controls.StackPanel]::new()
    [void]$header.Children.Add((New-TwTextBlock (Get-TwText 'plan.title') 22 'TextPrimary' 'SemiBold'))
    $hint = if ($Batch) { Get-TwText 'plan.batch' } else { Get-TwText 'plan.warning' }
    [void]$header.Children.Add((New-TwTextBlock $hint 13.5 'TextSecondary'))
    if ($Manual) { [void]$header.Children.Add((New-TwTextBlock (Get-TwText 'plan.manual') 13 'Warning')) }
    $header.Margin = New-TwThickness 0 0 0 16
    [Windows.Controls.DockPanel]::SetDock($header,'Top'); [void]$dock.Children.Add($header)
    $cancel = New-TwButton (Get-TwText 'plan.cancel'); $cancel.IsCancel = $true; $cancel.IsDefault = $true
    $yes = New-TwButton (Get-TwText 'plan.confirm') 'BtnAccent'
    $yes.IsEnabled = $script:IsAdmin -and $Rows.Count -gt 0
    $yes.Add_Click({ param($sender,$e) [Windows.Window]::GetWindow($sender).DialogResult = $true })
    $buttons = New-TwRow @($cancel,$yes); $buttons.HorizontalAlignment = 'Right'; $buttons.Margin = New-TwThickness 0 16 0 0
    [Windows.Controls.DockPanel]::SetDock($buttons,'Bottom'); [void]$dock.Children.Add($buttons)
    if ($Skipped -and $Skipped.Count -gt 0) {
        $skipBox = [Windows.Controls.Border]::new()
        $skipBox.Background = Get-TwBrush 'Card'; $skipBox.BorderBrush = Get-TwBrush 'Line'
        $skipBox.BorderThickness = New-TwThickness 1 1 1 1; $skipBox.CornerRadius = [Windows.CornerRadius]::new(8)
        $skipBox.Padding = New-TwThickness 12 8 12 8; $skipBox.Margin = New-TwThickness 0 12 0 0
        $skipStack = [Windows.Controls.StackPanel]::new()
        [void]$skipStack.Children.Add((New-TwTextBlock ((Get-TwText 'preset.skippedHeader') -f $Skipped.Count) 12 'Muted' 'SemiBold'))
        $skipSv = [Windows.Controls.ScrollViewer]::new(); $skipSv.MaxHeight = 88; $skipSv.VerticalScrollBarVisibility = 'Auto'; $skipSv.Margin = New-TwThickness 0 4 0 0
        Enable-TwSmoothScroll $skipSv
        $skipList = [Windows.Controls.StackPanel]::new()
        $skipLabel = Get-TwText 'preset.skippedAdvanced'
        foreach ($st in $Skipped) {
            $sn = if ($st.Name) { $st.Name } else { [string]$st }
            [void]$skipList.Children.Add((New-TwTextBlock "$sn — $skipLabel" 12 'Muted'))
        }
        $skipSv.Content = $skipList
        [void]$skipStack.Children.Add($skipSv)
        $skipBox.Child = $skipStack
        [Windows.Controls.DockPanel]::SetDock($skipBox,'Bottom'); [void]$dock.Children.Add($skipBox)
    }
    $view = @(foreach ($row in $Rows) {
        [pscustomobject]@{
            Id = $row.Id; Type = $row.Type; Path = $row.Path
            Before = Format-TwPlanValue $row.Before
            After = Format-TwPlanValue $row.After -After
            Reboot = Get-TwText ('plan.' + $row.Reboot)
        }
    })
    $table = New-TwTable $view ([ordered]@{ Id='plan.id'; Type='plan.type'; Path='plan.path'; Before='plan.before'; After='plan.after'; Reboot='plan.restartHeader' })
    [void]$dock.Children.Add($table)
    $dialog.Content = $dock
    return $dialog
}

function Start-TwPreview([hashtable]$Request) {
    if (-not $script:IsAdmin -or $SelfTest) { return }
    $code = @'
$ErrorActionPreference = 'Stop'
$ops = @(Get-TwOperations $TwRequest)
[pscustomobject]@{ Request = $TwRequest; Rows = @(Get-TwPlanRows $ops) }
'@
    Start-TwJob (Get-TwText 'plan.title') $code @{ TwRequest = $Request } {
        param($preview)
        if (-not $preview) { [void](Show-TwMessage (Get-TwText 'plan.failed')); Show-TwPage $script:Page; return }
        if (-not $preview.Rows.Count) { [void](Show-TwMessage (Get-TwText 'plan.empty')); Show-TwPage $script:Page; return }
        $manual = @($script:TwCatalog | Where-Object {
            $_.Id -in $preview.Rows.Id -and ($_.Appx -or $_.ConfirmOnly -or $_.Risk -in 'Caution','Security')
        }).Count -gt 0
        $skipped = if ($preview.Request.ContainsKey('Skipped')) { @($preview.Request.Skipped) } else { @() }
        $dialog = New-TwPreviewWindow $preview.Rows $preview.Request.Batch $manual $skipped
        if ($dialog.ShowDialog() -ne $true) { Show-TwPage $script:Page; return }
        Start-TwJob (Get-TwText 'plan.confirm') 'Invoke-TwConfirmedPlan $TwRequest $TwApproved' @{
            TwRequest = $preview.Request; TwApproved = $preview.Rows
        } {
            param($result)
            if (-not $result.Success) { [void](Show-TwMessage (Get-TwText 'plan.failed')) }
            elseif ($result.Request.Exe) {
                $script:TwSettings.powerThrottleExe = $result.Request.Exe
                try { Save-TwSettings } catch { Write-TwLog ((Get-TwText 'settings.write') -f $_.Exception.Message) 'WARN' }
            } elseif ($result.Request.Kind -in 'Preset','Snapshot') {
                if ($result.Request.ContainsKey('Custom')) {
                    $script:TwSettings.customTweaks = @($result.Request.Custom)
                    Sync-TwCustomTweaks $script:TwCatalog
                }
                $modes = @($result.Request.Modes)
                $primary = if ($modes.Count) { [string]$modes[0] } else { '' }
                Save-TwPresetSettings -Primary $primary -Addons @($modes | Select-Object -Skip 1)
                $script:PresetUiInit = $false
            }
            try { Show-TwSupportReminder $result }
            catch { Write-TwLog (Get-TwText 'support.error') 'WARN' }
            Update-TwState
        }
    }
}

function Update-TwDriftBanner {
    if (-not $script:State.Drift.Count) { $ui.DriftBanner.Visibility = 'Collapsed'; return }
    $key = if ($script:State.Updated) { 'drift.updated' } else { 'drift.changed' }
    $ui.DriftText.Text = (Get-TwText $key) -f $script:State.Drift.Count
    $ui.DriftText.ToolTip = $script:State.Drift -join [Environment]::NewLine
    $ui.DriftBanner.Visibility = 'Visible'
}

function Show-TwProfileDialog([switch]$Export, $Checks) {
    $dialog = if ($Export) { [Microsoft.Win32.SaveFileDialog]::new() } else { [Microsoft.Win32.OpenFileDialog]::new() }
    $dialog.DefaultExt = '.w11t.json'
    $dialog.Filter = (Get-TwText 'profile.filter') + '|*.w11t.json'
    if ($dialog.ShowDialog($win) -ne $true) { return }
    if ($Export) {
        $modes = @($script:SelectedPreset) + @($script:SelectedAddons)
        $picked = @($Checks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
        Start-TwJob (Get-TwText 'profile.export') 'Export-TwProfile $TwPath $TwModes $TwPicked; $true' @{ TwPath=$dialog.FileName; TwModes=$modes; TwPicked=$picked } {
            param($ok)
            if ($ok -eq $true) { [void](Show-TwMessage (Get-TwText 'profile.saved')) }
            else { [void](Show-TwMessage (Get-TwText 'plan.failed')) }
        }
    } else {
        Start-TwJob (Get-TwText 'profile.import') 'Import-TwProfile $TwPath' @{ TwPath=$dialog.FileName } {
            param($profile)
            if (-not $profile.mode) { [void](Show-TwMessage (Get-TwText 'profile.invalid') 'OK' 'Warning'); return }
            if ($profile.mode -eq 'custom') { $script:TwSettings.customTweaks = @($profile.tweaks) }
            $script:SelectedPreset = $profile.mode
            $script:SelectedAddons = @($profile.addons)
            $script:PresetUiInit = $true
            Show-TwPage 'presets'
            Write-TwLog (Get-TwText 'profile.loaded') 'OK'
        }
    }
}

function Update-TwMetricTable($View) {
    . (Join-Path $AppDir 'Metrics.ps1')
    $before = $View.Before.SelectedItem; $after = $View.After.SelectedItem
    $View.Table.ItemsSource = @(Compare-TwMetrics $before $after)
    $View.Export.IsEnabled = $null -ne $before -and $null -ne $after -and $before.CapturedUtc -lt $after.CapturedUtc
}

function Show-TwResults {
    . (Join-Path $AppDir 'Metrics.ps1')
    $ui.PageTitle.Text = Get-TwText 'nav.results'
    $ui.PageHint.Text = Get-TwText 'metrics.hint'
    $capture = New-TwButton (Get-TwText 'metrics.capture') 'BtnAccent'
    $capture.Add_Click({
        Start-TwJob (Get-TwText 'metrics.capture') 'Save-TwMetrics (Get-TwMetrics); $true' @{} {
            param($ok)
            if ($ok -ne $true) { [void](Show-TwMessage (Get-TwText 'plan.failed')) }
            Show-TwPage 'results'
        }
    })
    $export = New-TwButton (Get-TwText 'metrics.export')
    $export.IsEnabled = $false
    Add-TwContent (New-TwRow @($capture, $export))
    $samples = @(Get-TwMetricHistory)
    if ($samples.Count -lt 2) { Add-TwContent (New-TwTextBlock (Get-TwText 'metrics.empty') 13.5 'TextSecondary') }
    $view = @{ Export = $export }
    $selectors = @(foreach ($side in 'Before','After') {
        $pick = [Windows.Controls.ComboBox]::new()
        $pick.ItemsSource = $samples; $pick.DisplayMemberPath = 'CapturedUtc'
        $pick.MinWidth = 212; $pick.Margin = New-TwThickness 8 0 22 0
        $pick.SelectedIndex = if ($side -eq 'Before' -and $samples.Count -gt 1) { 1 }
                              elseif ($samples.Count -and ($side -eq 'Before' -or $samples.Count -gt 1)) { 0 } else { -1 }
        $view[$side] = $pick
        $pick.Tag = $view
        $pick.Add_SelectionChanged({ param($sender,$e) Update-TwMetricTable $sender.Tag })
        New-TwTextBlock (Get-TwText ('metrics.' + $side.ToLowerInvariant())) 13.5 'TextPrimary' 'SemiBold'
        $pick
    })
    $view.Table = New-TwTable @() ([ordered]@{ Metric='metrics.metric'; Before='metrics.before'; After='metrics.after' })
    $view.Table.MinHeight = 230
    $export.Tag = $view
    $export.Add_Click({
        param($sender,$e)
        . (Join-Path $AppDir 'Metrics.ps1')
        $dialog = [Microsoft.Win32.SaveFileDialog]::new(); $dialog.DefaultExt = '.md'
        $dialog.Filter = (Get-TwText 'metrics.filter') + '|*.md'
        if ($dialog.ShowDialog($win) -ne $true) { return }
        try {
            $text = ConvertTo-TwMetricsMarkdown $sender.Tag.Before.SelectedItem $sender.Tag.After.SelectedItem
            [IO.File]::WriteAllText($dialog.FileName, $text, [Text.UTF8Encoding]::new($false))
        } catch { [void](Show-TwMessage $_.Exception.Message) }
    })
    Update-TwMetricTable $view
    Add-TwContent (New-TwRow $selectors)
    Add-TwContent $view.Table
}

function Start-TwMaintenance {
    if ($SelfTest -or $MeasureStartup -or $script:Job) { return }
    $repo = Get-TwReleaseRepo
    $check = $script:TwSettings.checkUpdates -and $repo
    if ($check) {
        $cache = Get-TwUpdateCache $repo
        if ($cache) { $script:Release = Get-TwReleaseInfo $repo $cache.Tag; $check = $false }
    }
    if (-not $check -and -not $script:TwSettings.retentionDays) { return }
    $code = @'
if ($script:TwSettings.retentionDays) { Remove-TwExpiredBackups $script:TwSettings.retentionDays }
[pscustomobject]@{ Release = Invoke-TwUpdateCheck }
'@
    Start-TwJob (Get-TwText 'nav.settings') $code @{} {
        param($r)
        $script:Release = $r.Release
        if ($script:Page -in 'settings','backup') { Show-TwPage $script:Page }
        if ($script:Release) { Write-TwLog ((Get-TwText 'settings.open') -f $script:Release.Version) 'INFO' }
    }
}

function Show-TwSettings {
    $ui.PageTitle.Text = Get-TwText 'nav.settings'
    $ui.PageHint.Text = Get-TwText 'settings.hint'

    Add-TwHeader (Get-TwText 'settings.levelHeader')
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.levelHint') 13 'TextSecondary')
    $lvlGrid = [Windows.Controls.Grid]::new(); $lvlGrid.Margin = New-TwThickness 0 12 0 16
    [void]$lvlGrid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
    [void]$lvlGrid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
    $curExp = if ($script:TwSettings.experience -eq 'advanced') { 'advanced' } else { 'basic' }
    $lvlItems = @(
        @('basic', (Get-TwText 'settings.levelBasic'), (Get-TwText 'settings.levelBasicDesc')),
        @('advanced', (Get-TwText 'settings.levelAdvanced'), (Get-TwText 'settings.levelAdvancedDesc'))
    )
    for ($i = 0; $i -lt 2; $i++) {
        $li = $lvlItems[$i]
        $isSel = ($curExp -eq $li[0])
        $lc = New-TwCard $(if ($isSel) { 'SurfaceSelected' } else { 'Card' })
        if ($isSel) { $lc.BorderBrush = Get-TwBrush 'Accent' }
        $lc.Margin = if ($i -eq 0) { New-TwThickness 0 0 8 0 } else { New-TwThickness 8 0 0 0 }
        $lc.Cursor = [Windows.Input.Cursors]::Hand
        $lc.Tag = $li[0]
        $lc.Add_MouseLeftButtonUp({
            param($sender,$e)
            $nextLvl = [string]$sender.Tag
            if ($script:TwSettings.experience -eq $nextLvl) { return }
            $oldLvl = $script:TwSettings.experience
            $script:TwSettings.experience = $nextLvl
            if (-not $SelfTest) {
                try { Save-TwSettings } catch {
                    $script:TwSettings.experience = $oldLvl
                    [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message)); return
                }
            }
            Set-TwLogExpanded ($nextLvl -eq 'advanced')
            Set-TwInterfaceLanguage
            Show-TwPage 'settings'
        })
        $lsp = [Windows.Controls.StackPanel]::new()
        [void]$lsp.Children.Add((New-TwTextBlock $li[1] 14 'TextPrimary' 'SemiBold'))
        $ld = New-TwTextBlock $li[2] 12.5 'TextSecondary'; $ld.Margin = New-TwThickness 0 4 0 0
        [void]$lsp.Children.Add($ld)
        $lc.Child = $lsp
        [Windows.Controls.Grid]::SetColumn($lc, $i); [void]$lvlGrid.Children.Add($lc)
    }
    Add-TwContent $lvlGrid

    if ($script:DonationMethods.Count) {
        $reminders = [Windows.Controls.CheckBox]::new(); $reminders.Style = $win.FindResource('Check')
        $reminders.Content = Get-TwText 'support.reminders'; $reminders.IsChecked = $script:TwSettings.supportReminders
        $reminders.Add_Click({
            param($sender,$e)
            try { Set-TwSupportReminders ([bool]$sender.IsChecked) }
            catch {
                $sender.IsChecked = $script:TwSettings.supportReminders
                [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
            }
        })
        Add-TwContent (New-TwRow @($reminders))
    }
    $updates = [Windows.Controls.CheckBox]::new(); $updates.Style = $win.FindResource('Check')
    $updates.Content = Get-TwText 'settings.updates'; $updates.IsChecked = [bool]$script:TwSettings.checkUpdates
    $updates.Add_Click({
        param($sender,$e)
        $script:TwSettings.checkUpdates = [bool]$sender.IsChecked
        try { Save-TwSettings } catch {
            $script:TwSettings.checkUpdates = -not $sender.IsChecked
            $sender.IsChecked = $script:TwSettings.checkUpdates
            [void](Show-TwMessage $_.Exception.Message); return
        }
        if ($sender.IsChecked) { Start-TwMaintenance }
        else { $script:Release = $null }
        Show-TwPage 'settings'
    })
    Add-TwContent (New-TwRow @($updates))
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.network') 12.5 'Muted')
    if (-not (Get-TwReleaseRepo)) { Add-TwContent (New-TwTextBlock (Get-TwText 'settings.placeholder') 12.5 'Warning') }
    if ($script:Release -and $script:TwSettings.checkUpdates) {
        $open = New-TwButton ((Get-TwText 'settings.open') -f $script:Release.Version) 'BtnAccent'
        $open.Add_Click({ Start-Process -FilePath $script:Release.Url })
        Add-TwContent (New-TwRow @($open))
    }
    $task = [Windows.Controls.CheckBox]::new(); $task.Style = $win.FindResource('Check')
    $task.Content = Get-TwText 'drift.task'; $task.Margin = New-TwThickness 0 16 0 0
    $task.IsEnabled = $script:IsAdmin
    if (-not $SelfTest) {
        try { $task.IsChecked = Test-TwDriftTask }
        catch { $task.IsEnabled = $false; Add-TwContent (New-TwTextBlock (Get-TwText 'drift.unavailable') 12 'Warning') }
    }
    $task.Add_Click({
        param($sender,$e)
        try { Set-TwDriftTask ([bool]$sender.IsChecked) }
        catch { $sender.IsChecked = -not $sender.IsChecked; [void](Show-TwMessage $_.Exception.Message) }
    })
    Add-TwContent (New-TwRow @($task))
    Add-TwContent (New-TwTextBlock (Get-TwText 'drift.taskHint') 12.5 'Muted')
    Add-TwHeader (Get-TwText 'settings.retention')
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.days') 12.5 'Muted')
    $inputDays = [Windows.Controls.TextBox]::new()
    $inputDays.Text = [string]$script:TwSettings.retentionDays; $inputDays.Width = 84; $inputDays.Padding = New-TwThickness 8 6 8 6
    $inputDays.Background = Get-TwBrush 'Card'; $inputDays.Foreground = Get-TwBrush 'TextPrimary'; $inputDays.BorderBrush = Get-TwBrush 'Line'; $inputDays.CaretBrush = Get-TwBrush 'TextPrimary'
    $save = New-TwButton (Get-TwText 'settings.save'); $save.Tag = $inputDays
    $save.Add_Click({
        param($sender,$e)
        $text = $sender.Tag.Text
        if ($text -notmatch '^\d{1,4}$' -or [int]$text -gt 3650) { [void](Show-TwMessage (Get-TwText 'settings.days')); return }
        if ([int]$text -gt 0 -and (Show-TwMessage ((Get-TwText 'settings.purge') -f $text) 'YesNo' 'Warning') -ne 'Yes') { return }
        $old = $script:TwSettings.retentionDays
        $script:TwSettings.retentionDays = [int]$text
        try { Save-TwSettings } catch { $script:TwSettings.retentionDays = $old; [void](Show-TwMessage $_.Exception.Message); return }
        if ([int]$text -gt 0) { Start-TwMaintenance }
    })
    Add-TwContent (New-TwRow @($inputDays, $save))
}
