# Changelog

## Unreleased

- Protect the relocation hierarchy with explicit NTFS permissions. Copy security with robocopy, compare DACLs down to individual files and refuse broad write grants before creating a junction.
- Remove the shared Windows Temp cleanup option. Check paths and delete by verified file handle while holding parent directories open. Leave empty folders in place.
- Paint the main WPF window before loading translations, the catalog, page resources or Steam detection. Read packages and scheduled tasks alongside the protection checks.
- Exercise NTFS permissions, rollback, junctions and stale cleanup entries in isolated test folders.

- Detect Windows edition, architecture, build and hardware once per session. Show them in Overview and include them in JSON status.
- Add build limits, OS, impact, restart requirements, tags and localized explanations for all 84 tweaks. Validate metadata in Guard before use.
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
