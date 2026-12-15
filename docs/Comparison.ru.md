# Сравнение Win11 Tweaker с другими оптимизаторами

Сравнение по документации на **14.12.2026**. Ссылки под таблицей ведут на страницы проектов. Знак **?** означает, что в этих источниках нет достаточного подтверждения. Это не оценка качества или отсутствия функции. Для языков приведены примеры. Версии и набор функций могут меняться.

| Возможность | Win11 Tweaker | WinUtil | Sophia Script | Win11Debloat | O&O ShutUp10++ | Optimizer |
|---|---|---|---|---|---|---|
| GUI | WPF | Окно с вкладками | Отдельный Wrapper | Да | Да | Да |
| Режимы | 11, включая Simple PC и Custom | Minimal, Standard, Advanced | Пресеты Wrapper | Default, импорт настроек | Рекомендуемые настройки | Шаблоны автоматизации |
| Windows 10 и 11 | Обе, фильтр по сборке | В актуальном руководстве только 11 | Отдельные выпуски | Обе | Обе | Обе |
| Anti-cheat Guard каталога | Проверяет параметры, службы и задачи | ? | ? | ? | ? | ? |
| Предпросмотр | Текущее и целевое значение, CLI `-WhatIf` | Просмотр твиков | Выбор функций в Wrapper | Review Changes | Описания и рекомендации | ? |
| Замер до и после | Шесть системных метрик | ? | ? | ? | ? | ? |
| Drift-check | При запуске, CLI, опциональная задача | ? | ? | ? | Мониторинг в Premium | ? |
| Полный откат | Revert all с исключениями, снимки | Undo для большинства твиков | Возврат к стандартным настройкам | Отмена настроек, приложения отдельно | Сброс отдельных настроек | ? |
| Запуск без дополнительных загрузок | Локальный ZIP | В Quick Start загрузка скрипта | Архив, отдельные функции загружают файлы | Есть запуск из ZIP | Portable | Есть EXE и загрузка приложений |
| Языки UI | 8: EN, RU, KK, ES, PT-BR, DE, TR, ZH-CN | ? | Wrapper EN, DE, RU | EN, RU, DE и другие | EN, RU, FR и другие | 24 по README |

Для отката указан документированный охват. Восстановление всех файлов и исходных значений не подразумевается. Строка о загрузках описывает способы поставки и запуска. Сетевой трафик сторонних программ не измерялся.

- **Win11 Tweaker** — [Guard и откат](../app/Core.ps1), [предпросмотр](../app/Changes.ps1), [замеры](../app/Metrics.ps1), [режимы](../app/Presets.ps1), [drift-check](../app/Options.ps1).
- **WinUtil** — [обзор и Undo](https://winutil.christitus.com/), [требования](https://github.com/ChrisTitusTech/winutil/blob/main/docs/src/content/docs/guides/getting-started.mdx), [запуск](https://github.com/ChrisTitusTech/winutil).
- **Sophia Script** — [модули Windows 10 и 11](https://github.com/farag2/Sophia-Script-for-Windows), [Wrapper](https://github.com/farag2/Sophia-Script-for-Windows/blob/main/Wrapper/README.md).
- **Win11Debloat** — [установка и отмена](https://github.com/Raphire/Win11Debloat), [Default](https://github.com/Raphire/Win11Debloat/wiki/Default-Settings), [Review Changes](https://github.com/Raphire/Win11Debloat/wiki/Importing-%26-Exporting-Configuration), [переводы](https://github.com/Raphire/Win11Debloat/releases).
- **O&O ShutUp10++** — [страница производителя под названием O&O ShutUp10](https://www.oo-software.com/en/shutup10), [история версий](https://www.oo-software.com/en/shutup10/changelog).
- **Optimizer** — [интерфейс, совместимость, языки и шаблоны](https://github.com/hellzerg/optimizer).
