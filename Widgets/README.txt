В настройках SimpleNotes включите передачу данных в виджет.
На рабочем столе выберите «Изменить виджеты» → SimpleNotes → «Список по датам» или «Полотно дат».
Поддерживаются маленький, средний и большой размеры.

Сборка из исходников:
1. Выполнить python3 scripts/make-widget-project.py.
2. Открыть SimpleNotes.xcodeproj в Xcode, выбрать свою команду подписи для приложения и расширения.
3. Общая папка использует macOS-идентификатор $(TeamIdentifierPrefix)io.github.kip0vv.SimpleNotes.
4. Собрать приложение с вложенным SimpleNotesDateBoard.appex. Для прежней смысловой группировки также включить ресурсы SemanticModel из стандартной сборки scripts/build.sh.
5. Включить Настройки → Интеграции → Виджет macOS и добавить его из системной галереи.

Размер текста карточек учитывается в виджете; размеры системных виджетов задаёт macOS. Обновление выполняется через WidgetCenter и системное расписание.

В Widgets/DateBoardWidget.swift есть шесть предпросмотров Xcode. Схемы DateListWidget и DateCanvasWidget выбирают виджет через _XCWidgetKind. Оба входят в одно расширение SimpleNotesDateBoard.
