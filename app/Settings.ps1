#requires -Version 5.1
# Read-only modes never probe for write access or persist auto-detected defaults.
function Get-TwTargetVolumes {
    $volumes = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3 AND FileSystem='NTFS'" -ErrorAction SilentlyContinue
    $volumes | Where-Object {
        $_.DeviceID -match '^[A-Z]:$' -and $_.DeviceID -ne $env:SystemDrive -and $null -ne $_.FreeSpace
    } | Sort-Object -Property @{ Expression = 'FreeSpace'; Descending = $true }, DeviceID
}

function Get-TwDefaultLanguage([string]$Culture) {
    if (-not $Culture) { return 'en' }
    $c = $Culture.Trim().ToLowerInvariant()
    if ($c -cmatch '^(ru|kk|es|de|tr)(-|$)') { return $Matches[1] }
    if ($c -cmatch '^pt(-|$)') { return 'pt-BR' }
    if ($c -cmatch '^zh-(cn|sg|hans)(-|$)') { return 'zh-CN' }
    return 'en'
}

function Get-TwTargetDrive($Volumes, [string]$Preferred) {
    $drives = @($Volumes | ForEach-Object { $_.DeviceID })
    if ($Preferred -match '^[a-z]:?$') {
        $id = $Preferred.Substring(0, 1).ToUpperInvariant() + ':'
        if ($drives -contains $id) { return $id }
    }
    if ($drives.Count) { return $drives[0] }
    return ''
}

function Set-TwLaunchOptions([string]$Language, [string]$TargetDrive) {
    if ($Language) {
        $resolvedLang = Resolve-TwLanguageCode $Language
        if (-not $resolvedLang) { throw ((Get-TwText 'cli.unknown') -f $Language) }
        $script:TwSettings.language = $resolvedLang
    }
    if ($TargetDrive) {
        $selected = $TargetDrive.Substring(0, 1).ToUpperInvariant() + ':'
        if ($selected -notin @($script:TwVolumes | ForEach-Object { $_.DeviceID })) { throw ((Get-TwText 'cli.drive') -f $selected) }
        $script:TwSettings.targetDrive = $selected
    }
}

function Set-TwDataPaths([string]$Root) {
    $script:TwDataRoot = $Root
    $script:TwConfigDir = "$Root\config"
    $script:TwSettingsFile = "$script:TwConfigDir\settings.json"
    $script:TwMoveManifest = "$script:TwConfigDir\moves.json"
    $script:TwLogDir = [IO.Path]::Combine($Root, $script:TwSettings.logDir)
    $script:TwBackupDir = "$Root\backups"
    $script:TwHistoryDir = "$Root\history"
    $script:TwAppliedFile = "$script:TwHistoryDir\applied.json"
    $script:TwPendingRestartFile = "$script:TwHistoryDir\pending-restart.json"
}

function Sync-TwCustomTweaks([object[]]$Catalog) {
    if (-not $script:TwSettings -or -not $Catalog -or -not $Catalog.Count) { return }
    $allowed = @{}
    foreach ($t in $Catalog) {
        if (-not $t.Id) { continue }
        if ($t.Risk -eq 'Security' -or $t.EnableOnly -or $t.NoPreset -or $t.ConfirmOnly -or $t.Appx) { continue }
        $allowed[$t.Id] = $true
    }
    $script:TwSettings.customTweaks = @(
        @(foreach ($id in @($script:TwSettings.customTweaks)) {
            if ($id -is [string] -and $allowed.ContainsKey($id)) { $id }
        }) | Select-Object -Unique
    )
}

function Get-TwSystemLightTheme {
    try {
        $v = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'AppsUseLightTheme' -ErrorAction Stop
        return ([int]$v -eq 1)
    } catch { return $false }
}

