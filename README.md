# Win11 Tweaker

![Windows 10 and 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4)
![PowerShell](https://img.shields.io/badge/Windows_PowerShell-5.1-23568B)
![WPF](https://img.shields.io/badge/UI-WPF-5753A3)
![Languages](https://img.shields.io/badge/languages-EN_%7C_RU-24735C)
[![MIT](https://img.shields.io/badge/license-MIT-53606B)](LICENSE)

Inspect Windows 10 and 11 settings, review recommendations and change individual options from a desktop window or Windows PowerShell. The app reads the current state each time you refresh. The catalog includes 84 tweaks, 12 cleanup categories and 12 relocation options. Availability depends on your PC.

> **Use at your own risk.** Save your work and keep independent backups. Changes can restart File Explorer, affect notifications and change system policies. Disk cleanup permanently deletes files. Restore points and registry exports cannot recover deleted files or guarantee recovery of application data.

[Quick start](#quick-start) · [CLI](#command-line) · [Rollback](#rollback) · [По-русски](#по-русски)

<!-- Screenshot placeholder. Add a redacted docs/screenshot.png before enabling this image.
![Win11 Tweaker overview](docs/screenshot.png)
-->

## Requirements

- Windows 10 (target build 19045) or Windows 11 with Windows PowerShell 5.1 and WPF. See the [Windows 10 catalog matrix](docs/Windows10.md). Features and policy support vary by build and edition.
- Administrator rights to change system settings. Start in read-only mode to inspect a PC without requesting elevation.
- A second fixed NTFS drive for relocation. O&O ShutUp10++ is optional.
- No extra PowerShell modules for the app. Development checks use Python and CI installs PSScriptAnalyzer separately.

## Quick start

1. Extract the release to a local folder. Keep `Start.bat`, `app` and `config` together. Review the scripts before running them.
2. Open Windows PowerShell in that folder. Run the two read-only checks below.
3. Open `Start.bat` and review the Windows UAC prompt. To browse without elevation, run `& .\app\Tweaker.ps1` from a normal Windows PowerShell window.
4. Review the recommendations. A switch takes effect immediately unless it asks for confirmation. Use **Refresh** to reread the system state.

```powershell
& .\app\Tweaker.ps1 -SelfTest
& .\app\Tweaker.ps1 -Status
```

If Windows marked the files as downloaded, inspect them first. Unblock only the scripts you trust. Respect managed-device policies.

## Features and categories

| Page | What you can review or change |
| --- | --- |
| Overview | OS build, CPU, memory, GPUs, available space and protection status |
| Security | File extensions, AutoPlay and explicit actions to enable Defender protection |
| Performance | Window effects, startup delay, background apps, hibernation and supported power modes |
| Gaming | Game Mode, recording, mouse settings, GPU scheduling and CS2 graphics preference when detected |
| Privacy | Diagnostic data policies, advertising, activity history and search suggestions |
| Interface | Start, taskbar, context menus, widgets and themes |
| File Explorer | Navigation pane, file visibility, folder layout and long paths |
| Services and scheduled tasks | Selected startup modes and diagnostic tasks. Missing items show as unavailable. |
| Apps | Confirmed current-user package removal with a local registration source. OneDrive has a startup switch. |
| Startup | Run entries, startup folders and sign-in tasks |
| Cleanup | Estimate space, review selected categories and confirm file deletion |
| Move folders | Select a destination, move supported folders and restore them to their original location |
| O&O ShutUp10++ | Review and explicitly import the optional privacy profile |
| Backup and restore | Create a restore point, export registry keys and inspect logs |

### Language and local files

The first run uses Russian for Russian and Kazakh UI cultures and English otherwise. The header button switches languages. The CLI uses the same saved language. `-Language en` or `-Language ru` overrides it for one invocation.

The app stores `language`, `targetDrive` and `logDir` in `config/settings.json`. It uses `logs/` and `backups/` beside the launcher when writable. Otherwise it uses `%LOCALAPPDATA%\Win11Tweaker`. Keep the data folder, including `config/moves.json`, until you have restored any moved folders. Avoid sharing these files. The read-only checks do not create them.

### File cleanup

Use Disk Cleanup (cleanmgr) or Storage Sense for the shared Windows Temp directory. File cleanup checks the root, parents and file before deletion. It skips links, read-only files, files with multiple hard links and paths that cannot be verified. Empty folders remain in place.

### Moving folders

The initial target is the fixed, non-system NTFS volume with the most free space. Choose another eligible volume in **Move folders**. If there is none, the page explains why moving is unavailable. A folder must be on the system drive. Close applications first and back up personal projects separately.

The app checks for more than the folder size plus 10% of free space. It copies to the target's `Relocated` folder, verifies file counts, bytes and NTFS access rules, then switches the original path to a junction. These checks do not compare file contents byte for byte. To undo, select the moved item and choose **Restore selected**. If an operation stops, keep both copies and any `.tw-bak` directory until you have checked them. Do not delete a junction target manually.

The relocation root blocks inherited permissions. SYSTEM and Administrators have full control and the current user has Modify. The two Program Files parents grant Users only Read and Execute. The app stops if an existing parent has unexpected permissions, or if a file or folder would grant broad write access. It does not automatically rewrite an old relocation tree. An unverified copy can be retained for manual inspection even when the original path has been restored.

The Store and npm options change defaults for future installs or downloads. Use the game launcher to move installed games.

## Command line

Use Windows PowerShell 5.1 from the project folder. Run a single read-only mode per invocation.

```powershell
& .\app\Tweaker.ps1 -Language en -SelfTest
& .\app\Tweaker.ps1 -SelfTest -MeasureStartup
& .\app\Tweaker.ps1 -Status -Json | ConvertFrom-Json
```

The following examples **change the PC**. Run only the command you intend in an elevated window. Review available IDs with `-Status` first.

```powershell
& .\app\Tweaker.ps1 -RestorePoint -Backup
& .\app\Tweaker.ps1 -Apply sec.fileext
& .\app\Tweaker.ps1 -Revert sec.fileext
& .\app\Tweaker.ps1 -Apply Recommended
& .\app\Tweaker.ps1 -Revert All
& .\app\Tweaker.ps1 -Cleanup temp
& .\app\Tweaker.ps1 -Move dxcache
```

The optional startup test renders a hidden, disabled WPF window and reads real system state. It prints elapsed milliseconds for the first frame of the main window, control layout and first status refresh, then closes automatically. Times start inside the script and exclude process creation. Normal GUI sessions record the same timings in the local log. JSON status now includes system and hardware information. Review it before sharing.

Pass multiple IDs as one quoted comma-separated string. `-Log` specifies a log file for changes. Use `-TargetDrive` with a drive letter for a one-run override. Cleanup and `-Oosu` require interactive confirmation. Package removals are GUI-only. The app does not download software, send its own telemetry or update itself. Other applications and Windows services have their own network behavior.

## Anti-cheat safety

Guard checks catalog entries for protected registry settings, services and tasks. The app leaves Secure Boot, TPM, VBS, HVCI, DEP, IOMMU, SmartScreen, UAC and Windows Update protection in place. The two Defender actions only enable protection. Neither is recommended automatically. The status panel is informational. It cannot predict account eligibility, bans or compatibility with a particular game or anti-cheat release.

## Rollback

1. Use a switch again to restore its defined default. A default can differ from your previous custom value.
2. **Revert all** skips protected or excluded items including Defender, power, hibernation, Game Mode, GPU scheduling and most apps. On Windows 10, it re-registers locally retained packages recorded by `app.junk` and `app.phonelink`. Batch changes require a restore point and backup. If either fails, inspect the log before retrying.
3. Check the timestamped backup directory. Review individual `.reg` files before importing them. Service, task and state snapshots are references. You can also open Windows System Restore from the backup page.
4. Restore relocated folders on their own page. For removed apps, use the same switch to register a retained local package. If Windows removed that package, reinstall via Microsoft Store. This does not restore personal app data.
5. Export your existing O&O settings in O&O before import. Use that export to restore them separately.

## Myths

- **More tweaks always mean more FPS.** Results depend on the workload. Compare frame times under the same conditions before keeping a change.
- **Clearing caches always speeds up games.** Rebuilding shader caches can cause stutter. Shader cleanup is off by default.
- **A restore point is a file backup.** Keep independent copies of documents, saves and project files.

## FAQ

**Why does a setting show N/A?** The Windows build may be unsupported, or the app could not find the relevant software, hardware support or local state. Refresh after installing or updating a component.

**Where is O&O?** It is optional. The app checks the standard installation folder and `tools/OOSU10.exe`. See the [official O&O website](https://www.oo-software.com/shutup10). No installer or vendor executable is bundled. Inspect the supplied configuration before importing.

**Why did a batch stop?** Check System Protection, free space and the log folder. A managed policy may prevent changes. Do not disable security features to make a tweak work.

## Support

Open a [bug report](.github/ISSUE_TEMPLATE/bug_report.md) with the Windows build, PowerShell version, setting ID and redacted error text. Omit account names, paths, logs and backup files.

## Contributing

Keep Windows PowerShell 5.1 compatibility, the Guard checks, explicit rollback behavior and matching English and Russian translations. Save PowerShell scripts as UTF-8 with BOM and CRLF. Before submitting changes, run `python -I -B tests/check.py`, `& .\tests\Check.ps1` and `& .\app\Tweaker.ps1 -SelfTest`. The file safety tests create disposable directories and a junction under `tests` on a local NTFS drive. Test system changes only on a disposable Windows installation.

## По-русски

Распакуйте проект и проверьте исходники. В Windows PowerShell 5.1 из папки проекта выполните `& .\app\Tweaker.ps1 -SelfTest` и `& .\app\Tweaker.ps1 -Status`. Для просмотра без повышения прав запустите `& .\app\Tweaker.ps1`. Для изменений откройте `Start.bat`. Язык меняется кнопкой в заголовке.

Перед групповыми изменениями программа создаёт точку восстановления и резервную копию. Откат возвращает стандартные значения и пропускает защищённые пункты. Очистка удаляет файлы безвозвратно. Держите отдельную копию важных данных. Перенесённые папки возвращайте через «Перенос». Не удаляйте `config/moves.json` до возврата данных.

## License

The project uses the [MIT License](LICENSE). Third-party products belong to their respective owners.
