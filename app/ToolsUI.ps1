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
        $col.MinWidth = if ($name -eq 'Metric') { 170 } else { 75 }; $col.ElementStyle = $cell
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

function Get-TwPendingRiskItems([System.Collections.IDictionary]$Pending, [object[]]$Catalog, [string]$ExePath = '') {
    if (-not $Pending -or -not $Pending.Count -or -not $Catalog) { return @() }
    $byId = @{}
    foreach ($it in $Catalog) { $byId[$it.Id] = $it }
    $hasExe = [bool]($ExePath -and (Test-Path -LiteralPath $ExePath -PathType Leaf))
    $out = [Collections.Generic.List[object]]::new()
    foreach ($id in $Pending.Keys) {
        if ($Pending[$id] -ne 'On' -or -not $byId.ContainsKey($id)) { continue }
        $t = $byId[$id]
        $missingExe = ($t.Id -eq 'game.powerthrottle' -and -not $hasExe)
        if ($t.Appx -or $t.ConfirmOnly -or $t.Risk -in 'Caution', 'Security' -or $missingExe) {
            $aff = if ($t.Affects) { [string]$t.Affects } else { [string]$t.Desc }
            $out.Add([pscustomobject]@{
                Id = $t.Id; Name = $t.Name; Affects = $aff; Risk = $t.Risk; MissingExe = $missingExe
            })
        }
    }
    return $out.ToArray()
}

function New-TwRiskConfirmWindow([object[]]$RiskItems) {
    $dialog = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dialog.Owner = $win }
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 640; $dialog.MinWidth = 460; $dialog.MinHeight = 260
    $dialog.SizeToContent = 'Height'
    $dialog.MaxHeight = [math]::Min(620, [Windows.SystemParameters]::WorkArea.Height)
    $dialog.ShowInTaskbar = $false
    $dialog.Title = Get-TwText 'risk.title'
    $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $prevLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dialog.FontFamily = [Windows.Media.FontFamily]::new($(if ($prevLangInfo -and $prevLangInfo.Font) { $prevLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dialog }
    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 16

    $header = [Windows.Controls.StackPanel]::new(); $header.Margin = New-TwThickness 0 0 0 12
    [void]$header.Children.Add((New-TwTextBlock (Get-TwText 'risk.title') 20 'TextPrimary' 'SemiBold'))
    $hint = New-TwTextBlock (Get-TwText 'risk.hint') 13.5 'TextSecondary'; $hint.Margin = New-TwThickness 0 4 0 0
    [void]$header.Children.Add($hint)
    [Windows.Controls.DockPanel]::SetDock($header, 'Top'); [void]$dock.Children.Add($header)

    $back = New-TwButton (Get-TwText 'risk.back'); $back.IsCancel = $true; $back.IsDefault = $true
    $go = New-TwButton (Get-TwText 'risk.applyAll') 'BtnAccent'
    $go.Add_Click({ param($sender, $e) [Windows.Window]::GetWindow($sender).DialogResult = $true })
    $buttons = New-TwRow @($back, $go); $buttons.HorizontalAlignment = 'Right'; $buttons.Margin = New-TwThickness 0 14 0 0
    [Windows.Controls.DockPanel]::SetDock($buttons, 'Bottom'); [void]$dock.Children.Add($buttons)

    $sv = [Windows.Controls.ScrollViewer]::new(); $sv.VerticalScrollBarVisibility = 'Auto'; $sv.MaxHeight = 360
    Enable-TwSmoothScroll $sv
    $list = [Windows.Controls.StackPanel]::new()
    foreach ($ri in @($RiskItems)) {
        $card = New-TwCard 'WarningBg'
        $card.BorderBrush = Get-TwBrush 'WarningBorder'
        $sp = [Windows.Controls.StackPanel]::new()
        [void]$sp.Children.Add((New-TwTextBlock $ri.Name 14 'TextPrimary' 'SemiBold'))
        if ($ri.Affects) {
            $af = New-TwTextBlock $ri.Affects 12.5 'TextSecondary'; $af.Margin = New-TwThickness 0 4 0 0
            [void]$sp.Children.Add($af)
        }
        if ($ri.MissingExe) {
            $me = New-TwTextBlock (Get-TwText 'risk.noExe') 12.5 'Warning'; $me.Margin = New-TwThickness 0 4 0 0
            [void]$sp.Children.Add($me)
        }
        $card.Child = $sp
        [void]$list.Children.Add($card)
    }
    $sv.Content = $list
    [void]$dock.Children.Add($sv)
    $dialog.Content = $dock
    return $dialog
}

function New-TwRestartWindow([ValidateSet('Reboot', 'Logoff')][string]$Mode = 'Reboot') {
    $dialog = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dialog.Owner = $win }
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 500; $dialog.MinWidth = 380; $dialog.SizeToContent = 'Height'
    $dialog.ShowInTaskbar = $false; $dialog.ResizeMode = 'NoResize'
    $titleKey = if ($Mode -eq 'Logoff') { 'restart.logoffTitle' } else { 'restart.title' }
    $promptKey = if ($Mode -eq 'Logoff') { 'restart.logoffPrompt' } else { 'restart.rebootPrompt' }
    $nowKey = if ($Mode -eq 'Logoff') { 'restart.logoffNow' } else { 'restart.rebootNow' }
    $dialog.Title = Get-TwText $titleKey
    $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $prevLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dialog.FontFamily = [Windows.Media.FontFamily]::new($(if ($prevLangInfo -and $prevLangInfo.Font) { $prevLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dialog }
    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 18

    $later = New-TwButton (Get-TwText 'restart.later'); $later.IsCancel = $true; $later.IsDefault = $true
    $now = New-TwButton (Get-TwText $nowKey) 'BtnAccent'
    $now.Add_Click({ param($sender, $e) [Windows.Window]::GetWindow($sender).DialogResult = $true })
    $buttons = New-TwRow @($later, $now); $buttons.HorizontalAlignment = 'Right'; $buttons.Margin = New-TwThickness 0 18 0 0
    [Windows.Controls.DockPanel]::SetDock($buttons, 'Bottom'); [void]$dock.Children.Add($buttons)

    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-TwTextBlock (Get-TwText $titleKey) 18 'TextPrimary' 'SemiBold'))
    $tb = New-TwTextBlock (Get-TwText $promptKey) 14 'TextSecondary'; $tb.Margin = New-TwThickness 0 8 0 0
    [void]$body.Children.Add($tb)
    [void]$dock.Children.Add($body)
    $dialog.Content = $dock
    return $dialog
}