function Resolve-TwEffectiveTheme([string]$Setting, $SystemLight = $null, [bool]$HighContrast = $false) {
    if ($HighContrast) { return 'highcontrast' }
    if ($Setting -ceq 'light' -or [string]::Equals($Setting, 'light', [StringComparison]::OrdinalIgnoreCase)) { return 'light' }
    if ($Setting -ceq 'dark' -or [string]::Equals($Setting, 'dark', [StringComparison]::OrdinalIgnoreCase)) { return 'dark' }
    $isLight = if ($null -ne $SystemLight) { [bool]$SystemLight } else { Get-TwSystemLightTheme }
    if ($isLight) { return 'light' }
    return 'dark'
}

function Get-TwThemePalette([string]$EffectiveTheme) {
    if ($EffectiveTheme -ceq 'light') {
        return [ordered]@{
            BgBase           = '#F3F3F3'
            BgChrome         = '#EAEAEA'
            Card             = '#FFFFFF'
            CardHover        = '#F5F5F5'
            SurfaceSecondary = '#ECECEC'
            SurfaceHover     = '#E2E2E2'
            SurfaceMuted     = '#F7F7F7'
            SurfaceSelected  = '#E6F1FB'
            SurfacePressed   = '#DCDCDC'
            Line             = '#E5E5E5'
            TextPrimary      = '#1A1A1A'
            TextSecondary    = '#5D5D5D'
            Muted            = '#595959'
            Accent           = '#005FB8'
            PrimaryBg        = '#005FB8'
            PrimaryHover     = '#0052A1'
            PrimaryPressed   = '#004488'
            OnPrimary        = '#FFFFFF'
            Danger           = '#B42318'
            DangerBg         = '#FDECEC'
            DangerHover      = '#FAD4D4'
            DangerPressed    = '#F5BABA'
            Warning          = '#7A4F01'
            WarningBg        = '#FFF8E6'
            WarningBorder    = '#D9A300'
            Success          = '#166534'
        }
    }
    return [ordered]@{
        BgBase           = '#1C1C1C'
        BgChrome         = '#202020'
        Card             = '#272727'
        CardHover        = '#2F2F2F'
        SurfaceSecondary = '#2F2F2F'
        SurfaceHover     = '#383838'
        SurfaceMuted     = '#222222'
        SurfaceSelected  = '#28323B'
        SurfacePressed   = '#242424'
        Line             = '#3A3A3A'
        TextPrimary      = '#F3F3F3'
        TextSecondary    = '#C5C5C5'
        Muted            = '#9A9A9A'
        Accent           = '#4CC2FF'
        PrimaryBg        = '#0067C0'
        PrimaryHover     = '#1975C5'
        PrimaryPressed   = '#005A9E'
        OnPrimary        = '#FFFFFF'
        Danger           = '#E5484D'
        DangerBg         = '#361E20'
        DangerHover      = '#482528'
        DangerPressed    = '#2B1719'
        Warning          = '#F2C14E'
        WarningBg        = '#332B19'
        WarningBorder    = '#6B5623'
        Success          = '#6CCB5F'
    }
}

