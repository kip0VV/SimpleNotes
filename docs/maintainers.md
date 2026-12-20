# Сопровождение SimpleNotes

[README для пользователей](../README.md) · [Правила изменений](../CONTRIBUTING.md) · [Что нового](../CHANGELOG.md)

## Как устроен репозиторий

| Где | Что находится |
| --- | --- |
| [Sources/SimpleNotes](../Sources/SimpleNotes), [Resources](../Resources) | Приложение Swift/AppKit и его ресурсы |
| [Widgets](../Widgets), [SimpleNotes.xcodeproj](../SimpleNotes.xcodeproj) | Виджеты, общая группа приложения и проект Xcode |
| [Tests](../Tests), [scripts](../scripts) | Проверки, сборка, упаковка |
| [docs](.), [examples](../examples) | Документация и демонстрационные заметки без личных данных |

Структура соответствует существующим целям Xcode. Не нужно перемещать их или переписывать историю, чтобы перейти на другой порядок работы с Git. [SUBMISSION.md](../SUBMISSION.md) и workflow демонстрационного каталога остаются на месте.

## Ветки и защита main

Используем [GitHub Flow](https://docs.github.com/en/get-started/using-github/github-flow): короткая ветка, PR в `main`, проверка, squash merge, удаление только слитой рабочей ветки. Для одного сопровождающего отдельная постоянная ветка `develop` и обязательное одобрение от другого аккаунта не нужны. Старые коммиты и теги не переписываем.

Правило для `main` в GitHub должно требовать PR, запрещать force push и удаление ветки. Обязательные проверки должны сначала успешно отчитаться в реальном PR: `Repository conventions`, `Export and Markdown regression tests`, `Native application build and regression tests`. Не делай обязательным `Project CI`: он публикует демонстрационный каталог при обновлении `main`. Политику включай отдельно, чтобы не оставить единственного сопровождающего без возможности объединить PR. [Правила GitHub](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets).

## Когда нужен выпуск

Мелкие исправления накапливаются в разделе «Не выпущено» в [CHANGELOG](../CHANGELOG.md), даже если уже слиты. Выпускаем версию осознанно: когда набрался заметный набор улучшений или нужно срочно исправить потерю данных, установку либо серьёзный сбой. Изменение README, каждый PR и каждая локальная сборка не требуют релиза.

- `0.x.y`: `y` для исправлений и небольших улучшений, `x` для заметного нового сценария. Номер сборки растёт отдельно. Если меняется формат данных, опиши, можно ли безопасно открыть библиотеку в прежней версии.
- Не удаляем предыдущие релизы и не заменяем файлы уже опубликованного тега: на них могут ссылаться пользователи. Исправление выпускается под новым номером. Для эксперимента используй локальную сборку; публичная предверсия нужна только при явном наборе тестировщиков.
- Такой журнал следует принципу [Keep a Changelog](https://keepachangelog.com/en/1.1.0/): писать о результате для пользователя, а не копировать git log. Префиксы вроде `fix:` и `feat:` удобны, но не требуют переписывать прошлые коммиты.

## Как выпустить новую версию

1. В одной релизной ветке сверь `CFBundleShortVersionString` и `CFBundleVersion` у приложения и двух виджетов: `Resources/Info.plist`, `Widgets/{HostInfo,Info,DayPlanInfo}.plist`. Перенеси выбранные пункты из «Не выпущено» в новую секцию, оставь пустую секцию наверху. Отправь PR в `main`.
2. После объединения запомни точный SHA проверенного коммита `main`. Собирай из чистого checkout этого SHA на Mac, а не из незакоммиченных файлов:

   ```sh
   xcodebuild -project SimpleNotes.xcodeproj -scheme SimpleNotes \
     -configuration Release -derivedDataPath build/xcode \
     ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build
   ./scripts/package-xcode-release.sh \
     build/xcode/Build/Products/Release/SimpleNotes.app build/release
   (cd build/release && shasum -c SHA256SUMS.txt)
   ```

3. Проверь распаковку и подписи обоих архивов, версию приложения и обоих расширений. На тестовой папке открой заметку, сохрани текст, проверь повторное открытие; проверь полотно и виджеты, если они менялись. Наличие двух расширений и зелёный CI не доказывают, что macOS показала виджеты на другом компьютере. Подпись разработки не равна нотариализации.
4. Создай [черновик релиза](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository) `vX.Y.Z`, укажи проверенный SHA, приложи DMG, ZIP и SHA256SUMS.txt. Сверь имена, версии и контрольные суммы. Только потом публикуй как Latest: основная кнопка скачивания ведёт туда. Не отправляй установщики или ключи подписи в Git.
5. Если выпуск оказался сломан, сделай исправление или revert новым PR, собери следующую версию. Не меняй существующий тег.

## Почему так

Ориентиры: [FSNotes](https://github.com/glushchenko/fsnotes) по короткому описанию локальных заметок, [MarkText](https://github.com/marktext/marktext) и [Zettlr](https://github.com/Zettlr/Zettlr) по разделению скачивания и разработки, [CotEditor](https://github.com/coteditor/CotEditor) по структуре Mac-приложения. У [Joplin](https://github.com/laurent22/joplin) и [Logseq](https://github.com/logseq/logseq) инфраструктура обслуживает несколько платформ или каналы предварительных сборок. SimpleNotes не нужен такой же процесс, пока нет похожей задачи.
