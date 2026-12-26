# Локальная регрессия knota: «Карта снизу»

Проверено на ARM Mac с Xcode, из изолированных каталогов и с синтетическими библиотеками и собственными preference domains. Исходники production побайтово совпадают с последним прогоном native acceptance. Установленное приложение и личные файлы не изменялись. Локальные результаты **не являются GitHub CI**.

| Проверка / команда | Результат |
|---|---|
| `xcodebuild -project SimpleNotes.xcodeproj -scheme SimpleNotes -configuration Debug ... ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO -jobs 2 build` | BUILD SUCCEEDED: приложение + оба WidgetKit extensions; без установки, не доказательство системного WidgetKit |
| `python3 scripts/check-release-metadata.py` | PASS, 0.12.0 build 81 |
| `node --test Tests/export-notes.test.cjs` | PASS 11/11 |
| `node Tests/markdown-math.cjs`; `node Tests/note-colors.cjs` | PASS всех проверок |
| `bash scripts/test.sh` | PASS основного native regression suite: редактор, чтение, WebKit/checkbox/undo, поиск, история/сохранение, external files, quick note, настройки |
| `bash scripts/test-connections-map.sh` | PASS 124: документ, реальные действия, внешние ревизии, экспорт, камеры, два окна |
| `bash scripts/test-bottom-map-acceptance.sh` | PASS 225, два процесса; [протокол и снимки](bottom-map-native-acceptance.md) |
| `bash scripts/test-controls-audit.sh` | PASS 42, [аудит и снимки](controls-audit.md); повтор WMO тоже PASS |
| `bash scripts/test-navigation-revision.sh` | PASS 188 + 4 cold-widget проверки, 5 направлений, note/board, полнооконное планирование, граф, страницы настроек четырёх виджетов |
| `bash scripts/test-workspace.sh --panel-tabs` | PASS 52; именованные раскладки и группы, актуальная полнооконная модель планирования, независимые окна; повтор WMO PASS |
| `bash scripts/test-day-plan.sh` | PASS 81 |
| `bash scripts/test-widget-journal-processes.sh` | PASS 59 в 7 отдельных процессах, повтор WMO PASS |
| `bash scripts/test-attachments.sh` | PASS 35 |
| `bash scripts/test-free-canvas.sh` | PASS всех проверок (lasso, lock, geometry, undo, canvas/text view transitions) |
| `bash scripts/test-canvas-table-revision.sh` | PASS 80 |
| `bash scripts/test-library-tree-revision.sh` | PASS 127, повтор WMO PASS |
| `bash scripts/test-library-editor-resize.sh` | PASS 120 |
| `bash scripts/test-reading-library-resize.sh` | PASS 73 |
| `git diff --check` | PASS; ссылки локальных отчётов проверены |

## Устранённые ошибки проверок

- Старый NavigationRevision инспектировал titlebarAccessoryViewControllers у borderless popover. Это приводило к NSInternalInconsistencyException. Исправлен поиск только для titled windows, сохранились реальные assertions выбора через новый search picker; повтор PASS188.
- Старый PanelTabs ожидал переход standalone Board в Markdown и открытую ранее встроенную панель DateBoard. Сценарий актуализирован согласно утверждённому в 0.11 разделению документов и полнооконному планированию. Сохранились проверки физического drag/hold, отмены, lock, group resize, quick entry, detach, named layout restore и отдельного открытия утилит. Проверено новое поведение: standalone board не переключает текст, отдельная заметка открывается с восстановленной геометрией; полнооконное полотно и detach используют исходный controller. Повтор PASS52.
- Долгий исторический шаг LibraryTreeRevision: 20 мин 03 с в successful CI 51913932649. Для четырёх больших native harness используется уже существующий в проекте WMO/3 threads (те же assertions); все повторно прошли.

Оставшиеся ограничения выделены в [рабочем чек-листе](bottom-map-checklist.md). Изоляция намеренная: не активировались реальные разрешения Notification Center, WidgetKit, VoiceOver и Screen Recording; системные NSOpenPanel/NSSavePanel не выдаются за проверенную физическую операцию. GitHub CI проверяется отдельно на точном финальном коммите PR.
