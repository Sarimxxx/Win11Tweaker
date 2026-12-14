# Contributing

Make one focused change per pull request. Use Windows PowerShell 5.1 Desktop, WPF and .NET Framework 4.x. Keep runtime code offline and free of third-party modules. The only app network request is the disabled-by-default release metadata check.

## Add a tweak

1. Check the target setting against `Test-TwCatalog`, `Test-TwProtectedValue` and `$script:TwGuardServices` in `app/Core.ps1`. Never relax Guard. Avoid boot, virtualization, security, anti-cheat and update protection changes. Defender actions can only enable protection.
2. Add a unique, stable ID to `$script:TwCatalog` in `app/Catalog.ps1`. Follow the existing `sec.fileext` entry below for a declarative registry tweak. Do not add this ID twice.

```powershell
@{ Id = 'sec.fileext'; Cat = 'security'; Rec = $true; Risk = 'Explorer'
   Os = 'Any'; MinBuild = 19041; MaxBuild = [int]::MaxValue; Impact = 'Comfort'; Reboot = 'Explorer'
   Why = (Get-TwText 'sec.fileext.why'); Tags = @('explorer', 'extensions')
   Name = (Get-TwText 'sec.fileext.name')
   Desc = (Get-TwText 'sec.fileext.desc')
   Reg = @(New-TwRegistrySpec $ADV 'HideFileExt' 0 1) }
```

| Field | Rule |
|---|---|
| `Id`, `Cat`, `Risk`, `Rec` | Use a known category and matching risk filter. Start with `Rec = $false`. |
| `Os`, `MinBuild`, `MaxBuild` | Use Any, Win10 or Win11 with inclusive integer bounds. Add a read-only `Available` probe for component dependencies. |
| `Impact` | FPS, Latency, Responsiveness, Privacy, Cleanliness, Battery or Comfort |
| `Reboot` | None, Explorer, Logoff or Reboot |
| `Name`, `Desc`, `Why`, `Tags` | Explain trade-offs in one line for Why. Supply a nonempty array of search terms and localized strings in `app/lang/*.ps1` for all supported languages with identical placeholders. |

3. Provide Test, Apply and Revert. The engine derives these from `Reg`, `Svc`, `Task` or `Appx`. In the example it compares with 0, writes 0 on apply and restores 1 on revert. A default may differ from the saved original. Use `$script:D` for a missing registry value. Custom handlers need read-only `Test` and explicit `Apply` and `Revert` blocks plus a matching `Get-TwExtraChanges` preview in `app/Changes.ps1`.
4. Keep the item reachable by Revert all. Exercise the snapshot path in `app/History.ps1`, and route batch writes through `Protect-TwBatch`. Never bypass restore point or backup failures. Review conflicts and exclusions before changing `app/Presets.ps1`.
5. Update `docs/Windows10.md` and the catalog counts and build fixtures in `tests/Check.ps1`. Test supported and unsupported builds, unchanged state, both directions, visible preview values, cancellation and rollback. Mock writes and assert that preview invokes zero setters. Include a failing Guard fixture and require an empty `@(Test-TwCatalog $script:TwCatalog)` for all locales. Add an Unreleased entry to `CHANGELOG.md`.

## Translations

UI strings live in per-language hashtables under `app/lang/<code>.ps1`, registered in `$script:TwLanguages` in `app/Lang.ps1`.
The primary languages (`ru`, `en`, `kk`) are maintained directly; additional languages (`es`, `pt-BR`, `de`, `tr`, `zh-CN`) started from machine translation and welcome native-speaker improvements.

To improve or add a translation:
1. Edit the corresponding `app/lang/<code>.ps1` file (keep UTF-8 with BOM and CRLF).
2. Keep every key and every format placeholder (`{0}`, `{1}`, ...) identical to `app/lang/en.ps1`.
3. Keep `*.what` and `*.affects` entries concise (up to 160 characters, no `{` placeholders) and plain-language.
4. Run `python -I -B tests/check.py` and `powershell.exe -NoProfile -File tests\Check.ps1` before opening a pull request.

## Local checks

```powershell
python -I -B tests/check.py
powershell.exe -NoProfile -File tests\Check.ps1
powershell.exe -NoProfile -STA -File app\Tweaker.ps1 -SelfTest
powershell.exe -NoProfile -STA -File app\Tweaker.ps1 -SelfTest -MeasureStartup
```

Use a local NTFS checkout. Fixtures create temporary trees below `tests`. Report every skip, especially ACL checks requiring elevation. Do real change testing only on a disposable VM with a snapshot. CI also checks `app`, `tests` and `tools` with PSScriptAnalyzer at Error severity.

Use Verb-TwNoun function names that do not shadow aliases. Keep PS1 files UTF-8 with BOM and CRLF. Use UTF-8 without BOM and CRLF for Markdown, XAML, JSON and CFG. Leave local state, logs, payment data and machine identifiers out of commits.

## Build locally

Set the release number only in `app/Version.ps1`. Run `powershell.exe -NoProfile -File tools\Build-Release.ps1` from the project root. The script writes the ZIP and `SHA256SUMS.txt` to `dist`. It refuses unexpected output files. Retain prior releases separately before changing versions.

The default ZIP includes the donation example only. `-IncludeDonate` explicitly embeds the local `config/donate.json`. Every entry must validate. Check the report and the ZIP before distribution. A failed build can leave a previous release in place. Never distribute an old archive after a failed run.
