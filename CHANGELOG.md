# Changelog

## Unreleased

## v3.0.2 — 2026-12-15

### Fixes

- **Start.bat:** after you choose **Run** once, it removes the "downloaded from the internet" mark (Mark of the Web) from itself only, so Windows no longer shows the **Unknown publisher** warning on every start. This is what unticking **Always ask before opening this file** in that warning does. No other file in the folder is touched, and the scripts keep their mark.
- **README:** new step to unblock the ZIP before extracting (EN, RU, KK), an explanation of the warning, and "never weakens" wording for the anti-cheat guard.

## v3.0.1 — 2026-12-15

### Fixes

- **Programs (`winget`):** read stdout and stderr at the same time. A full stderr pipe could hang the installed-apps scan or an install, and the 15-second scan timeout now also applies when `winget` stops responding.
- **Programs (`winget`):** `Invoke-TwWingetInstall` no longer overwrites PowerShell's automatic `$args` variable.
- **Emergency undo:** `Win11Tweaker-Undo.ps1` recreates a registry key deleted after the snapshot before restoring its value. `New-Item` is limited to literal `HKCU:`/`HKLM:` paths and covered by the AST allowlist test.
- **Results:** the Metric column is wide enough for its labels instead of breaking words such as "Processes".
- **PC Check:** boot slowdown counts read naturally in EN, RU, ES and PT-BR (`2× this month` instead of `1 times this month`).

### Documentation

- README: summary of what sets the app apart, demo GIF, release and CI badges, and an English comparison table. The Russian table moved to `docs/Comparison.ru.md`.

## v3.0.0 — 2026-12-15

### Stage 12 — Laptop (v3.0.0)

- Add opt-in **Battery mode** in Settings (shown only on laptops where `DeviceType = Laptop`): choose Windows power plans for battery and AC from `powercfg /list` and switch them automatically via a non-elevated per-user Task Scheduler event trigger (`Microsoft-Windows-Kernel-Power`, Event ID 105) running only `powercfg /setactive <guid>`, with foreign-task protection and missing-event fallback.
- Add **Graphics driver** diagnostics to **PC Check** (`Win32_VideoController`): flags drivers older than 12 months with click-only official HTTPS driver links for NVIDIA, AMD, and Intel (never downloads anything) and applies zero score penalty when the driver date is unknown.
- Bump version to `3.0.0` and update documentation.

### Stage 11 — New PC

- Add opt-in **Programs** page powered by Microsoft `winget` (`wingetEnabled`, off by default) with a curated catalog of verified exact IDs (`config/apps.json`, no arbitrary ID input), shared draft/`ApplyBar` integration, single license confirmation dialog, background installation with progress, and App Installer Store link when `winget` is missing.
- Add the 5-step **New laptop in 10 minutes** wizard (Before metrics → Mode → Programs → Cleanup → Summary), with every step skippable and a post-reboot prompt to capture After metrics.
- Add **Emergency undo** (`Save undo script to Desktop` on Backup & Restore): generates `Win11Tweaker-Undo.ps1` from the latest `snapshot.json` containing only explicit allowlisted/Guard-checked `Set-ItemProperty`, `Remove-ItemProperty`, and `Set-Service` commands with admin check and confirmation prompt.
- Add **Save image** on Results: exports a 1200×630 PNG Before → After result card via `RenderTargetBitmap` with no personal data.
- Upgrade **Support** into a dedicated page explaining where donations go, masked/copyable methods from `config/donate.json`, optional `config/supporters.json` (hidden when absent; `config/supporters.example.json` in git), and a one-time subtle GitHub star prompt after the first successful apply.

### Stage 10 — Audience

- Split monolithic `app/Lang.ps1` into per-locale files under `app/lang/*.ps1` with lazy loading (`en` + active locale), unified `$script:TwLanguages` registry, and zero hardcoded language lists.
- Add five new languages — `es`, `pt-BR`, `de`, `tr`, and `zh-CN` (8 languages total, 100% key and placeholder parity), locale auto-detection in `Get-TwDefaultLanguage`, CJK fallback font (`Microsoft YaHei UI`), machine-translation notice linking to `CONTRIBUTING.md`, and `tr-TR` Turkish-I culture safety.
- Add live `system` / `dark` / `light` + Windows High Contrast themes (`DynamicResource`, WCAG ≥ 4.5:1 light palette), keyboard navigation (`Tab`, `Space`/`Enter`, `Ctrl+F`, `Esc`), `AutomationProperties.Name` across interactive controls, and responsive layout checks at 1000×680 and 150% scale.
- Add the **Simple PC** (`simple`) preset for seniors and children with Basic ad/tip removal tweaks and the new `ui.textscale` (`TextScaleFactor = 125`) tweak, plus a dedicated First-Run Wizard card and updated `docs/Windows10.md`.

