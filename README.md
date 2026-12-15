# Win11 Tweaker

![Windows 10 and 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4)
![PowerShell](https://img.shields.io/badge/Windows_PowerShell-5.1-23568B)
![WPF](https://img.shields.io/badge/UI-WPF-5753A3)
![Languages](https://img.shields.io/badge/languages-8_(EN|RU|KK|ES|PT--BR|DE|TR|ZH--CN)-24735C)
[![MIT](https://img.shields.io/badge/license-MIT-53606B)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/Sarimxxx/Win11Tweaker)](https://github.com/Sarimxxx/Win11Tweaker/releases/latest)
[![PowerShell checks](https://github.com/Sarimxxx/Win11Tweaker/actions/workflows/lint.yml/badge.svg)](https://github.com/Sarimxxx/Win11Tweaker/actions/workflows/lint.yml)

**A free Windows 10/11 optimizer that shows every change before it happens and can undo it.** No telemetry, no installer, no hidden downloads: a local Windows PowerShell 5.1 + WPF app you can read before you run it.

- **Preview first.** Each switch shows the current and the target value. Nothing changes until you press **Apply**.
- **Undo built in.** A restore point and a backup before every batch, dated snapshots, and a standalone emergency undo script.
- **Anti-cheat safe.** A guard never weakens Secure Boot, TPM, VBS/HVCI, Defender, UAC, Firewall or Windows Update protection.
- **PC Check.** A read-only 0–100 score: what slows your boot, drive health, anti-cheat components, and policies other "optimizers" left broken.
- **Measured, not promised.** Before/after samples of boot time, RAM, processes, services, startup entries and Temp size.
- **For everyone.** 8 languages, light/dark themes, a Basic level with plain-language descriptions, and a Simple PC mode for seniors and children.

![Win11 Tweaker demo: setup wizard, PC Check, tweak list with preview](docs/demo.gif)

Inspect Windows 10 and 11 settings, review recommendations and change individual options from a desktop window or Windows PowerShell. The app reads the current state each time you refresh. The catalog includes 127 tweaks (split into **Basic** and **Advanced** experience levels), 11 modes (including **Simple PC**), 12 cleanup categories, 12 relocation options, 12 repair and diagnostic actions, an opt-in curated **Programs** installer (`winget`), a **New laptop in 10 minutes** setup wizard, **Emergency undo** script export, live light/dark/system themes, and laptop **Battery mode** power plan switching. Availability depends on your PC.

> **Use at your own risk.** Save your work and keep independent backups. Changes can restart File Explorer, affect notifications and change system policies. Disk cleanup permanently deletes files. Restore points and registry exports cannot recover deleted files or guarantee recovery of application data.

[Download](#download) · [Comparison](#why-win11-tweaker) · [Quick start](#quick-start) · [Modes](#modes) · [CLI](#command-line) · [Rollback](#rollback) · [Русский](#русский) · [Қазақша](#қазақша)

## Download

[![Download Win11 Tweaker v3.0.2](https://img.shields.io/badge/Download-Win11Tweaker--v3.0.2.zip-2ea44f?style=for-the-badge&logo=windows)](https://github.com/Sarimxxx/Win11Tweaker/releases/download/v3.0.2/Win11Tweaker-v3.0.2.zip)

[All releases and SHA256](https://github.com/Sarimxxx/Win11Tweaker/releases/latest). Do not use the green **Code → Download ZIP** button: that is the source code for developers.

1. Click **Download** above and save `Win11Tweaker-v3.0.2.zip`.
2. Right-click the ZIP → **Properties** → tick **Unblock** at the bottom → **OK**. Then Windows will not warn about an unknown publisher.
3. Right-click the ZIP → **Extract All…** → choose a folder, for example `C:\Win11Tweaker`. Do not run the app from inside the ZIP.
4. Open the extracted folder and double-click **`Start.bat`**. Answer **Yes** in the Windows administrator prompt.
5. In the wizard choose a language and a mode, then **✓ Apply mode**. Read the list of changes and press **Confirm changes**. A restore point and a backup are created first. **Revert all** undoes the changes.

Skipped step 2? Windows shows **Open File – Security Warning: Unknown publisher**, because the app is not code-signed. Click **Run**: `Start.bat` then removes the "downloaded from the internet" mark from itself (only that file), so the warning appears only once. If SmartScreen appears instead, click **More info → Run anyway**. Without administrator rights the app opens in read-only mode.

## Why Win11 Tweaker

Check what will change, keep a local record, and see which settings change again after an update. A typical session starts with a Results snapshot, a mode preview and a protected batch. After restarting where required, take another snapshot and compare the two under the same workload.

Compared with each project's documentation as of **2026-12-14**. **?** means those sources did not confirm it, not that the feature is missing or worse. Language lists are examples. Versions and features change. [Русская версия таблицы](docs/Comparison.ru.md).

| Capability | Win11 Tweaker | WinUtil | Sophia Script | Win11Debloat | O&O ShutUp10++ | Optimizer |
|---|---|---|---|---|---|---|
| GUI | WPF | Tabbed window | Separate Wrapper | Yes | Yes | Yes |
| Modes | 11, including Simple PC and Custom | Minimal, Standard, Advanced | Wrapper presets | Default, settings import | Recommended settings | Automation templates |
| Windows 10 and 11 | Both, filtered by build | Current guide lists 11 only | Separate editions | Both | Both | Both |
| Anti-cheat guard for its catalog | Checks registry values, services and tasks | ? | ? | ? | ? | ? |
| Preview | Current and target value, CLI `-WhatIf` | Tweak view | Function picker in Wrapper | Review Changes | Descriptions and recommendations | ? |
| Before/after measurement | Six system metrics | ? | ? | ? | ? | ? |
| Drift check | At startup, CLI, optional task | ? | ? | ? | Monitoring in Premium | ? |
| Rollback | Revert all with exclusions, snapshots, emergency undo script | Undo for most tweaks | Restore default settings | Undo settings, apps separately | Reset individual settings | ? |
| Runs without extra downloads | Local ZIP | Quick Start downloads the script | Archive, some functions download files | ZIP run available | Portable | EXE, can download apps |
| UI languages | 8: EN, RU, KK, ES, PT-BR, DE, TR, ZH-CN | ? | Wrapper EN, DE, RU | EN, RU, DE and more | EN, RU, FR and more | 24 per README |

Rollback lists the documented scope. It does not imply recovery of every file or original value. The downloads row describes how each tool is delivered and started. Third-party network traffic was not measured.

- **Win11 Tweaker** — [guard and rollback](app/Core.ps1), [preview](app/Changes.ps1), [metrics](app/Metrics.ps1), [modes](app/Presets.ps1), [drift check](app/Options.ps1).
- **WinUtil** — [overview and Undo](https://winutil.christitus.com/), [requirements](https://github.com/ChrisTitusTech/winutil/blob/main/docs/src/content/docs/guides/getting-started.mdx), [launch](https://github.com/ChrisTitusTech/winutil).
- **Sophia Script** — [Windows 10 and 11 modules](https://github.com/farag2/Sophia-Script-for-Windows), [Wrapper](https://github.com/farag2/Sophia-Script-for-Windows/blob/main/Wrapper/README.md).
- **Win11Debloat** — [install and undo](https://github.com/Raphire/Win11Debloat), [Default](https://github.com/Raphire/Win11Debloat/wiki/Default-Settings), [Review Changes](https://github.com/Raphire/Win11Debloat/wiki/Importing-%26-Exporting-Configuration), [translations](https://github.com/Raphire/Win11Debloat/releases).
- **O&O ShutUp10++** — [vendor page, titled O&O ShutUp10](https://www.oo-software.com/en/shutup10), [version history](https://www.oo-software.com/en/shutup10/changelog).
- **Optimizer** — [interface, compatibility, languages and templates](https://github.com/hellzerg/optimizer).

![Win11 Tweaker main window: Modes page with the recommended Gaming mode](docs/screenshot.png)

## Requirements

- Windows 10 (target build 19045) or Windows 11 with Windows PowerShell 5.1 and WPF. See the [Windows 10 catalog matrix](docs/Windows10.md). Features and policy support vary by build and edition.
- Administrator rights to change system settings. Start in read-only mode to inspect a PC without requesting elevation.
- A second fixed NTFS drive for relocation. O&O ShutUp10++ is optional.
- No extra PowerShell modules for the app. Development checks use Python and CI installs PSScriptAnalyzer separately.

## Quick start

1. Compare `Get-FileHash -Algorithm SHA256 .\Win11Tweaker-v3.0.2.zip` with `SHA256SUMS.txt` from the same release. Extract the ZIP to a local folder. Keep `Start.bat`, `app` and `config` together. Review the scripts before running them.
2. Open Windows PowerShell in that folder. Run the two read-only checks below.
3. Open `Start.bat` and review the Windows UAC prompt. To browse without elevation, run `& .\app\Tweaker.ps1` from a normal Windows PowerShell window.
4. Select a language and mode in the wizard. Read the preview before confirming. Review each separate cleanup or repair prompt carefully. Use **Refresh** to reread the system state.

```powershell
& .\app\Tweaker.ps1 -SelfTest
& .\app\Tweaker.ps1 -Status
```

If Windows marked the files as downloaded, inspect them first. When you run `Start.bat`, it removes that mark from itself only. The scripts keep it and run with `-ExecutionPolicy Bypass`. Respect managed-device policies.

## Modes

| ID | Use it to review |
|---|---|
| `safe` | A small set of interface and privacy changes |
| `universal` | General desktop settings |
| `gaming`, `esports` | Game settings or a competitive play configuration |
| `responsive` | Interface responsiveness |
| `privacy` | Privacy settings and diagnostics |
| `laptop`, `lowend` | Battery-oriented settings or a lower-resource PC |
| `work` | A work environment |
| `simple` | Simple PC for seniors and children (no ads/tips + 125% text scale) |
| `custom` | Your saved selection |

The first mode is primary. Additional modes extend the selection. Duplicate IDs merge, unavailable settings are filtered out and conflicts block application. For example, `esports` conflicts with `gaming` and `laptop`. Inspect the suggested mode before applying. Importing a `.w11t.json` profile stages its selection for review. It cannot supply new scripts.

## Features and categories

Win11 Tweaker starts in **Basic** experience level by default so everyday users only see safe, reversible tweaks with plain-language explanations of what changes and what it affects. The read-only **PC Check** page inspects real Windows diagnostics — boot slowdowns over the last 30 days, drive health and free space, anti-cheat security components, and broken policies or disabled services left by other optimizers — and gives a transparent 0–100 score with guided fixes (staging tweaks in the draft or restoring Windows defaults through Preview with a restore point and backup). Tweak changes are queued in a draft and applied with a single **Apply** button. Advanced sections (Services, Scheduled Tasks, Move Folders, O&O ShutUp10++) and system-altering tweaks unlock when you switch to **Advanced** in the First-Run Wizard or Settings.

| Page | What you can review or change |
| --- | --- |
| PC Check | Read-only system diagnostics with a transparent 0–100 score, 10-minute cache, boot slowdowns, drive health, anti-cheat component status, GPU driver age with official vendor links, and foreign optimizer trace cleanup |
| Modes | Review a suggested mode, add-ons, conflicts and available tweaks (Advanced preset tweaks are automatically skipped in Basic mode) |
| Results | Compare boot time, process count, RAM, running services, startup entries and Temp size. Export a Markdown table or a 1200×630 PNG result card without personal data. |
| Programs | *(Opt-in)* Install popular official apps via Microsoft `winget` from a curated catalog of verified IDs, staged in the same draft with a single license confirmation |
| Repair | Inspect storage and reliability, generate reports or explicitly run diagnostics and repair tools |
| Overview | OS build, CPU, memory, GPUs, available space, protection status, one-click recommended actions, and the **New laptop in 10 minutes** wizard |
| Security | File extensions, AutoPlay and explicit actions to enable Defender protection |
| Performance | Window effects, startup delay, background apps, hibernation and supported power modes |
| Gaming | Game Mode, recording, mouse settings, GPU scheduling and CS2 graphics preference when detected |
| Privacy | Diagnostic data policies, advertising, activity history and search suggestions |
| Interface | Start, taskbar, context menus, widgets and themes |
| File Explorer | Navigation pane, file visibility, folder layout and long paths |
| Services and scheduled tasks | *(Advanced)* Selected startup modes and diagnostic tasks. Missing items show as unavailable. |
| Apps | Confirmed current-user package removal with a local registration source. OneDrive has a startup switch. |
| Startup | Run entries, startup folders and sign-in tasks |
| Cleanup | Automatic background size calculation, expandable list of deleted paths, sticky summary bar and confirmed deletion |
| Move folders | *(Advanced)* Select a destination, move supported folders and restore them to their original location |
| O&O ShutUp10++ | *(Advanced)* Review and explicitly import the optional privacy profile |
| Backup and restore | Create a restore point, export registry keys, save a standalone `Win11Tweaker-Undo.ps1` emergency rollback script to the Desktop, inspect logs and access the double-confirmed Danger Zone rollback |
| Settings | Experience level (Basic/Advanced), live System/Dark/Light theme (plus High Contrast), opt-in Programs (`winget`), laptop Battery mode power-plan auto-switching, drift task, and backup retention |

### Language and local files

Win11 Tweaker ships with 8 languages (**EN**, **RU**, **KK**, **ES**, **PT-BR**, **DE**, **TR**, **ZH-CN**) and auto-detects the initial language from your Windows UI culture (`ru`, `kk`, `es`, `pt-*` → `pt-BR`, `de`, `tr`, `zh-CN`/`zh-SG`/`zh-Hans*` → `zh-CN`, otherwise `en`). The header button switches languages live; `-Language <code>` overrides it for one CLI invocation. Themes (**System**, **Dark**, **Light**, plus automatic Windows High Contrast) switch without restarting.

The app stores `language`, `targetDrive` and `logDir` in `config/settings.json`. Local snapshots and drift records live in `history/`. It uses `logs/` and `backups/` beside the launcher when writable. Otherwise it uses `%LOCALAPPDATA%\Win11Tweaker`. Keep the data folder, including `config/moves.json`, until you have restored any moved folders. Avoid sharing these files. The read-only checks do not create them.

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
& .\app\Tweaker.ps1 -Language kk -ListPresets
& .\app\Tweaker.ps1 -Preset 'gaming,privacy' -WhatIf -Json
& .\app\Tweaker.ps1 -Apply Recommended -WhatIf
& .\app\Tweaker.ps1 -Revert All -WhatIf
& .\app\Tweaker.ps1 -DriftCheck -Json
```

`-WhatIf` supports one of `-Apply`, `-Preset` or `-Revert` per invocation. It cannot preview cleanup, relocation or repair. `-DriftCheck` reports previously applied settings that changed. The optional scheduled check can notify you after Windows Update. It never reapplies changes automatically.

The following examples **change the PC**. Run only the command you intend in an elevated window. Review available IDs with `-Status` first.

```powershell
& .\app\Tweaker.ps1 -RestorePoint -Backup
& .\app\Tweaker.ps1 -Apply sec.fileext
& .\app\Tweaker.ps1 -Revert sec.fileext
& .\app\Tweaker.ps1 -Apply Recommended
& .\app\Tweaker.ps1 -Preset 'gaming,privacy'
& .\app\Tweaker.ps1 -Revert All
& .\app\Tweaker.ps1 -Cleanup temp
& .\app\Tweaker.ps1 -Move dxcache
```

The optional startup test renders a hidden, disabled WPF window and reads real system state. It prints elapsed milliseconds for the first frame of the main window, control layout and full initial state. It then times a separate refresh and closes automatically. Use `-SelfTest -VisibleStartup` to see the window. Times start inside the script and exclude process creation. Normal GUI sessions record startup and phase timings in the local log. JSON status now includes system and hardware information. Review it before sharing.

Pass multiple IDs as one quoted comma-separated string. `-Log` specifies a log file for changes. Use `-TargetDrive` with a drive letter for a one-run override. Cleanup and `-Oosu` require interactive confirmation. Package removals are GUI-only. The app does not download software, send its own telemetry or update itself. Other applications and Windows services have their own network behavior.

### Network access

There is no app telemetry or automatic code download. An optional GitHub release check is off by default. It needs a configured `owner` and `repo` in `config/app.json` and requests release metadata at most once every seven days. The example placeholders keep it inactive. Opening an external link is a separate user action. Windows repair tools and other programs may use their own network connections.

## Anti-cheat safety

Guard checks catalog entries for protected registry settings, services and tasks. The app leaves Secure Boot, TPM, VBS, HVCI, DEP, IOMMU, SmartScreen, UAC, Windows Firewall and Windows Update protection in place. The two Defender actions only enable protection. Neither is recommended automatically. The status panel is informational. It cannot predict account eligibility, bans or compatibility with a particular game or anti-cheat release.

## Rollback

1. Use a switch again to restore its defined default. A default can differ from your previous custom value.
2. **Revert all** skips protected or excluded items including Defender, power, hibernation, Game Mode, GPU scheduling and most apps. On Windows 10, it re-registers locally retained packages recorded by `app.junk` and `app.phonelink`. Batch changes require a restore point and backup. If either fails, inspect the log before retrying.
3. Choose a dated backup and preview the restore plan. New snapshots preserve recorded registry, service and task values. Older backups can fall back to catalog defaults. The app does not execute registry exports. Retention is off by default. You can also open Windows System Restore from the backup page.
4. Restore relocated folders on their own page. For removed apps, use the same switch to register a retained local package. If Windows removed that package, reinstall via Microsoft Store. This does not restore personal app data.
5. Export your existing O&O settings in O&O before import. Use that export to restore them separately.

## Optimization myths

[Мифы оптимизации и ограничения ручных настроек](docs/Myths.md)

- **More tweaks always mean more FPS.** Results depend on the workload. Compare frame times under the same conditions before keeping a change.
- **Clearing caches always speeds up games.** Rebuilding shader caches can cause stutter. Shader cleanup is off by default.
- **A restore point is a file backup.** Keep independent copies of documents, saves and project files.

## FAQ

**Why does a setting show N/A?** The Windows build may be unsupported, or the app could not find the relevant software, hardware support or local state. Refresh after installing or updating a component.

**Where is O&O?** It is optional. The app checks the standard installation folder and `tools/OOSU10.exe`. See the [official O&O website](https://www.oo-software.com/shutup10). No installer or vendor executable is bundled. Inspect the supplied configuration before importing.

**Why did a batch stop?** Check System Protection, free space and the log folder. A managed policy may prevent changes. Do not disable security features to make a tweak work.

**What if startup fails?** Record the error and `LanguageMode`. Run `-SelfTest` from a console for details. On a managed device ask the administrator about script policy.

## Support the author

Report reproducible bugs with the Windows build, tweak ID and redacted error. Translations and tests on spare systems also help. Use the repository Security tab for private reports. Never post logs, profiles or backup files publicly.

The default package contains only `config/donate.example.json`. The support button appears with valid local methods. Before sending money verify the recipient independently. You can disable reminders in Settings. Support is optional and unlocks no features.

## Русский

**Как скачать и запустить**

1. [Скачайте Win11Tweaker-v3.0.2.zip](https://github.com/Sarimxxx/Win11Tweaker/releases/download/v3.0.2/Win11Tweaker-v3.0.2.zip). Все версии — на странице [Releases](https://github.com/Sarimxxx/Win11Tweaker/releases/latest). Зелёная кнопка **Code → Download ZIP** — это исходный код для разработчиков, она не нужна.
2. Правый клик по ZIP → **Свойства** → внизу поставьте галочку **Разблокировать** → **OK**. Тогда Windows не будет предупреждать о неизвестном издателе.
3. Правый клик по ZIP → **Извлечь все…** → выберите папку, например `C:\Win11Tweaker`. Не запускайте программу прямо из архива.
4. Откройте папку и дважды щёлкните **`Start.bat`** → **Да** в запросе администратора.
5. В мастере выберите язык и режим → **✓ Применить режим** → проверьте список изменений → **Подтвердить изменения**. Перед этим создаются точка восстановления и резервная копия. Кнопка **Откатить всё** возвращает изменения.

Пропустили шаг 2? Windows покажет окно «Предупреждение системы безопасности: Неизвестный издатель», потому что у программы нет цифровой подписи. Нажмите **Запустить**: `Start.bat` снимет отметку «скачано из интернета» только с себя, и окно больше не появится. Если вместо него появится SmartScreen, нажмите **Подробнее → Выполнить в любом случае**.

[Сравнение с WinUtil, Sophia Script, Win11Debloat и другими](docs/Comparison.ru.md).

**Для опытных.** Распакуйте ZIP, сравните SHA256 с файлом релиза и откройте Windows PowerShell 5.1 в папке программы. Выполните `.\app\Tweaker.ps1 -SelfTest` и `.\app\Tweaker.ps1 -Status -Language ru`. Для просмотра без повышения прав запустите `.\app\Tweaker.ps1` в обычной консоли. Для изменений откройте `Start.bat`.

В мастере выберите режим и проверьте список. Изменения применяются одной кнопкой. Сохраните исходный замер в «Результатах». Перед массовыми изменениями программа требует точку восстановления и backup. «Откатить всё» пропускает защищённые пункты и исключения. Для точного возврата записанных значений откройте историю копий. Перенос отменяйте на своей странице. Сохраните `config/moves.json` до возврата папок. Очистка необратима. Проверка обновлений выключена. Поддержать автора можно тестами и переводами.

## Қазақша

**Қалай жүктеп, іске қосу керек**

1. [Win11Tweaker-v3.0.2.zip жүктеп алыңыз](https://github.com/Sarimxxx/Win11Tweaker/releases/download/v3.0.2/Win11Tweaker-v3.0.2.zip). Барлық нұсқалар — [Releases](https://github.com/Sarimxxx/Win11Tweaker/releases/latest) бетінде. Жасыл **Code → Download ZIP** батырмасы — әзірлеушілерге арналған бастапқы код, ол қажет емес.
2. ZIP файлын оң жақпен басыңыз → **Сипаттар** (Properties) → төменде **Unblock** белгісін қойыңыз → **OK**. Сонда Windows белгісіз баспагер туралы ескертпейді.
3. ZIP файлын оң жақпен басыңыз → **Барлығын шығару…** → қалтаны таңдаңыз, мысалы `C:\Win11Tweaker`. Бағдарламаны архивтің ішінен іске қоспаңыз.
4. Қалтаны ашып, **`Start.bat`** файлын екі рет басыңыз → әкімші сұрауында **Иә**.
5. Шеберде тіл мен режимді таңдаңыз → **✓ Режимді қолдану** → өзгерістер тізімін тексеріңіз → **Өзгерістерді растау**. Алдымен қалпына келтіру нүктесі мен сақтық көшірме жасалады. **Бәрін қайтару** батырмасы өзгерістерді қайтарады.

2-қадамды өткізіп жібердіңіз бе? Бағдарламада цифрлық қолтаңба жоқ болғандықтан, Windows «Unknown publisher» (белгісіз баспагер) ескертуін көрсетеді. **Іске қосу** (Run) батырмасын басыңыз: `Start.bat` «интернеттен жүктелген» белгісін тек өзінен алып тастайды, сондықтан ескерту бір рет қана шығады. Оның орнына SmartScreen шықса, **Қосымша мәліметтер → Бәрібір іске қосу** батырмасын басыңыз.

**Тәжірибелі пайдаланушыларға.** ZIP файлының SHA256 мәнін тексеріп, архивті ашыңыз. Бағдарлама қалтасынан Windows PowerShell 5.1 іске қосып, `.\app\Tweaker.ps1 -SelfTest` және `.\app\Tweaker.ps1 -Status -Language kk` пәрмендерін орындаңыз. Өзгерістер енгізу үшін `Start.bat` файлын ашыңыз.

Режимді таңдап, өзгерістер тізімін алдын ала қарап шығыңыз. Жаппай өзгерістер алдында бағдарлама қалпына келтіру нүктесін және сақтық көшірмені жасайды. Қорғалған баптаулар жалпы кері қайтаруға кірмейді. Жылжытылған қалталарды бөлек қайтарыңыз. Тазалау кезінде жойылған файлдар қалпына келмейді. Маңызды деректердің жеке көшірмесін сақтаңыз.

## License

The project uses the [MIT License](LICENSE). Third-party products belong to their respective owners.
