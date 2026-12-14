#requires -Version 5.1
# Keep the same keys and format placeholders in each language under app\lang\*.ps1.
# Only English (fallback) and the active language are loaded at runtime.
$script:TwLanguages = @(
    [pscustomobject]@{ Code = 'ru'; Name = 'Русский'; Display = 'Русский (RU)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $false }
    [pscustomobject]@{ Code = 'en'; Name = 'English'; Display = 'English (EN)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $false }
    [pscustomobject]@{ Code = 'kk'; Name = 'Қазақша'; Display = 'Қазақша (KK)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $false }
    [pscustomobject]@{ Code = 'es'; Name = 'Español'; Display = 'Español (ES)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $true }
    [pscustomobject]@{ Code = 'pt-BR'; Name = 'Português (Brasil)'; Display = 'Português (PT-BR)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $true }
    [pscustomobject]@{ Code = 'de'; Name = 'Deutsch'; Display = 'Deutsch (DE)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $true }
    [pscustomobject]@{ Code = 'tr'; Name = 'Türkçe'; Display = 'Türkçe (TR)'; Font = 'Segoe UI Variable, Segoe UI'; Machine = $true }
    [pscustomobject]@{ Code = 'zh-CN'; Name = '简体中文'; Display = '简体中文 (ZH-CN)'; Font = 'Segoe UI Variable, Microsoft YaHei UI, Segoe UI'; Machine = $true }
)
$script:TwStrings = @{}
$script:TwLangStrict = $false
$script:TwLangDir = Join-Path $PSScriptRoot 'lang'

function Get-TwLanguages {
    return $script:TwLanguages
}

function Get-TwLanguageInfo([string]$Code) {
    if (-not $Code) { return $null }
    foreach ($lang in $script:TwLanguages) {
        if ([string]::Equals($lang.Code, $Code, [StringComparison]::OrdinalIgnoreCase)) { return $lang }
    }
    return $null
}

function Resolve-TwLanguageCode([string]$Code) {
    $info = Get-TwLanguageInfo $Code
    if ($info) { return $info.Code }
    return ''
}

function Reset-TwLanguageCache {
    $script:TwStrings = @{}
}

function Import-TwLanguage([string]$Code) {
    if (-not $script:TwStrings.ContainsKey('en')) {
        $enPath = Join-Path $script:TwLangDir 'en.ps1'
        $script:TwStrings['en'] = & $enPath
    }
    $canonical = Resolve-TwLanguageCode $Code
    if (-not $canonical -or $canonical -ceq 'en') { return 'en' }
    if (-not $script:TwStrings.ContainsKey($canonical)) {
        $path = Join-Path $script:TwLangDir ($canonical + '.ps1')
        if ([IO.File]::Exists($path)) {
            $script:TwStrings[$canonical] = & $path
        } else {
            return 'en'
        }
    }
    return $canonical
}

function Get-TwText([string]$Key) {
    $raw = if ($script:TwSettings) { [string]$script:TwSettings.language } else { 'en' }
    $locale = Import-TwLanguage $raw
    $table = $script:TwStrings[$locale]
    $text = if ($table -and $table.ContainsKey($Key)) { $table[$Key] } else { $null }
    if (-not $text) {
        if ($script:TwLangStrict -or $locale -ceq 'en') { throw "[$locale] $Key" }
        $enTable = $script:TwStrings['en']
        $text = if ($enTable -and $enTable.ContainsKey($Key)) { $enTable[$Key] } else { $null }
        if (-not $text) { throw "[$locale] $Key" }
    }
    return $text
}

function Test-TwLanguage {
    $all = @{}
    foreach ($lang in $script:TwLanguages) {
        $code = $lang.Code
        $path = Join-Path $script:TwLangDir ($code + '.ps1')
        if (-not [IO.File]::Exists($path)) { throw "Missing language file: $code" }
        $data = & $path
        if ($data -isnot [hashtable] -or -not $data.Count) { throw "Invalid language table: $code" }
        $all[$code] = $data
        $script:TwStrings[$code] = $data
    }
    $enKeys = @($all['en'].Keys)
    foreach ($lang in $script:TwLanguages) {
        $code = $lang.Code
        $tbl = $all[$code]
        foreach ($key in $enKeys) {
            if (-not $tbl.ContainsKey($key) -or -not [string]$tbl[$key] -or -not ([string]$tbl[$key]).Trim()) {
                throw "[$code] $key"
            }
        }
        foreach ($key in $tbl.Keys) {
            if (-not $all['en'].ContainsKey($key)) { throw "[$code] extra $key" }
        }
    }
}
