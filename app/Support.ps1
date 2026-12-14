#requires -Version 5.1
# The example is documentation only. Never persist or log payment details.
function Test-TwHttpsUrl($Url) {
    if ($Url -isnot [string] -or $Url -notmatch '\Ahttps://[^\\\s"<>]+\z' -or $Url.Length -gt 2048) { return $false }
    $uri = $null
    return ([Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -and
        $uri.IsWellFormedOriginalString() -and $uri.Scheme -eq 'https' -and $uri.Host -and -not $uri.UserInfo)
}

function Test-TwCardNumber([string]$Digits) {
    if ($Digits -notmatch '\A[0-9]{16}\z' -or $Digits -eq ('0' * 16)) { return $false }
    $sum = 0
    for ($i = 0; $i -lt 16; $i++) {
        $n = [int]$Digits[$i] - [int][char]'0'
        if ($i % 2 -eq 0) {
            $n *= 2
            if ($n -gt 9) { $n -= 9 }
        }
        $sum += $n
    }
    return ($sum % 10 -eq 0)
}

function Get-TwDonationMethods {
    param([string]$InputJson)
    try {
        if ($PSBoundParameters.ContainsKey('InputJson')) { $raw = $InputJson }
        else {
            $path = "$script:TwRoot\config\donate.json"
            if (-not [IO.File]::Exists($path)) { return }
            $raw = [IO.File]::ReadAllText($path)
        }
        if ($raw -notmatch '^\s*\[') { return }
        $methods = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        foreach ($m in $methods) {
            if ($null -eq $m -or $m -is [array] -or $m.type -isnot [string]) { continue }
            if ($m.type -eq 'link') {
                if ($m.title -is [string] -and $m.title.Trim() -and (Test-TwHttpsUrl $m.url)) {
                    [pscustomobject]@{ Type='link'; Title=$m.title.Trim(); Url=$m.url }
                }
                continue
            }
            if ($m.type -notin 'phone','card' -or $m.bank -isnot [string] -or -not $m.bank.Trim() -or
                $m.value -isnot [string]) { continue }
            $number = $m.value.Replace(' ', '')
            if ($m.type -eq 'phone' -and $number -cnotmatch '\A\+7[0-9]{10}\z') { continue }
            if ($m.type -eq 'card' -and -not (Test-TwCardNumber $number)) { continue }
            $note = if ($m.note -is [string]) { $m.note.Trim() } else { '' }
            [pscustomobject]@{ Type=$m.type; Title=$m.bank.Trim(); Number=$number; Note=$note }
        }
    } catch { return }
}

function Format-TwMaskedNumber([string]$Number) {
    if ($Number.Length -le 4) { return '••••' }
    return '•••• ' + $Number.Substring($Number.Length - 4)
}

function Test-TwSupportDue($Result, [datetime]$Now = [datetime]::UtcNow) {
    if (-not $Result.Success -or $Result.Applied -le 0 -or
        $Result.Request.Kind -notin 'Apply','Recommended','Preset','Drift') { return $false }
    $s = $script:TwSettings
    if (-not $s.supportReminders -or $s.supportShownCount -ge 3) { return $false }
    if ($s.supportShownCount -eq 0) { return $true }
    $last = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($s.supportLastUtc, 'o', [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind, [ref]$last) -or $last.Kind -ne 'Utc') { return $false }
    return (($Now - $last).TotalDays -ge 30)
}

function Set-TwSupportReminders([bool]$Enabled) {
    $old = $script:TwSettings.supportReminders
    $script:TwSettings.supportReminders = $Enabled
    try { Save-TwSettings }
    catch { $script:TwSettings.supportReminders = $old; throw }
}

function Copy-TwSupportNumber([string]$Number) {
    [Windows.Clipboard]::SetText($Number)
}

function New-TwLinkButton([string]$Title, [string]$Url) {
    $button = New-TwButton $Title
    $button.IsEnabled = Test-TwHttpsUrl $Url
    if ($button.IsEnabled) {
        $button.Tag = $Url
        $button.ToolTip = $Url
        $button.Add_Click({
            param($sender,$e)
            if (Test-TwHttpsUrl $sender.Tag) {
                try { Start-Process -FilePath $sender.Tag -ErrorAction Stop }
                catch { [void](Show-TwMessage (Get-TwText 'link.error')) }
            }
        })
    }
    return $button
}

function New-TwSupportWindow([object[]]$Methods) {
    if (-not $Methods.Count) { return }
    $dialog = [Windows.Window]::new()
    if ($win.IsVisible) { $dialog.Owner = $win }
    $dialog.Title = Get-TwText 'support.title'
    $dialog.WindowStartupLocation = 'CenterOwner'; $dialog.Background = Get-TwBrush 'BgBase'
    $dialog.Foreground = Get-TwBrush 'TextPrimary'
    $supLangInfo = Get-TwLanguageInfo $script:TwSettings.language
    $dialog.FontFamily = [Windows.Media.FontFamily]::new($(if ($supLangInfo -and $supLangInfo.Font) { $supLangInfo.Font } else { 'Segoe UI Variable, Segoe UI' }))
    $dialog.FontSize = 14
    if ($win -and $win.Resources) { $dialog.Resources = $win.Resources }
    if (Get-Command Enable-TwDialogEsc -ErrorAction SilentlyContinue) { Enable-TwDialogEsc $dialog }
    $dialog.Width = 580; $dialog.MinWidth = 455; $dialog.MinHeight = 310
    $dialog.SizeToContent = 'Height'; $dialog.MaxHeight = [math]::Min(640, [Windows.SystemParameters]::WorkArea.Height)
    $dialog.ShowInTaskbar = $false
    $dock = [Windows.Controls.DockPanel]::new(); $dock.Margin = New-TwThickness 24 20 24 16
    $dialog.Content = $dock
    $heading = [Windows.Controls.StackPanel]::new()
    [void]$heading.Children.Add((New-TwTextBlock $dialog.Title 22 'TextPrimary' 'SemiBold'))
    $description = New-TwTextBlock (Get-TwText 'support.description') 14 'TextSecondary'
    $description.Margin = New-TwThickness 0 8 0 16
    [void]$heading.Children.Add($description)
    [Windows.Controls.DockPanel]::SetDock($heading,'Top'); [void]$dock.Children.Add($heading)

    $footer = [Windows.Controls.DockPanel]::new(); $footer.Margin = New-TwThickness 0 12 0 0
    $close = New-TwButton (Get-TwText 'support.close')
    $close.IsCancel = $true; $close.IsDefault = $true
    $close.Add_Click({ param($sender,$e) [Windows.Window]::GetWindow($sender).Close() })
    [Windows.Controls.DockPanel]::SetDock($close,'Right'); [void]$footer.Children.Add($close)
    $never = [Windows.Controls.CheckBox]::new(); $never.Style = $win.FindResource('Check')
    $never.Content = Get-TwText 'support.never'; $never.IsChecked = -not $script:TwSettings.supportReminders
    $never.VerticalAlignment = 'Center'
    $never.Add_Click({
        param($sender,$e)
        try { Set-TwSupportReminders (-not $sender.IsChecked) }
        catch {
            $sender.IsChecked = -not $script:TwSettings.supportReminders
            [void](Show-TwMessage ((Get-TwText 'settings.write') -f $_.Exception.Message))
        }
    })
    [void]$footer.Children.Add($never)
    [Windows.Controls.DockPanel]::SetDock($footer,'Bottom'); [void]$dock.Children.Add($footer)
    $scroll = [Windows.Controls.ScrollViewer]::new(); $scroll.VerticalScrollBarVisibility = 'Auto'
    if (Get-Command Enable-TwSmoothScroll -ErrorAction SilentlyContinue) { Enable-TwSmoothScroll $scroll }
    $body = [Windows.Controls.StackPanel]::new(); $scroll.Content = $body
    [void]$dock.Children.Add($scroll)
    foreach ($method in $Methods) {
        if ($method.Type -eq 'link') {
            $link = New-TwLinkButton $method.Title $method.Url
            $link.HorizontalAlignment = 'Left'; $link.Margin = New-TwThickness 0 3 0 3
            [void]$body.Children.Add($link)
            continue
        }
        $card = New-TwCard
        $stack = [Windows.Controls.StackPanel]::new(); $card.Child = $stack
        $label = if ($method.Type -eq 'card') { Get-TwText 'support.card' } else { Get-TwText 'support.phone' }
        [void]$stack.Children.Add((New-TwTextBlock ($method.Title + ' · ' + $label) 14 'Accent' 'SemiBold'))
        $value = New-TwTextBlock (Format-TwMaskedNumber $method.Number) 17 'TextPrimary'
        $value.VerticalAlignment = 'Center'; $value.Margin = New-TwThickness 0 0 16 0
        $reveal = New-TwButton (Get-TwText 'support.show')
        $reveal.Tag = @{ Value=$value; Number=$method.Number; Open=$false }
        $reveal.Add_Click({
            param($sender,$e)
            $info = $sender.Tag
            $info.Open = -not $info.Open
            $info.Value.Text = if ($info.Open) { $info.Number } else { Format-TwMaskedNumber $info.Number }
            $sender.Content = if ($info.Open) { Get-TwText 'support.hide' } else { Get-TwText 'support.show' }
        })
        $copy = New-TwButton (Get-TwText 'support.copy'); $copy.Tag = $method.Number
        $copy.Add_Click({
            param($sender,$e)
            try {
                Copy-TwSupportNumber $sender.Tag
                $sender.Content = Get-TwText 'support.copied'
            } catch { [void](Show-TwMessage (Get-TwText 'support.clipboardError')) }
        })
        $row = New-TwRow @($value,$reveal,$copy); $row.Margin = New-TwThickness 0 6 0 0
        [void]$stack.Children.Add($row)
        if ($method.Note) { [void]$stack.Children.Add((New-TwTextBlock $method.Note 12.5 'Muted')) }
        [void]$body.Children.Add($card)
    }
    return $dialog
}

function Show-TwSupport([switch]$Automatic, [datetime]$Now = [datetime]::UtcNow) {
    if ($SelfTest -or $script:SupportOpen) { return }
    $script:DonationMethods = @(Get-TwDonationMethods)
    if (-not $script:DonationMethods.Count) { $ui.BtnSupport.Visibility = 'Collapsed'; return }
    $dialog = New-TwSupportWindow $script:DonationMethods
    if ($Automatic) {
        # Persist before showing. A failed write must not generate a popup at every Apply.
        $oldTime = $script:TwSettings.supportLastUtc
        $script:TwSettings.supportShownCount++
        $script:TwSettings.supportLastUtc = $Now.ToUniversalTime().ToString('o')
        try { Save-TwSettings }
        catch {
            $script:TwSettings.supportShownCount--
            $script:TwSettings.supportLastUtc = $oldTime
            throw
        }
    }
    $script:SupportOpen = $true
    try { [void]$dialog.ShowDialog() }
    finally { $script:SupportOpen = $false }
    if ($script:Page -eq 'settings') { Show-TwPage 'settings' }
}

function Show-TwSupportReminder($Result) {
    if (Test-TwSupportDue $Result) { Show-TwSupport -Automatic }
}

function Get-TwSupporters {
    param([string]$Path = '')
    try {
        if (-not $Path) { $Path = Join-Path $script:TwRoot 'config\supporters.json' }
        if (-not [IO.File]::Exists($Path)) { return @() }
        $raw = [IO.File]::ReadAllText($Path)
        if ($raw -notmatch '^\s*\[') { return @() }
        $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        $names = [Collections.Generic.List[string]]::new()
        $seen = @{}
        foreach ($entry in @($parsed)) {
            if ($entry -isnot [string]) { continue }
            $clean = $entry.Trim()
            if (-not $clean -or $clean.Length -gt 80 -or $clean -match '[\x00-\x1F]') { continue }
            $key = $clean.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $names.Add($clean)
        }
        return $names.ToArray()
    } catch { return @() }
}

function Show-TwSupportPage {
    param([string]$SupportersPath = '')
    $ui.PageTitle.Text = Get-TwText 'support.title'
    $ui.PageHint.Text = Get-TwText 'support.pageHint'

    Add-TwHeader (Get-TwText 'support.whereHeader')
    $whereCard = New-TwCard 'SurfaceSelected'
    $whereCard.BorderBrush = Get-TwBrush 'Accent'
    $whereSp = [Windows.Controls.StackPanel]::new()
    $w1 = New-TwTextBlock ('• ' + (Get-TwText 'support.whereSign')) 14 'TextPrimary'
    $w1.Margin = New-TwThickness 0 0 0 6
    [void]$whereSp.Children.Add($w1)
    $w2 = New-TwTextBlock ('• ' + (Get-TwText 'support.whereDev')) 14 'TextPrimary'
    [void]$whereSp.Children.Add($w2)
    $whereCard.Child = $whereSp
    Add-TwContent $whereCard

    Add-TwHeader (Get-TwText 'support.methodsHeader')
    $methods = @(Get-TwDonationMethods)
    if (-not $methods.Count) {
        $emptyCard = New-TwCard 'SurfaceMuted'
        $emptyCard.Child = New-TwTextBlock (Get-TwText 'support.noMethods') 13.5 'TextSecondary'
        Add-TwContent $emptyCard
    } else {
        foreach ($method in $methods) {
            if ($method.Type -eq 'link') {
                $link = New-TwLinkButton $method.Title $method.Url
                $link.HorizontalAlignment = 'Left'; $link.Margin = New-TwThickness 0 3 0 3
                Add-TwContent $link
                continue
            }
            $card = New-TwCard
            $stack = [Windows.Controls.StackPanel]::new(); $card.Child = $stack
            $label = if ($method.Type -eq 'card') { Get-TwText 'support.card' } else { Get-TwText 'support.phone' }
            [void]$stack.Children.Add((New-TwTextBlock ($method.Title + ' · ' + $label) 14 'Accent' 'SemiBold'))
            $value = New-TwTextBlock (Format-TwMaskedNumber $method.Number) 17 'TextPrimary'
            $value.VerticalAlignment = 'Center'; $value.Margin = New-TwThickness 0 0 16 0
            $reveal = New-TwButton (Get-TwText 'support.show')
            $reveal.Tag = @{ Value = $value; Number = $method.Number; Open = $false }
            $reveal.Add_Click({
                param($sender, $e)
                $info = $sender.Tag
                $info.Open = -not $info.Open
                $info.Value.Text = if ($info.Open) { $info.Number } else { Format-TwMaskedNumber $info.Number }
                $sender.Content = if ($info.Open) { Get-TwText 'support.hide' } else { Get-TwText 'support.show' }
            })
            $copy = New-TwButton (Get-TwText 'support.copy'); $copy.Tag = $method.Number
            $copy.Add_Click({
                param($sender, $e)
                try {
                    Copy-TwSupportNumber $sender.Tag
                    $sender.Content = Get-TwText 'support.copied'
                } catch { [void](Show-TwMessage (Get-TwText 'support.clipboardError')) }
            })
            $row = New-TwRow @($value, $reveal, $copy); $row.Margin = New-TwThickness 0 6 0 0
            [void]$stack.Children.Add($row)
            if ($method.Note) { [void]$stack.Children.Add((New-TwTextBlock $method.Note 12.5 'Muted')) }
            Add-TwContent $card
        }
    }

    $supporters = @(Get-TwSupporters -Path $SupportersPath)
    if ($supporters.Count -gt 0) {
        Add-TwHeader (Get-TwText 'support.supportersHeader')
        Add-TwContent (New-TwTextBlock (Get-TwText 'support.supportersNote') 13 'TextSecondary')
        $supCard = New-TwCard
        $wrap = [Windows.Controls.WrapPanel]::new()
        foreach ($supName in $supporters) {
            $b = New-TwBadge $supName 'SurfaceSecondary' 'TextPrimary'
            $b.Margin = New-TwThickness 0 4 8 4
            [void]$wrap.Children.Add($b)
        }
        $supCard.Child = $wrap
        Add-TwContent $supCard
    }
}

function Test-TwStarPromptDue($Result) {
    if (-not $Result -or -not $Result.Success -or [int]$Result.Applied -le 0) { return $false }
    if ($script:TwSettings.starPromptDismissed) { return $false }
    if ($script:StarPromptPending) { return $false }
    return $true
}

function Set-TwStarPromptDismissed {
    $script:TwSettings.starPromptDismissed = $true
    $script:StarPromptPending = $false
    if (-not $SelfTest) {
        try { Save-TwSettings } catch {}
    }
}

function New-TwStarPromptCard([scriptblock]$OnDismiss = $null) {
    $repo = Get-TwReleaseRepo
    $repoUrl = if ($repo) { "https://github.com/$repo" } else { '' }
    $card = New-TwCard 'SurfaceSelected'
    $card.BorderBrush = Get-TwBrush 'Accent'
    $dock = [Windows.Controls.DockPanel]::new()
    $btns = [Windows.Controls.StackPanel]::new(); $btns.Orientation = 'Horizontal'; $btns.VerticalAlignment = 'Center'
    $btnOpen = New-TwLinkButton (Get-TwText 'star.open') $repoUrl
    $btnOpen.Tag = $repoUrl
    $btnOpen.Add_Click({
        Set-TwStarPromptDismissed
    })
    $btnDismiss = New-TwButton (Get-TwText 'star.dismiss')
    $btnDismiss.Margin = New-TwThickness 8 0 0 0
    $btnDismiss.Tag = @{ Card = $card; Callback = $OnDismiss }
    $btnDismiss.Add_Click({
        param($sender, $e)
        Set-TwStarPromptDismissed
        $sender.Tag.Card.Visibility = 'Collapsed'
        if ($sender.Tag.Callback) { & $sender.Tag.Callback }
    })
    [void]$btns.Children.Add($btnOpen)
    [void]$btns.Children.Add($btnDismiss)
    [Windows.Controls.DockPanel]::SetDock($btns, 'Right')
    [void]$dock.Children.Add($btns)
    $txt = New-TwTextBlock (Get-TwText 'star.prompt') 13.5 'TextPrimary'
    $txt.VerticalAlignment = 'Center'; $txt.Margin = New-TwThickness 0 0 12 0
    [void]$dock.Children.Add($txt)
    $card.Child = $dock
    return $card
}

function Show-TwAbout {
    $ui.PageTitle.Text = Get-TwText 'nav.about'
    $ui.PageHint.Text = (Get-TwText 'about.version') -f $script:TwVersion
    $repo = Get-TwReleaseRepo
    $repoUrl = if ($repo) { "https://github.com/$repo" }
    $issues = if ($repo) { "$repoUrl/issues" }
    $links = @((New-TwLinkButton (Get-TwText 'about.repo') $repoUrl), (New-TwLinkButton (Get-TwText 'about.issues') $issues))
    Add-TwContent (New-TwRow $links)
    if (-not $repo) { Add-TwContent (New-TwTextBlock (Get-TwText 'about.placeholder') 12.5 'Muted') }
    Add-TwHeader (Get-TwText 'about.principles')
    foreach ($key in 'about.guard','about.privacy','about.undo') {
        $card = New-TwCard
        $card.Child = New-TwTextBlock (Get-TwText $key) 14 'TextPrimary'
        Add-TwContent $card
    }
    Add-TwHeader (Get-TwText 'about.thanks')
    Add-TwContent (New-TwTextBlock (Get-TwText 'about.contributors') 14 'TextSecondary')
}
