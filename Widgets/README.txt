Виджеты SimpleNotes (macOS 14+)

В галерее macOS есть «Список по датам», «Полотно дат», «Избранные заметки»
и «План на день». Для каждого доступны малый, средний и большой размеры.
DMG и ZIP актуального релиза содержат оба расширения. Обычная сборка scripts/build.sh
и DMG/ZIP старого релиза 0.8.2 не содержат расширений.

Сборка из исходников:
1. Откройте SimpleNotes.xcodeproj в Xcode. Проект уже в репозитории; запускать
   scripts/make-widget-project.py для обычной сборки не нужно.
2. Выберите команду подписи для SimpleNotes, SimpleNotesDateBoard и
   SimpleNotesDayPlan. Приложение и оба расширения должны иметь одну App Group
   в подписанных правах. Проект использует $(TeamIdentifierPrefix)io.github.kip0vv.SimpleNotes.
3. Соберите и запустите схему SimpleNotes. В приложении должны быть вложены
   SimpleNotesDateBoard.appex и SimpleNotesDayPlan.appex. Смысловая группировка
   использует ресурс SemanticModel, включённый в релизный DMG и ZIP.
   Из подписанной универсальной сборки Xcode их собирает
   scripts/package-xcode-release.sh /путь/SimpleNotes.app build/release.
4. В приложении включите «Настройки → Виджеты → Публиковать данные в виджетах macOS». На рабочем
   столе откройте системную галерею через «Изменить виджеты».

Список дат, полотно и избранное входят в расширение SimpleNotesDateBoard;
план дня находится в SimpleNotesDayPlan. Схемы DateListWidget, DateCanvasWidget
и DayPlanWidget предназначены для отладки. Время обновления и режим окраски
виджетов определяет macOS.