function Invoke-TwRestartPrompt([string]$Mode) {
    if ($Mode -notin 'Reboot', 'Logoff') { return 'None' }
    $dlg = New-TwRestartWindow $Mode
    if ($dlg.ShowDialog() -eq $true) {
        Invoke-TwRestart -Mode $Mode
        return 'Now'
    }
    if (-not $SelfTest) { Save-TwPendingRestart -Mode $Mode }
    $script:PendingRestart = [pscustomobject]@{ Mode = $Mode; BootTime = '' }
    if (Get-Command Update-TwRestartBanner -ErrorAction SilentlyContinue) { Update-TwRestartBanner }
    return 'Later'
}

function New-TwUnsavedWindow([int]$Count) {
    $dialog = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dialog.Owner = $win }
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 540; $dialog.MinWidth = 420; $dialog.SizeToContent = 'Height'
    $dialog.ShowInTaskbar = $false; $dialog.ResizeMode = 'NoResize'
    $dialog.Title = Get-TwText 'unsaved.title'
    $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $prevLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dialog.FontFamily = [Windows.Media.FontFamily]::new($(if ($prevLangInfo -and $prevLangInfo.Font) { $prevLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dialog }
    $dialog.Tag = @{ Result = 'Cancel' }

    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 18
    $btnCancel = New-TwButton (Get-TwText 'unsaved.cancel') 'Btn'
    $btnCancel.IsCancel = $true; $btnCancel.IsDefault = $true
    $btnCancel.Add_Click({ param($s, $e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'Cancel'; $w.Close() })
    $btnDiscard = New-TwButton (Get-TwText 'unsaved.discard') 'Btn'
    $btnDiscard.Add_Click({ param($s, $e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'Discard'; $w.Close() })
    $btnApply = New-TwButton (Get-TwText 'unsaved.applyClose') 'BtnAccent'
    $btnApply.Add_Click({ param($s, $e) $w = [Windows.Window]::GetWindow($s); $w.Tag.Result = 'Apply'; $w.Close() })
    $buttons = New-TwRow @($btnCancel, $btnDiscard, $btnApply)
    $buttons.HorizontalAlignment = 'Right'; $buttons.Margin = New-TwThickness 0 18 0 0
    [Windows.Controls.DockPanel]::SetDock($buttons, 'Bottom'); [void]$dock.Children.Add($buttons)

    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-TwTextBlock (Get-TwText 'unsaved.title') 18 'TextPrimary' 'SemiBold'))
    $tb = New-TwTextBlock ((Get-TwText 'unsaved.prompt') -f $Count) 14 'TextSecondary'; $tb.Margin = New-TwThickness 0 8 0 0
    [void]$body.Children.Add($tb)
    [void]$dock.Children.Add($body)
    $dialog.Content = $dock
    return $dialog
}

function New-TwPreviewWindow([object[]]$Rows, [bool]$Batch, [bool]$Manual, [object[]]$Skipped = @()) {
    $dialog = [Windows.Window]::new()
    if ($win.IsVisible) { $dialog.Owner = $win }
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 1060; $dialog.Height = 600; $dialog.MinWidth = 750; $dialog.MinHeight = 380
    $dialog.Title = Get-TwText 'plan.title'; $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $prevLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dialog.FontFamily = [Windows.Media.FontFamily]::new($(if ($prevLangInfo -and $prevLangInfo.Font) { $prevLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dialog }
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
            if ($result -and $result.Success -and $result.PSObject.Properties['RestartNeed']) {
                if ($result.RestartNeed -in 'Reboot', 'Logoff') { [void](Invoke-TwRestartPrompt $result.RestartNeed) }
                elseif ($result.RestartNeed -eq 'Explorer' -and (Get-Command Show-TwResultBanner -ErrorAction SilentlyContinue)) {
                    Show-TwResultBanner ([pscustomobject]@{ Total = [math]::Max(1, [int]$result.Applied); Applied = [math]::Max(1, [int]$result.Applied); Failed = 0; FailedNames = @(); RestartNeed = 'Explorer' })
                }
            }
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
            if ($script:IsAdmin -and $script:State) {
                $modes = @($profile.mode) + @($profile.addons)
                $sel = Resolve-TwPresetSelection -PresetIds $modes -Catalog $script:TwCatalog -StateMap $script:State.Tweaks -Experience $script:TwSettings.experience
                $todo = @($sel.Tweaks | Where-Object { (Get-TwItemState $_.Id) -in 'Off', 'Partial' })
                if ($todo.Count -gt 0) {
                    $req = @{ Kind = 'Preset'; Ids = @($todo.Id); Modes = $modes; Batch = $true; Experience = $script:TwSettings.experience; Skipped = @($sel.SkippedAdvanced) }
                    if ($profile.mode -eq 'custom') { $req['Custom'] = @($profile.tweaks) }
                    Start-TwPreview $req
                }
            }
        }
    }
}

function Update-TwMetricTable($View) {
    . (Join-Path $AppDir 'Metrics.ps1')
    $before = $View.Before.SelectedItem; $after = $View.After.SelectedItem
    $View.Table.ItemsSource = @(Compare-TwMetrics $before $after)
    $canExport = ($null -ne $before -and $null -ne $after -and $before.CapturedUtc -lt $after.CapturedUtc)
    $View.Export.IsEnabled = $canExport
    if ($View.SaveCard) { $View.SaveCard.IsEnabled = $canExport }
}

function New-TwResultCardVisual($Before, $After) {
    $metricsFile = if ($AppDir) { Join-Path $AppDir 'Metrics.ps1' } else { Join-Path $script:TwRoot 'app\Metrics.ps1' }
    . $metricsFile
    $rows = @(Compare-TwMetrics $Before $After)
    $repo = if (Get-Command Get-TwReleaseRepo -ErrorAction SilentlyContinue) { Get-TwReleaseRepo } else { '' }
    $repoLink = if ($repo) { "https://github.com/$repo" } else { 'Win11 Tweaker' }
    $langInfo = if (Get-Command Get-TwLanguageInfo -ErrorAction SilentlyContinue) { Get-TwLanguageInfo $script:TwSettings.language } else { $null }
    $font = [Windows.Media.FontFamily]::new($(if ($langInfo -and $langInfo.Font) { $langInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $bgBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(24, 27, 33))
    $cardBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(35, 39, 48))
    $lineBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(58, 65, 78))
    $fgBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(243, 244, 246))
    $mutedBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(166, 174, 188))
    $accentBrush = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(76, 194, 255))

    $root = [Windows.Controls.Border]::new()
    $root.Width = 1200; $root.Height = 630
    $root.Background = $bgBrush
    $root.Padding = [Windows.Thickness]::new(48, 40, 48, 36)
    $dock = [Windows.Controls.DockPanel]::new()
    $root.Child = $dock

    $header = [Windows.Controls.DockPanel]::new(); $header.Margin = [Windows.Thickness]::new(0, 0, 0, 28)
    $titleStack = [Windows.Controls.StackPanel]::new()
    $tMain = [Windows.Controls.TextBlock]::new()
    $tMain.Text = 'Win11 Tweaker'; $tMain.FontFamily = $font; $tMain.FontSize = 34; $tMain.FontWeight = [Windows.FontWeights]::Bold; $tMain.Foreground = $fgBrush
    $tSub = [Windows.Controls.TextBlock]::new()
    $tSub.Text = (Get-TwText 'metrics.share'); $tSub.FontFamily = $font; $tSub.FontSize = 20; $tSub.Foreground = $accentBrush; $tSub.Margin = [Windows.Thickness]::new(0, 4, 0, 0)
    [void]$titleStack.Children.Add($tMain); [void]$titleStack.Children.Add($tSub)
    [void]$header.Children.Add($titleStack)
    [Windows.Controls.DockPanel]::SetDock($header, 'Top')
    [void]$dock.Children.Add($header)

    $footer = [Windows.Controls.DockPanel]::new(); $footer.Margin = [Windows.Thickness]::new(0, 24, 0, 0)
    $fLeft = [Windows.Controls.TextBlock]::new()
    $fLeft.Text = $repoLink; $fLeft.FontFamily = $font; $fLeft.FontSize = 18; $fLeft.Foreground = $accentBrush
    $fRight = [Windows.Controls.TextBlock]::new()
    $fRight.Text = 'v' + $script:TwVersion; $fRight.FontFamily = $font; $fRight.FontSize = 18; $fRight.Foreground = $mutedBrush
    [Windows.Controls.DockPanel]::SetDock($fRight, 'Right')
    [void]$footer.Children.Add($fRight); [void]$footer.Children.Add($fLeft)
    [Windows.Controls.DockPanel]::SetDock($footer, 'Bottom')
    [void]$dock.Children.Add($footer)

    $grid = [Windows.Controls.Primitives.UniformGrid]::new()
    $grid.Columns = 2; $grid.Rows = 3
    $texts = [Collections.Generic.List[string]]::new()
    $texts.Add('Win11 Tweaker')
    $texts.Add((Get-TwText 'metrics.share'))
    $texts.Add($repoLink)
    foreach ($r in $rows) {
        $tile = [Windows.Controls.Border]::new()
        $tile.Background = $cardBrush; $tile.BorderBrush = $lineBrush; $tile.BorderThickness = [Windows.Thickness]::new(1)
        $tile.CornerRadius = [Windows.CornerRadius]::new(10); $tile.Padding = [Windows.Thickness]::new(24, 18, 24, 18)
        $tile.Margin = [Windows.Thickness]::new(8)
        $sp = [Windows.Controls.StackPanel]::new(); $sp.VerticalAlignment = 'Center'
        $mLbl = [Windows.Controls.TextBlock]::new()
        $mLbl.Text = $r.Metric; $mLbl.FontFamily = $font; $mLbl.FontSize = 16; $mLbl.Foreground = $mutedBrush
        $valLine = "$($r.Before)  →  $($r.After)"
        $mVal = [Windows.Controls.TextBlock]::new()
        $mVal.Text = $valLine; $mVal.FontFamily = $font; $mVal.FontSize = 24; $mVal.FontWeight = [Windows.FontWeights]::SemiBold; $mVal.Foreground = $fgBrush
        $mVal.Margin = [Windows.Thickness]::new(0, 8, 0, 0)
        [void]$sp.Children.Add($mLbl); [void]$sp.Children.Add($mVal)
        $tile.Child = $sp
        [void]$grid.Children.Add($tile)
        $texts.Add($r.Metric)
        $texts.Add($valLine)
    }
    [void]$dock.Children.Add($grid)
    return [pscustomobject]@{ Visual = $root; Texts = $texts.ToArray(); Width = 1200; Height = 630 }
}