function Initialize-TwSettings([switch]$Writable, [switch]$DeferVolumes) {
    $fallback = Join-Path $env:LOCALAPPDATA 'Win11Tweaker'
    $script:TwVolumes = @()
    if (-not $DeferVolumes) { $script:TwVolumes = @(Get-TwTargetVolumes) }
    $script:TwSettings = [ordered]@{
        language = Get-TwDefaultLanguage ([Globalization.CultureInfo]::CurrentUICulture.Name)
        theme = 'system'
        experience = 'basic'
        targetDrive = Get-TwTargetDrive $script:TwVolumes ''
        logDir = 'logs'
        wizardCompleted = $false
        activePreset = ''
        addonPresets = @()
        customTweaks = @()
        powerThrottleExe = ''
        checkUpdates = $false
        supportReminders = $true
        supportShownCount = 0
        supportLastUtc = ''
        retentionDays = 0
        wingetEnabled = $false
        starPromptDismissed = $false
        pendingAfterMetrics = $false
        batteryModeEnabled = $false
        batterySchemeGuid = ''
        acSchemeGuid = ''
    }
    # Keep the manifest with the settings even when the next launch is elevated.
    $root = $script:TwRoot
    if (-not (Test-Path -LiteralPath (Join-Path $root 'config\settings.json')) -and
        -not (Test-Path -LiteralPath (Join-Path $root 'config\moves.json')) -and
        (Test-Path -LiteralPath (Join-Path $fallback 'config\settings.json'))) { $root = $fallback }
    Set-TwDataPaths $root
    if ([IO.File]::Exists($script:TwSettingsFile)) {
        try {
            $saved = [IO.File]::ReadAllText($script:TwSettingsFile) | ConvertFrom-Json -ErrorAction Stop
            if ($saved.language -is [string]) {
                $resolvedSavedLang = Resolve-TwLanguageCode $saved.language
                if ($resolvedSavedLang) { $script:TwSettings.language = $resolvedSavedLang }
            }
            if ($saved.theme -is [string]) {
                $tNorm = $saved.theme.ToLowerInvariant()
                if ($tNorm -cin 'system', 'dark', 'light') { $script:TwSettings.theme = $tNorm }
            }
            if ($saved.experience -is [string] -and $saved.experience -in 'basic', 'advanced') {
                $script:TwSettings.experience = $saved.experience.ToLowerInvariant()
            }
            if ($DeferVolumes -and $saved.targetDrive -match '^[A-Z]:$') {
                $script:TwSettings.targetDrive = $saved.targetDrive
            } else { $script:TwSettings.targetDrive = Get-TwTargetDrive $script:TwVolumes $saved.targetDrive }
            # Never use a relative traversal, UNC path or arbitrary absolute path from a downloaded config.
            if ($saved.logDir -is [string] -and $saved.logDir -match '^logs(?:[\\/]([a-z0-9_-]+))*$') {
                $script:TwSettings.logDir = $saved.logDir
            }
            if ($null -ne $saved.wizardCompleted -and $saved.wizardCompleted -is [bool]) {
                $script:TwSettings.wizardCompleted = $saved.wizardCompleted
            }
            if ($saved.activePreset -is [string] -and $saved.activePreset -match '^[a-z0-9_-]+$') {
                $script:TwSettings.activePreset = $saved.activePreset.ToLowerInvariant()
            }
            if ($null -ne $saved.addonPresets) {
                $script:TwSettings.addonPresets = @($saved.addonPresets | Where-Object { $_ -is [string] -and $_ -match '^[a-z0-9_-]+$' } | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)
            }
            if ($null -ne $saved.customTweaks) {
                $script:TwSettings.customTweaks = @($saved.customTweaks | Where-Object { $_ -is [string] -and $_ -match '^[a-z0-9._-]+$' } | Select-Object -Unique)
            }
            if ($saved.supportReminders -is [bool]) { $script:TwSettings.supportReminders = $saved.supportReminders }
            if ($null -ne $saved.supportShownCount) {
                # A damaged counter must not restart the reminder cycle.
                $script:TwSettings.supportShownCount = 3
                if (($saved.supportShownCount -is [int] -or $saved.supportShownCount -is [long]) -and
                    $saved.supportShownCount -in 0,1,2,3) { $script:TwSettings.supportShownCount = [int]$saved.supportShownCount }
            }
            if ($saved.supportLastUtc -is [string]) { $script:TwSettings.supportLastUtc = $saved.supportLastUtc }
            if ($saved.checkUpdates -is [bool]) { $script:TwSettings.checkUpdates = $saved.checkUpdates }
            if ($saved.wingetEnabled -is [bool]) { $script:TwSettings.wingetEnabled = $saved.wingetEnabled }
            if ($saved.starPromptDismissed -is [bool]) { $script:TwSettings.starPromptDismissed = $saved.starPromptDismissed }
            if ($saved.pendingAfterMetrics -is [bool]) { $script:TwSettings.pendingAfterMetrics = $saved.pendingAfterMetrics }
            if ($saved.batteryModeEnabled -is [bool]) { $script:TwSettings.batteryModeEnabled = $saved.batteryModeEnabled }
            if ($saved.batterySchemeGuid -is [string] -and $saved.batterySchemeGuid -cmatch '\A[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}\z') {
                $script:TwSettings.batterySchemeGuid = $saved.batterySchemeGuid.ToLowerInvariant()
            }
            if ($saved.acSchemeGuid -is [string] -and $saved.acSchemeGuid -cmatch '\A[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}\z') {
                $script:TwSettings.acSchemeGuid = $saved.acSchemeGuid.ToLowerInvariant()
            }
            if (($saved.retentionDays -is [int] -or $saved.retentionDays -is [long]) -and $saved.retentionDays -ge 0 -and $saved.retentionDays -le 3650) {
                $script:TwSettings.retentionDays = [int]$saved.retentionDays
            }
            if ($saved.powerThrottleExe -is [string] -and $saved.powerThrottleExe -match '^[A-Za-z]:\\[^"<>|*?]+\.exe$' -and $saved.powerThrottleExe -notmatch '(^|[\\/])\.\.([\\/]|$)') {
                $script:TwSettings.powerThrottleExe = $saved.powerThrottleExe
            }
        } catch { Write-Warning (Get-TwText 'settings.invalid') }
    }
    if ($script:TwCatalog) { Sync-TwCustomTweaks $script:TwCatalog }
    Set-TwDataPaths $root
    if (-not $Writable) { return }
    try {
        Initialize-TwDataFolders
    } catch {
        if ($root -eq $fallback) { throw }
        Set-TwDataPaths $fallback
        Initialize-TwDataFolders
        Write-Warning ((Get-TwText 'settings.fallback') -f $fallback)
    }
}

