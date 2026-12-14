#requires -Version 5.1
param([switch]$IncludeDonate)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# No recursive copy, staging directory or implicit inclusion of local files.
$files = @(
    'Start.bat','LICENSE','README.md','CHANGELOG.md',
    'docs/Myths.md','docs/Windows10.md','docs/screenshot.png',
    'config/app.json','config/apps.json','config/ooshutup10-claude.cfg','config/donate.example.json','config/supporters.example.json',
    'app/UI.xaml','app/Apps.ps1','app/Catalog.ps1','app/Changes.ps1','app/Cleanup.ps1','app/Core.ps1',
    'app/Health.ps1','app/History.ps1','app/Lang.ps1','app/Metrics.ps1','app/Mover.ps1','app/Options.ps1',
    'app/Presets.ps1','app/Profiles.ps1','app/Refresh.ps1','app/Repair.ps1','app/Settings.ps1',
    'app/Support.ps1','app/System.ps1','app/ToolsUI.ps1','app/Tweaker.ps1','app/Version.ps1',
    'app/lang/de.ps1','app/lang/en.ps1','app/lang/es.ps1','app/lang/kk.ps1','app/lang/pt-BR.ps1','app/lang/ru.ps1','app/lang/tr.ps1','app/lang/zh-CN.ps1'
)
if ($IncludeDonate) { $files += 'config/donate.json' }
foreach ($relative in @('app','app/lang','config','docs') + $files) {
    $item = Get-Item -LiteralPath (Join-Path $root $relative) -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked input: $relative" }
}
. (Join-Path $root 'app\Version.ps1')
if ($script:TwVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid release version' }
$name = "Win11Tweaker-v$script:TwVersion.zip"
$dist = Join-Path $root 'dist'
$zipPath = Join-Path $dist $name
$sumPath = Join-Path $dist 'SHA256SUMS.txt'

if ($IncludeDonate) {
    . (Join-Path $root 'app\Support.ps1')
    # Validate the exact bytes being archived. The UI normally skips bad entries.
    $donationBytes = [IO.File]::ReadAllBytes((Join-Path $root 'config\donate.json'))
    try {
        $raw = [Text.UTF8Encoding]::new($false,$true).GetString($donationBytes).TrimStart([char]0xFEFF)
        $entries = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        $valid = @(Get-TwDonationMethods -InputJson $raw)
        if (-not $valid.Count -or $valid.Count -ne @($entries).Count) { throw 'Invalid methods' }
    } catch { throw 'Invalid config/donate.json. Every entry must pass validation.' }
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
[void][IO.Directory]::CreateDirectory($dist)
if ((Get-Item -LiteralPath $dist -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked dist' }
foreach ($existing in Get-ChildItem -LiteralPath $dist -Force) {
    if ($existing.PSIsContainer -or $existing.LinkType -or $existing.Name -notin $name,'SHA256SUMS.txt') {
        throw 'Unexpected dist contents. Use a clean output directory.'
    }
}
$buffer = [IO.MemoryStream]::new()
try {
    $archive = [IO.Compression.ZipArchive]::new($buffer, [IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        foreach ($relative in $files) {
            if ($relative -eq 'config/donate.json') { $bytes = $donationBytes }
            else { $bytes = [IO.File]::ReadAllBytes((Join-Path $root $relative)) }
            $entry = $archive.CreateEntry($relative)
            $entry.LastWriteTime = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
            $stream = $entry.Open()
            try { $stream.Write($bytes,0,$bytes.Length) } finally { $stream.Dispose() }
        }
    } finally { $archive.Dispose() }
    [IO.File]::WriteAllBytes($zipPath,$buffer.ToArray())
} finally { $buffer.Dispose() }
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
[IO.File]::WriteAllLines($sumPath, [string[]]@("$hash  $name"), [Text.Encoding]::ASCII)
"Built $name ($($files.Count) files)"
"config/donate.json included: $([bool]$IncludeDonate)"
"SHA256 $hash"