function Save-TwResultCardPng($Before, $After, [string]$Path) {
    $card = New-TwResultCardVisual $Before $After
    $el = $card.Visual
    $size = [Windows.Size]::new($card.Width, $card.Height)
    $el.Measure($size)
    $el.Arrange([Windows.Rect]::new(0, 0, $card.Width, $card.Height))
    $el.UpdateLayout()
    $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new($card.Width, $card.Height, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($el)
    $enc = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Open($Path, [IO.FileMode]::Create, [IO.FileAccess]::Write)
    try { $enc.Save($fs) } finally { $fs.Dispose() }
    return $card
}

function New-TwAppsConfirmWindow([object[]]$Apps) {
    $dlg = [Windows.Window]::new()
    if ($win -and $win.IsVisible) { $dlg.Owner = $win }
    $dlg.Title = Get-TwText 'sw.licenseTitle'
    $dlg.WindowStartupLocation = 'CenterOwner'
    $dlg.Background = Get-TwBrush 'BgBase'; $dlg.Foreground = Get-TwBrush 'TextPrimary'
    $langInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dlg.FontFamily = [Windows.Media.FontFamily]::new($(if ($langInfo -and $langInfo.Font) { $langInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dlg.FontSize = 14
    if ($win -and $win.Resources) { $dlg.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dlg }
    $dlg.Width = 580; $dlg.MinWidth = 460; $dlg.MinHeight = 300
    $dlg.SizeToContent = 'Height'; $dlg.MaxHeight = [math]::Min(640, [Windows.SystemParameters]::WorkArea.Height)
    $dlg.ShowInTaskbar = $false

    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 16
    $dlg.Content = $dock
    $head = [Windows.Controls.StackPanel]::new()
    [void]$head.Children.Add((New-TwTextBlock (Get-TwText 'sw.licenseTitle') 20 'TextPrimary' 'SemiBold'))
    $lic = New-TwTextBlock (Get-TwText 'sw.licensePrompt') 13.5 'TextSecondary'
    $lic.Margin = New-TwThickness 0 8 0 12
    [void]$head.Children.Add($lic)
    [Windows.Controls.DockPanel]::SetDock($head, 'Top'); [void]$dock.Children.Add($head)

    $footer = [Windows.Controls.StackPanel]::new(); $footer.Orientation = 'Horizontal'; $footer.HorizontalAlignment = 'Right'; $footer.Margin = New-TwThickness 0 14 0 0
    $cancel = New-TwButton (Get-TwText 'plan.cancel'); $cancel.IsCancel = $true
    $cancel.Add_Click({ param($s,$e) [Windows.Window]::GetWindow($s).DialogResult = $false })
    $ok = New-TwButton ((Get-TwText 'sw.installBtn') -f @($Apps).Count) 'BtnAccent'; $ok.IsDefault = $true; $ok.Margin = New-TwThickness 8 0 0 0
    $ok.Add_Click({ param($s,$e) [Windows.Window]::GetWindow($s).DialogResult = $true })
    [void]$footer.Children.Add($cancel); [void]$footer.Children.Add($ok)
    [Windows.Controls.DockPanel]::SetDock($footer, 'Bottom'); [void]$dock.Children.Add($footer)

    $scroll = [Windows.Controls.ScrollViewer]::new(); $scroll.VerticalScrollBarVisibility = 'Auto'
    if (Get-Command Enable-TwSmoothScroll -ErrorAction SilentlyContinue) { Enable-TwSmoothScroll $scroll }
    $body = [Windows.Controls.StackPanel]::new(); $scroll.Content = $body
    foreach ($app in @($Apps)) {
        $c = New-TwCard
        $sp = [Windows.Controls.StackPanel]::new()
        [void]$sp.Children.Add((New-TwTextBlock "$($app.Name)  ($($app.Id))" 13.5 'TextPrimary' 'SemiBold'))
        if ($app.What) { [void]$sp.Children.Add((New-TwTextBlock $app.What 12.5 'TextSecondary')) }
        $c.Child = $sp
        [void]$body.Children.Add($c)
    }
    [void]$dock.Children.Add($scroll)
    return $dlg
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
            if ($ok -eq $true -and $script:TwSettings.pendingAfterMetrics) {
                $script:TwSettings.pendingAfterMetrics = $false
                try { Save-TwSettings } catch {}
            }
            Show-TwPage 'results'
        }
    })
    $export = New-TwButton (Get-TwText 'metrics.export')
    $export.IsEnabled = $false
    $saveCard = New-TwButton (Get-TwText 'metrics.saveCard')
    $saveCard.IsEnabled = $false
    Add-TwContent (New-TwRow @($capture, $export, $saveCard))
    $samples = @(Get-TwMetricHistory)
    if ($samples.Count -lt 2) { Add-TwContent (New-TwTextBlock (Get-TwText 'metrics.empty') 13.5 'TextSecondary') }
    $view = @{ Export = $export; SaveCard = $saveCard }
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
    $saveCard.Tag = $view
    $saveCard.Add_Click({
        param($sender,$e)
        $dialog = [Microsoft.Win32.SaveFileDialog]::new(); $dialog.DefaultExt = '.png'
        $dialog.FileName = 'Win11Tweaker-Result.png'
        $dialog.Filter = (Get-TwText 'metrics.cardFilter') + '|*.png'
        if ($dialog.ShowDialog($win) -ne $true) { return }
        try {
            $null = Save-TwResultCardPng $sender.Tag.Before.SelectedItem $sender.Tag.After.SelectedItem $dialog.FileName
            [void](Show-TwMessage ((Get-TwText 'metrics.cardSaved') -f $dialog.FileName))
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

    $curLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    if ($curLangInfo -and $curLangInfo.Machine) {
        $mCard = New-TwCard 'SurfaceSelected'
        $mCard.BorderBrush = Get-TwBrush 'Accent'
        $mRow = [Windows.Controls.DockPanel]::new()
        $repo = Get-TwReleaseRepo
        $contribUrl = if ($repo) { "https://github.com/$repo/blob/main/CONTRIBUTING.md#translations" } else { '' }
        $mBtn = New-TwLinkButton (Get-TwText 'lang.machineLink') $contribUrl
        [Windows.Controls.DockPanel]::SetDock($mBtn, 'Right')
        [void]$mRow.Children.Add($mBtn)
        $mTxt = New-TwTextBlock (Get-TwText 'lang.machineNotice') 13 'TextPrimary'
        $mTxt.VerticalAlignment = 'Center'
        [void]$mRow.Children.Add($mTxt)
        $mCard.Child = $mRow
        Add-TwContent $mCard
    }

    Add-TwHeader (Get-TwText 'settings.themeHeader')
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.themeHint') 13 'TextSecondary')
    $themeGrid = [Windows.Controls.Grid]::new(); $themeGrid.Margin = New-TwThickness 0 12 0 16
    foreach ($ti in 0..2) { [void]$themeGrid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new()) }
    $curTheme = if ($script:TwSettings.theme -in 'system','dark','light') { $script:TwSettings.theme } else { 'system' }
    $themeItems = @(
        @('system', (Get-TwText 'settings.themeSystem'), (Get-TwText 'settings.themeSystemDesc')),
        @('dark', (Get-TwText 'settings.themeDark'), (Get-TwText 'settings.themeDarkDesc')),
        @('light', (Get-TwText 'settings.themeLight'), (Get-TwText 'settings.themeLightDesc'))
    )
    for ($i = 0; $i -lt 3; $i++) {
        $ti = $themeItems[$i]
        $isSel = ($curTheme -eq $ti[0])
        $tc = New-TwCard $(if ($isSel) { 'SurfaceSelected' } else { 'Card' })
        if ($isSel) { $tc.BorderBrush = Get-TwBrush 'Accent' }
        $tc.Margin = if ($i -eq 0) { New-TwThickness 0 0 6 0 } elseif ($i -eq 1) { New-TwThickness 6 0 6 0 } else { New-TwThickness 6 0 0 0 }
        $tc.Cursor = [Windows.Input.Cursors]::Hand
        $tc.Focusable = $true
        $tc.Tag = $ti[0]
        if (Get-Command Set-TwAutomationName -ErrorAction SilentlyContinue) { Set-TwAutomationName $tc $ti[1] }
        $onThemePick = {
            param($sender,$e)
            $nextTheme = [string]$sender.Tag
            if ($script:TwSettings.theme -eq $nextTheme) { return }
            $oldTheme = $script:TwSettings.theme
            $script:TwSettings.theme = $nextTheme
            if (-not $SelfTest) {
                try { Save-TwSettings } catch {
                    $script:TwSettings.theme = $oldTheme
                    [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message)); return
                }
            }
            Set-TwTheme $nextTheme
        }
        $tc.Add_MouseLeftButtonUp($onThemePick)
        $tc.Add_KeyDown({
            param($sender,$e)
            if ($e.Key -in [Windows.Input.Key]::Space, [Windows.Input.Key]::Return) {
                $e.Handled = $true
                $nextTheme = [string]$sender.Tag
                if ($script:TwSettings.theme -ne $nextTheme) {
                    $oldTheme = $script:TwSettings.theme
                    $script:TwSettings.theme = $nextTheme
                    if (-not $SelfTest) {
                        try { Save-TwSettings } catch { $script:TwSettings.theme = $oldTheme; return }
                    }
                    Set-TwTheme $nextTheme
                }
            }
        })
        $tsp = [Windows.Controls.StackPanel]::new()
        [void]$tsp.Children.Add((New-TwTextBlock $ti[1] 14 'TextPrimary' 'SemiBold'))
        $td = New-TwTextBlock $ti[2] 12.5 'TextSecondary'; $td.Margin = New-TwThickness 0 4 0 0
        [void]$tsp.Children.Add($td)
        $tc.Child = $tsp
        [Windows.Controls.Grid]::SetColumn($tc, $i); [void]$themeGrid.Children.Add($tc)
    }
    Add-TwContent $themeGrid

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

    $wingetOpt = [Windows.Controls.CheckBox]::new(); $wingetOpt.Style = $win.FindResource('Check')
    $wingetOpt.Content = Get-TwText 'settings.wingetEnable'; $wingetOpt.Margin = New-TwThickness 0 12 0 0
    $wingetOpt.IsChecked = [bool]$script:TwSettings.wingetEnabled
    if (Get-Command Set-TwAutomationName -ErrorAction SilentlyContinue) { Set-TwAutomationName $wingetOpt (Get-TwText 'settings.wingetEnable') }
    $wingetOpt.Add_Click({
        param($sender,$e)
        $script:TwSettings.wingetEnabled = [bool]$sender.IsChecked
        if (-not $SelfTest) {
            try { Save-TwSettings } catch {
                $script:TwSettings.wingetEnabled = -not $sender.IsChecked
                $sender.IsChecked = $script:TwSettings.wingetEnabled
                [void](Show-TwMessage $_.Exception.Message); return
            }
        }
    })
    Add-TwContent (New-TwRow @($wingetOpt))
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.wingetHint') 12.5 'Muted')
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

    if ($script:State -and $script:State.Sys -and $script:State.Sys.DeviceType -eq 'Laptop') {
        Add-TwHeader (Get-TwText 'settings.powerModeHeader')
        Add-TwContent (New-TwTextBlock (Get-TwText 'settings.powerModeHint') 12.5 'Muted')
        $schemes = if ($SelfTest) {
            @(
                [pscustomobject]@{ Guid = '381b4222-f694-41f0-9685-ff5bb260df2e'; Name = 'Balanced'; Active = $true }
                [pscustomobject]@{ Guid = 'a1841308-3541-4fab-bc81-f71556f20b4a'; Name = 'Power saver'; Active = $false }
                [pscustomobject]@{ Guid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; Name = 'High performance'; Active = $false }
            )
        } else { @(Get-TwPowerSchemes) }
        $pmTaskAvailable = $true
        $pmTaskChecked = [bool]$script:TwSettings.batteryModeEnabled
        if (-not $SelfTest) {
            try { $pmTaskChecked = $pmTaskChecked -and (Test-TwPowerTask) }
            catch { $pmTaskAvailable = $false }
        }
        if (-not $schemes.Count -or -not $pmTaskAvailable) {
            Add-TwContent (New-TwTextBlock (Get-TwText 'powerMode.unavailable') 12.5 'Warning')
        } else {
            $pmCheck = [Windows.Controls.CheckBox]::new(); $pmCheck.Style = $win.FindResource('Check')
            $pmCheck.Content = Get-TwText 'settings.powerModeEnable'
            $pmCheck.IsChecked = $pmTaskChecked
            if (Get-Command Set-TwAutomationName -ErrorAction SilentlyContinue) { Set-TwAutomationName $pmCheck (Get-TwText 'settings.powerModeEnable') }
            Add-TwContent (New-TwRow @($pmCheck))

            $cbBat = [Windows.Controls.ComboBox]::new(); $cbBat.MinWidth = 240; $cbBat.ItemsSource = $schemes; $cbBat.DisplayMemberPath = 'Name'
            $cbAc = [Windows.Controls.ComboBox]::new(); $cbAc.MinWidth = 240; $cbAc.ItemsSource = $schemes; $cbAc.DisplayMemberPath = 'Name'
            if (Get-Command Set-TwAutomationName -ErrorAction SilentlyContinue) {
                Set-TwAutomationName $cbBat (Get-TwText 'settings.powerModeBattery')
                Set-TwAutomationName $cbAc (Get-TwText 'settings.powerModeAc')
            }
            $batIdx = 0; $acIdx = 0
            for ($si = 0; $si -lt $schemes.Count; $si++) {
                if ($schemes[$si].Guid -ceq $script:TwSettings.batterySchemeGuid) { $batIdx = $si }
                if ($schemes[$si].Guid -ceq $script:TwSettings.acSchemeGuid) { $acIdx = $si }
            }
            $cbBat.SelectedIndex = $batIdx
            $cbAc.SelectedIndex = $acIdx
            $lblBat = New-TwTextBlock (Get-TwText 'settings.powerModeBattery') 13 'TextSecondary'
            $lblBat.VerticalAlignment = 'Center'; $lblBat.Width = 210
            $lblAc = New-TwTextBlock (Get-TwText 'settings.powerModeAc') 13 'TextSecondary'
            $lblAc.VerticalAlignment = 'Center'; $lblAc.Width = 210
            $rBat = New-TwRow @($lblBat, $cbBat); $rBat.Margin = New-TwThickness 0 8 0 0
            $rAc = New-TwRow @($lblAc, $cbAc); $rAc.Margin = New-TwThickness 0 6 0 0
            Add-TwContent $rBat
            Add-TwContent $rAc

            $pmSave = New-TwButton (Get-TwText 'settings.powerModeSave')
            $pmSave.HorizontalAlignment = 'Left'; $pmSave.Margin = New-TwThickness 0 10 0 0
            $pmSave.Tag = @{ Enable = $pmCheck; Bat = $cbBat; Ac = $cbAc }
            $pmSave.Add_Click({
                param($sender, $e)
                $ctl = $sender.Tag
                $en = [bool]$ctl.Enable.IsChecked
                $bSel = $ctl.Bat.SelectedItem
                $aSel = $ctl.Ac.SelectedItem
                $oldEn = $script:TwSettings.batteryModeEnabled
                $oldBat = $script:TwSettings.batterySchemeGuid
                $oldAc = $script:TwSettings.acSchemeGuid
                $script:TwSettings.batteryModeEnabled = $en
                $script:TwSettings.batterySchemeGuid = if ($bSel) { [string]$bSel.Guid } else { '' }
                $script:TwSettings.acSchemeGuid = if ($aSel) { [string]$aSel.Guid } else { '' }
                try {
                    if (-not $SelfTest) {
                        Save-TwSettings
                        Set-TwPowerTask $en
                    }
                    [void](Show-TwMessage (Get-TwText 'settings.powerModeSaved'))
                } catch {
                    $script:TwSettings.batteryModeEnabled = $oldEn
                    $script:TwSettings.batterySchemeGuid = $oldBat
                    $script:TwSettings.acSchemeGuid = $oldAc
                    $ctl.Enable.IsChecked = $oldEn
                    if (-not $SelfTest) { try { Save-TwSettings } catch {} }
                    [void](Show-TwMessage $_.Exception.Message 'OK' 'Warning')
                }
            })
            Add-TwContent $pmSave
        }
    }

    Add-TwHeader (Get-TwText 'settings.retention')
    Add-TwContent (New-TwTextBlock (Get-TwText 'settings.days') 12.5 'Muted')
    $inputDays = [Windows.Controls.TextBox]::new()
    $inputDays.Text = [string]$script:TwSettings.retentionDays; $inputDays.Width = 84; $inputDays.Padding = New-TwThickness 8 6 8 6
    if (Get-Command Set-TwAutomationName -ErrorAction SilentlyContinue) { Set-TwAutomationName $inputDays (Get-TwText 'settings.retention') }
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