function Initialize-TwDataFolders {
    foreach ($dir in $script:TwConfigDir, $script:TwLogDir, $script:TwBackupDir) {
        [void][IO.Directory]::CreateDirectory($dir)
        $probe = Join-Path $dir ([IO.Path]::GetRandomFileName())
        $stream = [IO.File]::Open($probe, 'CreateNew', 'Write', 'None')
        try { $stream.Flush() } finally { $stream.Dispose(); [IO.File]::Delete($probe) }
    }
    Save-TwSettings
}

function Write-TwJson([string]$Path, $Value) {
    $temp = Join-Path (Split-Path -Parent $Path) ([IO.Path]::GetRandomFileName())
    try {
        $json = ConvertTo-Json -InputObject $Value -Depth 6 -ErrorAction Stop
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) {
            $noBackup = [System.Management.Automation.Language.NullString]::Value
            try { [IO.File]::Replace($temp, $Path, $noBackup) }
            catch [UnauthorizedAccessException] {
                # A restricted token can lack WRITE_DAC even for its own temporary files.
                # Ignore metadata merge failures only when both files already have identical access rules.
                $access = [Security.AccessControl.AccessControlSections]::Access
                $oldAcl = [IO.File]::GetAccessControl($Path, $access).GetSecurityDescriptorSddlForm($access)
                $newAcl = [IO.File]::GetAccessControl($temp, $access).GetSecurityDescriptorSddlForm($access)
                if ($oldAcl -cne $newAcl) { throw }
                [IO.File]::Replace($temp, $Path, $noBackup, $true)
            }
        }
        else { [IO.File]::Move($temp, $Path) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Test-TwBasicMode {
    return (-not $script:TwSettings -or $script:TwSettings.experience -ne 'advanced')
}

function Save-TwSettings {
    Write-TwJson $script:TwSettingsFile $script:TwSettings
}