## v2.3.0 — 2026-12-15

### PC Check (read-only diagnostics and guided fixes)

- Add the **PC Check** (`health`) page first in the **Optimization** group (visible in both Basic and Advanced modes) with a single background read-only scan, 10-minute result cache with timestamp, a transparent 0–100 score with an expandable "How it is calculated" module breakdown (modules without data never lower the score), and guided actions (Fix -> pending draft, Open Cleanup/Startup, Preview-backed mass restore).
- Add **What slows down startup**: parses `Microsoft-Windows-Diagnostics-Performance/Operational` Events 100–110 over the last 30 days by XML `EventData` field names, groups top-5 slowdowns with average impact and count, offers disabling matched non-protected startup items via the existing Startup mechanism, explains driver/service delays without mutating them, and handles non-admin access denial and empty logs honestly.
- Add **Disk health**: reads `Get-PhysicalDisk` and `Get-StorageReliabilityCounter` (displaying only metrics reported by the drive), evaluates wear, temperature, and read/write error verdicts against documented threshold constants, handles drives without SMART details, and flags system drives under 10% free space with an estimated savings preview from `Get-TwCleanupSummary`.
- Add **Anti-cheat readiness**: shows the factual state of Secure Boot (`Confirm-SecureBootUEFI` with non-admin/Legacy BIOS handling), TPM, VBS/HVCI, DEP, Defender real-time protection, and guarded anti-cheat services (FACEIT, Vanguard, EasyAntiCheat, BattlEye) alongside click-only HTTPS links to official requirement pages, without fabricating a ready/not-ready verdict or changing security settings automatically.
- Add **Other optimizer traces**: detects disabling foreign registry policies (`NoAutoUpdate`, `DisableAntiSpyware`, `DisableRealtimeMonitoring`, `EnableSmartScreen`, etc.), disabled core guarded services (`wuauserv`, `BITS`, `DoSvc`, Defender/Firewall/Store services), and missing Microsoft Store (Microsoft guide link only, no auto-reinstall), excluding Win11 Tweaker's own catalog, `TwAllowedWuPolicies`, and `applied.json`, and adds a strict allowlisted `RestoreDefaults` operation in `app/Changes.ps1` gated by `Start-TwPreview` and mandatory `Protect-TwBatch`.

## v2.2.0 — 2026-12-15

### One-button batch apply and draft mode

- Queue tweak switches into a persistent pending draft (`$script:Pending`) instead of opening a confirmation dialog on every click; highlight pending switches with an accent outline and "Will be enabled / Will be disabled" labels, preserved across page navigation, search, filters, language and Basic/Advanced switches, and state refresh.
- Add a sticky `ApplyBar` footer showing change count, aggregated restart requirement, an inline expandable "What will change" list, **Cancel all**, and **Apply (N)** (hidden in read-only mode).
- Apply all pending changes in a single background job with `Protect-TwBatch` for multi-tweak or Appx batches, one risk confirmation dialog only when risky tweaks (`Appx`, `ConfirmOnly`, `Caution`/`Security`, or `game.powerthrottle` without `.exe`) are staged, and a top-of-page result banner with failure details and log access.
- Remove automatic File Explorer restarts inside `Invoke-TwTweakList`; aggregate restart needs (`Reboot > Logoff > Explorer > None`), offer an Explorer restart button in the result banner, prompt once for Reboot/Logoff with **Now / Later**, and persist deferred restarts in `history\pending-restart.json` keyed to `Win32_OperatingSystem.LastBootUpTime` so the banner clears automatically after a real reboot.
- Stage Modes and Recommendations into the same pending draft instead of opening preview modals, keep full preview dialogs for mass/risky operations (Revert all, Snapshot restore, Drift restore, Profile import), and prompt once with **Apply and close / Close without applying / Cancel** when closing the window with unapplied changes.

## v2.1.1 — 2026-12-14

