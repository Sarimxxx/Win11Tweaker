# Changelog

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
