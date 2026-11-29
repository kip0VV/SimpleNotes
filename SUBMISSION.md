# AI Engineering Lab — SimpleNotes

## Задача и новый вклад

SimpleNotes — существующее нативное приложение заметок для macOS. Базовая версия до работы над заданием: [`67775cf`](https://github.com/kip0VV/SimpleNotes/commit/67775cf), 0.5.0. Существующие функции не выдаются за новый вклад.

В рамках задания добавлены:

- CLI `scripts/export-notes.cjs`: экспорт библиотеки в автономный HTML-каталог для передачи пользователям любой ОС.
- Оглавление, поиск, Markdown/формулы/цветовые метки, внутренние ссылки, поддержка старых метаданных и plain text.
- Manifest с SHA-256 исходников, проверка результата отдельной командой, открытые учебные данные.
- Семь сценариев автоматизированных тестов нового функционала, два отдельных workflow и документация.
- Исправления обнаруженных регрессионными проверками проблем; история коммитов показывает вклад отдельно от предыдущей версии.

## Проверка преподавателем

1. Откройте [Quality CI](https://github.com/kip0VV/SimpleNotes/actions/workflows/quality.yml): Ubuntu проверяет экспорт и рендер, macOS собирает приложение и запускает нативные тесты.
2. Откройте [Project CI](https://github.com/kip0VV/SimpleNotes/actions/workflows/project.yml): workflow экспортирует `examples/notes` и сохраняет результат.
3. В успешном Project CI скачайте **simplenotes-demo-catalog** из раздела **Artifacts**, распакуйте ZIP и откройте `index.html`. Проверьте оглавление, поиск по слову «проект», формулу в плане и буквальное отображение `.txt`.
4. Сверьте `manifest.json` с `examples/notes`: три заметки, относительные пути, SHA-256. Workflow выполняет эту сверку автоматически отдельным шагом. Summary запуска связывает артефакт с коммитом исходников.

Артефакты хранятся 90 дней. Если срок истёк, запустите Project CI заново; для скачивания GitHub может потребовать вход. Workflows имеют только `contents: read`, секреты не нужны.

## Конкретные успешные запуски

Ссылки будут зафиксированы после первого выполнения workflows на GitHub.

## Реакция на замечания проверок

Первый локальный полный прогон обнаружил `Precondition failed: All 39 actions registered` в `Tests/FeatureChecks.swift`. В базовой версии уже было 40 команд: добавленный ранее «Рендер на всё окно» не был учтён старой проверкой. Исправлено ожидаемое число и добавлены отдельные проверки присутствия `readingFocus` в меню и настройках. Проверка сохранена, падение не скрывается.

Следующий прогон обнаружил гонку в `FullWindowRuntimeChecks.swift`: тест ждал записи файла, но проверял `dirty` до завершения асинхронного callback сохранения в главной очереди. Добавлено ожидание `!saveInProgress && !dirty` с прежним ограничением времени; проверки содержимого файла, редактора и undo сохранены.

Первый [Quality CI](https://github.com/kip0VV/SimpleNotes/actions/runs/46223706712) успешно выполнил Ubuntu-проверки, но GitHub отклонил конфигурацию `macos-14-arm64-us-default`. Выбран поддерживаемый `macos-26` согласно [официальному списку образов](https://github.com/actions/runner-images#available-images). Нативные проверки не отключались. Результат повторного запуска приведён выше.

## Повторить локально

На любой ОС с Node.js 22+:

```sh
node --test Tests/export-notes.test.cjs
node Tests/markdown-math.cjs
node Tests/note-colors.cjs
mkdir -p build
node scripts/export-notes.cjs examples/notes build/catalog
node scripts/verify-catalog.cjs examples/notes build/catalog
```

На macOS с Command Line Tools дополнительно:

```sh
./scripts/build.sh --native
./scripts/test-note-features.sh
./scripts/test-reading-focus.sh
./scripts/test.sh
```

Назначение, ограничения и инструкция запуска — [README.md](README.md). Конкретные модели ИИ — [AI_MODELS.md](AI_MODELS.md). Проект не вызывает модели внутри приложения.