- Show file extensions is a Basic, recommended tweak again. It helps ordinary users spot malware disguised as documents or photos, such as `photo.jpg.exe`. It no longer restarts File Explorer automatically.

## v2.1.0 — 2026-12-14

### Plain-language UX and Windows 11 UI

- Add Basic / Advanced experience levels (`experience` in `settings.json`, default `basic`) with a selector in Settings and a new Step 2 in the First-Run Wizard (Language → Experience Level → Mode → Review).
- Classify all 126 tweaks with `Level = 'Basic' | 'Advanced'` (32 Basic, 94 Advanced) and enforce strict `Test-TwCatalog` rules forbidding `Basic` for non-Safe, Appx, ConfirmOnly, or NoPreset tweaks.
- In Basic mode: show only Basic tweaks in lists and search, hide Services / Scheduled Tasks / Move Folders / O&O ShutUp10++ from navigation, collapse the bottom log behind a toggle button, scope Recommendations to Basic tweaks, and skip Advanced preset tweaks with a muted "Skipped: advanced only" note in previews.
- Add plain-language `what` and `affects` descriptions (≤ 160 chars, jargon-free) for all 126 tweaks, 12 cleanup items, and 12 repair items in RU, EN, and KK; show them on cards with an expandable Details panel and at most 2 neutral badges.
- Upgrade Cleanup: automatic background size calculation with a 5-minute cache, expandable "What will be deleted" target paths using environment variables (`%TEMP%`, `%LOCALAPPDATA%`, etc.), and a sticky bottom bar summarizing selected count and estimated freed space (with Danger items off by default and highlighted in yellow).
- Remove "Revert all" from the top bar and move it into a dedicated Danger Zone card on Backup & Restore with double confirmation; place "Apply recommendations" as the primary action on Modes and Overview; simplify the top bar to Title, Search, Language, and Refresh.
- Add proportional `PreviewMouseWheel` smooth scrolling (`0.4 px` per wheel delta, matching ~48 px per mouse notch and smooth precision touchpad input) with nested `ScrollViewer` edge handoff across all pages and dialogs.
- Refresh the interface to a neutral dark Windows 11 design system (`#1C1C1C` / `#272727` / `#2F2F2F` / `#3A3A3A` / `#4CC2FF` / `#0067C0`) in `app/UI.xaml`, moving color brushes out of code into XAML resources, removing emoji/symbol clutter and uppercase group headers, replacing colored `%` pills with thin progress bars, grouping long lists (> 10 items) with dividers, and unifying dialog and keyboard-focus button states.
- Add read-only `-SelfTest -Screenshot <dir>` CLI mode rendering PNGs (1240×800) via `RenderTargetBitmap` for `ru`/`en` and `basic`/`advanced` without system or config writes.
- Pass the level and plain-language fields from the background state worker to the window, so Basic mode lists tweaks in real runs. A static check guards the projection.

## v2.0.0 — 2026-12-14

### Release and quality

- Expand the catalog to 126 tweaks. Update the Windows 10 matrix and check every ID.
- Show startup errors and LanguageMode before translation loading in the GUI. Keep CLI failures on the error stream with exit code 1.
- Read the app and package version from `app/Version.ps1`. Build a runtime-only ZIP and SHA256SUMS.txt. Require explicit opt-in and complete validation for a local donation file.
- Measure a second full refresh separately from startup. Exercise all 12 repair handlers with mocks.
- Check app, tools and tests in Windows PowerShell 5.1 CI. Add release fixtures, a dated comparison, contributor and security guidance, and issue and pull request templates.

### Languages, support and startup

- Add a Kazakh translation, kk-* detection, RU/EN/KK selection in the wizard and main window, and CLI -Language kk. Check every translation and format placeholder.
- Add About with version, MIT license, project principles, credits and links based on config/app.json.
- Show optional support controls only with valid config/donate.json entries. Mask numbers, validate Luhn and +7 phone numbers and open HTTPS links only on click. Ship placeholders by default.
- Limit reminders to successful GUI applications, at least 30 days apart, with a lifetime cap of three per settings file. Persist opt-out and keep manual access independent.
- Recognize the current user's drift task after relocation. Repair its action on enable and protect unrelated tasks. Ignore malformed applied.json with a warning so backups can proceed.
- Localize CLI preview markers, correct NVIDIA answer ID 5157 and test every custom preview handler, including a missing-handler fixture.
- Load preferences in the initial refresh worker while WPF builds the layout. Log refresh phases and add -SelfTest -VisibleStartup alongside the hidden -MeasureStartup benchmark.
- Test support settings with disposable fixtures. Scan tracked files and the Git index for payment numbers.

### Preview, recovery and monitoring

- Remove quality-update deferral from Guard's allowlist. Keep MPO, VRR and Downloads grouping manual-only and document their limits in [Myths](docs/Myths.md).
- Measure refresh phases with Stopwatch. Use a lightweight first frame and overlap package and task discovery with catalog, hardware and protection checks.
- Preview individual and batch changes, including mode selection, the wizard, drift repair and snapshot restore. Compare the plan again before writing. Add read-only CLI -WhatIf for -Apply, -Preset and -Revert with optional JSON.
- Add Results with local boot, memory, process, service, startup and Temp snapshots. Compare any two samples and export an aggregate Markdown table.
- Track successful changes and show drift at startup. Offer an optional current-user Task Scheduler notification after Windows Update. Repairs always require review.
- Share the selected mode, add-ons and tweak IDs as .w11t.json. Validate schema, conflicts, the local catalog and Guard before staging imports.
- List dated backup modes and restore catalog settings through a protected batch. Never execute exported registry files. Legacy backups use recorded states and defaults where precise values are unavailable.
- Add optional retention in days, off by default. Keep the newest backup, incomplete legacy backups and directories with unrelated files.
- Add an opt-in GitHub release check, disabled by default. Configure owner and repo in config/app.json. Only release metadata is requested, at most once per seven days. No automatic download or installation.
- Test dry runs, hostile profiles, drift, metrics, snapshot recovery and retention in isolated fixtures. Simulate GitHub and Task Scheduler without network or system changes.

### File safety and performance

- Protect the relocation hierarchy with explicit NTFS permissions. Copy security with robocopy, compare DACLs down to individual files and refuse broad write grants before creating a junction.
- Remove the shared Windows Temp cleanup option. Check paths and delete by verified file handle while holding parent directories open. Leave empty folders in place.
- Paint the main WPF window before loading translations, the catalog, page resources or Steam detection. Read packages and scheduled tasks alongside the protection checks.
- Exercise NTFS permissions, rollback, junctions and stale cleanup entries in isolated test folders.

### Platform support and modes

- Detect Windows edition, architecture, build and hardware once per session. Show them in Overview and include them in JSON status.
- Add build limits, OS, impact, restart requirements, tags and localized explanations for the initial 84 tweaks. Validate metadata in Guard before use.
- Filter unsupported settings on Windows 10 and 11. Use Windows 10 variants for Start, Aero Shake, recent files, bundled apps and Phone Link. Include the two recorded Windows 10 app selections in batch rollback.
- Load WPF controls after the first frame and build pages on demand. Run status discovery in the background with one package, task and service query per refresh.
- Log startup timings and add a read-only startup measurement. Test build eligibility on simulated 19045, 22631 and 26100 systems.
- Add 10 optimization modes (`app/Presets.ps1`) with Guard/Security filtering, primary + add-on combining, conflict blocking, custom mode persistence and hardware/gaming auto-suggestion.
- Add a 3-step First-Run Wizard (language, mode cards with suggestion badge, tweak preview and protected batch apply) and place the Modes page first in navigation; show active mode and completion percentage in Overview.
- Add read-only `-ListPresets` and batch `-Preset` CLI flags, skip admin-only NTFS relocation ACL checks cleanly in `tests/Check.ps1` without elevation, and expand preset/suggestion tests.

## v1.0.0

First public release.

- Browse Windows 11 settings in English or Russian and inspect their current state in WPF or Windows PowerShell 5.1.
- Save language and drive preferences locally. Use a per-user data folder when the program folder is read-only.
- Detect local Steam libraries, supported settings, installed packages and eligible fixed NTFS drives.
- Check registry, task and service changes against Guard. Defender actions only enable protection.
- Require a restore point and backup for batch operations. Review file deletion in a confirmation dialog.
- Validate folder copies and junction ownership before switching paths. Restore moved folders through the Move page.
- Review an optional O&O privacy profile separately from the recommended settings.
- Include static checks and a Windows CI workflow for the catalog, language keys and WPF window.
