import Cocoa
import UniformTypeIdentifiers

final class CanvasSideButtonRecorder: NSView {
  private let caption = NSTextField(labelWithString: "")
  var onCapture: ((String) -> Void)?
  private(set) var mouseBinding: String? {
    didSet { updateCaption() }
  }

  init(binding: String?) {
    mouseBinding = binding
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 6
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    caption.alignment = .center
    caption.translatesAutoresizingMaskIntoConstraints = false
    addSubview(caption)
    NSLayoutConstraint.activate([
      caption.centerYAnchor.constraint(equalTo: centerYAnchor),
      caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
    ])
    updateCaption()
  }

  required init?(coder: NSCoder) { nil }
  override var acceptsFirstResponder: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) == nil ? nil : self
  }

  override func otherMouseDown(with event: NSEvent) {
    guard let binding = FreeCanvasShortcut.mouseBinding(for: event) else {
      super.otherMouseDown(with: event)
      return
    }
    window?.makeFirstResponder(self)
    mouseBinding = binding
    onCapture?(binding)
  }

  private func updateCaption() {
    caption.stringValue = mouseBinding.map(FreeCanvasShortcut.bindingLabel)
      ?? "Кнопка мыши"
  }
}

final class NotesSettingsController: NSWindowController, NSWindowDelegate, NSTabViewDelegate {
  private let navigation = NSStackView()
  @objc private func chooseSection(_ sender: NSButton) {
    workspaceTabs?.selectTabViewItem(at: sender.tag)
  }
  func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
    for case let button as ModernButton in navigation.arrangedSubviews {
      button.state = button.title == tabViewItem?.label ? .on : .off
      button.contentTintColor = button.title == tabViewItem?.label ? ModernPalette.accent : .secondaryLabelColor
      button.needsDisplay = true
    }
  }
  unowned let app: NotesApp
  let widgetEnabled = NSButton(checkboxWithTitle: "Публиковать данные в виджетах macOS", target: nil, action: nil)
  private let refreshWidgets = ModernButton(title: "Обновить виджеты", target: nil, action: nil)
  private let widgetStatus = NSTextField(wrappingLabelWithString: "")
  let calendarIntegration = NSButton(checkboxWithTitle: "Разрешить интеграцию с Календарём", target: nil, action: nil)
  let calendarStatus = NSTextField(wrappingLabelWithString: "")
  private let calendarPermissionsButton = ModernButton(title: "Разрешения macOS…", target: nil, action: nil)
  private let startupScreen = ModernPopUpButton(frame: .zero, pullsDown: false)
  var calendarAccessRequest: UUID?
  var calendarAccessError = ""
  var workspaceTabs: NSTabView?
  let theme = ModernPopUpButton(frame: .zero, pullsDown: false)
  private var previews: [NSButton] = []
  @objc private func pickTheme(_ sender: NSButton) {
    theme.selectItem(at: sender.tag)
    changeTheme()
    refresh()
  }
  private func themePreview(_ index: Int) -> NSButton {
    let button = NSButton(title: ["Система", "Светлая", "Тёмная"][index], target: self, action: #selector(pickTheme(_:)))
    button.tag = index
    button.setButtonType(.pushOnPushOff)
    button.setAccessibilityLabel("Тема: " + button.title)
    button.setAccessibilityIdentifier("settings.appearance.\(index)")
    button.isBordered = false
    button.imagePosition = .imageAbove
    button.font = .systemFont(ofSize: 11, weight: .medium)
    button.wantsLayer = true
    button.layer?.cornerRadius = 10
    button.layer?.borderWidth = 1.5
    button.image = NSImage(size: NSSize(width: 92, height: 52), flipped: true) { rect in
      let bg: [NSColor] = [.windowBackgroundColor, .white, ModernPalette.color("#17161D")]
      let accent = ModernPalette.color("#9985D1")
      bg[index].setFill()
      NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 3), xRadius: 5, yRadius: 5).fill()
      accent.withAlphaComponent(0.2).setFill()
      NSBezierPath(roundedRect: NSRect(x: 6, y: 7, width: 22, height: 38), xRadius: 3, yRadius: 3).fill()
      for (line, length) in [39, 49, 30].enumerated() {
        accent.withAlphaComponent(line == 0 ? 1 : 0.55).setFill()
        NSRect(x: 34, y: 12 + line * 7, width: length, height: 3).fill()
      }
      return true
    }
    button.widthAnchor.constraint(equalToConstant: 104).isActive = true
    button.heightAnchor.constraint(equalToConstant: 82).isActive = true
    return button
  }
  let pdfNotes = ModernPopUpButton(frame: .zero, pullsDown: false)
  let pdfExport = ModernButton(title: "Экспортировать PDF…", target: nil, action: nil)
  let pdfStatus = NSTextField(wrappingLabelWithString: "")
  private let pdfProgress = NSProgressIndicator()
  private var pdfOutcome: (library: URL, note: URL?, message: String, isError: Bool)?
  let pdfExporter = NotePDFExporter()
  var pdfSelection = PDFNoteSelection(notes: [], preferred: nil)
  var exportingPDF = false
  private var switches: [NSSwitch] = []
  private var preferences: [NSButton] { [dates, notifications, favoriteNotesFirst] }
  private func preferenceRow(_ option: NSButton) -> NSView {
    let toggle = NSSwitch()
    toggle.tag = preferences.firstIndex(of: option)!
    toggle.setAccessibilityLabel(option.title)
    let ids = ["noteDate", "notifications", "favoriteFirst"]
    toggle.setAccessibilityIdentifier("settings.preference." + ids[toggle.tag])
    toggle.focusRingType = .default
    toggle.controlSize = .small
    toggle.target = self
    toggle.action = #selector(changePreference(_:))
    switches.append(toggle)
    let row = NSStackView(views: [NSTextField(labelWithString: option.title), NSView(), toggle])
    return row
  }
  @objc private func changePreference(_ sender: NSSwitch) {
    let option = preferences[sender.tag]
    option.state = sender.state
    toggle(option)
  }
  let dates = NSButton(checkboxWithTitle: "Показывать дату заметки", target: nil, action: nil)
  let notifications = NSButton(
    checkboxWithTitle: "Уведомления о заметках", target: nil, action: nil)
  let favoriteNotesFirst = NSButton(checkboxWithTitle: "Показывать избранные заметки сверху", target: nil, action: nil)
  let shortcut = NSTextField(labelWithString: "")
  var actionLabels: [String: NSTextField] = [:]
  private var canvasShortcutLabels: [FreeCanvasShortcut: NSTextField] = [:]
  private let canvasShortcutMode = ModernPopUpButton(frame: .zero, pullsDown: false)
  private let canvasShortcutStatus = NSTextField(wrappingLabelWithString: "")
  private let canvasBackground = ModernPopUpButton(frame: .zero, pullsDown: false)
  private let canvasBackgroundColor = NSColorWell()
  private let canvasGrid = ModernPopUpButton(frame: .zero, pullsDown: false)
  private let canvasBackgroundValues = ["theme", "light", "dark", "custom"]
  private let canvasGridOptions = [
    (value: "none", title: "Без узора"),
    (value: "sparse", title: "Точки: редко"),
    (value: "regular", title: "Точки: обычно"),
    (value: "dense", title: "Точки: часто"),
    (value: "squareSparse", title: "Клетка: крупная"),
    (value: "squareRegular", title: "Клетка: обычная"),
    (value: "squareDense", title: "Клетка: мелкая")
  ]
  let folder = NSTextField(wrappingLabelWithString: "")

  init(app: NotesApp) {
    self.app = app
    let initialSize = NSSize(width: 900, height: 650)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: initialSize),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.minSize = NSSize(width: 820, height: 560)
    window.title = "Настройки SimpleNotes"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.delegate = self
    window.center()
    let tabs = NSTabView()
    workspaceTabs = tabs
    tabs.translatesAutoresizingMaskIntoConstraints = false
    // Keep the window's original content view and its sized native frame.
    let contentView = window.contentView!
    let minimumContent = window.contentRect(forFrameRect: NSRect(origin: .zero, size: window.minSize)).size
    window.contentMinSize = minimumContent
    contentView.wantsLayer = true
    contentView.layer?.backgroundColor = ModernPalette.surface.cgColor
    window.backgroundColor = ModernPalette.surface
    tabs.tabViewType = .noTabsNoBorder
    tabs.delegate = self
    navigation.orientation = .vertical
    navigation.spacing = ModernSpacing.rowGap
    navigation.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(navigation)
    tabs.wantsLayer = true
    tabs.layer?.backgroundColor = ModernPalette.canvas.cgColor
    contentView.addSubview(tabs)
    let divider = NSBox()
    divider.boxType = .separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(divider)
    NSLayoutConstraint.activate([
      contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumContent.height),
      navigation.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
      navigation.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
      navigation.widthAnchor.constraint(equalToConstant: 176),
      divider.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 12),
      divider.widthAnchor.constraint(equalToConstant: 1),
      divider.topAnchor.constraint(equalTo: contentView.topAnchor),
      divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      tabs.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
      tabs.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      tabs.topAnchor.constraint(equalTo: contentView.topAnchor),
      tabs.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
    ])
    func tab(_ title: String, identifier: String? = nil) -> NSStackView {
      let item = NSTabViewItem(identifier: identifier ?? title)
      item.label = title
      let scroll = NSScrollView()
      scroll.hasVerticalScroller = true
      scroll.drawsBackground = false
      let document = SettingsDocumentView()
      document.translatesAutoresizingMaskIntoConstraints = false
      scroll.documentView = document
      let stack = NSStackView()
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = ModernSpacing.md
      stack.translatesAutoresizingMaskIntoConstraints = false
      document.addSubview(stack)
      NSLayoutConstraint.activate([
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: ModernSpacing.xl),
        stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -ModernSpacing.xl),
        stack.topAnchor.constraint(equalTo: document.topAnchor, constant: ModernSpacing.xl),
        stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -ModernSpacing.xl),
      ])
      item.view = scroll
      let section = ModernButton(title: title, target: self, action: #selector(chooseSection(_:)))
      section.showsSelection = true
      section.tag = tabs.numberOfTabViewItems
      section.role = .plain
      section.alignment = .left
      let symbols = ["Основные": "gearshape", "Редактор": "text.alignleft", "Планирование": "calendar",
                     "Виджеты": "square.grid.2x2", "Экспорт PDF": "doc",
                     "Горячие клавиши": "keyboard", "Панели": "macwindow"]
      section.image = NSImage(systemSymbolName: symbols[title] ?? "gearshape", accessibilityDescription: nil)
      section.imagePosition = .imageLeading
      section.setAccessibilityLabel(title)
      section.setAccessibilityIdentifier("settings.section." + (identifier ?? title))
      navigation.addArrangedSubview(section)
      section.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
      section.heightAnchor.constraint(equalToConstant: 34).isActive = true
      tabs.addTabViewItem(item)
      if title != "Панели" {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        stack.addArrangedSubview(heading)
        stack.setCustomSpacing(16, after: heading)
      }
      return stack
    }
    // Keep existing identifiers used by native menu actions and integration tests.
    let stack = tab("Основные", identifier: "Общие")
    let editorPage = tab("Редактор")
    let planning = tab("Планирование")
    let widget = tab("Виджеты", identifier: "Интеграции")
    let keyboard = tab("Горячие клавиши")
    let export = tab("Экспорт PDF")
    func section(_ title: String, in page: NSStackView) {
      let label = NSTextField(labelWithString: title)
      label.font = .systemFont(ofSize: 14, weight: .semibold)
      if let previous = page.arrangedSubviews.last { page.setCustomSpacing(18, after: previous) }
      page.addArrangedSubview(label)
    }
    section("Оформление", in: stack)
    func row(in page: NSStackView, _ views: NSView...) {
      let controls = NSStackView(views: views)
      controls.spacing = 12
      controls.alignment = .centerY
      page.addArrangedSubview(controls)
    }
    func button(_ title: String, _ action: Selector) -> NSButton {
      ModernButton(title: title, target: self, action: action)
    }
    theme.addItems(withTitles: ["Системная", "Светлая", "Тёмная"])
    theme.target = self
    theme.action = #selector(changeTheme)
    previews = (0..<theme.numberOfItems).map(themePreview)
    let choices = NSStackView(views: previews)
    choices.spacing = ModernSpacing.iconGap
    stack.addArrangedSubview(choices)
    section("Текст заметки", in: editorPage)
    row(in: editorPage, button("Шрифт…", #selector(chooseFont)), button("Импорт стиля…", #selector(importStyle)),
      button("Сбросить стиль", #selector(resetStyle)))
    let datesRow = preferenceRow(dates)
    editorPage.addArrangedSubview(datesRow)
    datesRow.widthAnchor.constraint(equalTo: editorPage.widthAnchor).isActive = true
    section("При запуске", in: stack)
    startupScreen.addItems(withTitles: ["Главная", "Последняя заметка и расположение"])
    startupScreen.target = self
    startupScreen.action = #selector(changeStartupScreen)
    startupScreen.setAccessibilityLabel("Начальный экран")
    startupScreen.setAccessibilityIdentifier("settings.startupScreen")
    row(in: stack, NSTextField(labelWithString: "Открывать"), startupScreen)
    section("Библиотека", in: stack)
    let favoritesRow = preferenceRow(favoriteNotesFirst)
    stack.addArrangedSubview(favoritesRow)
    favoritesRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    section("Напоминания", in: planning)
    let notificationsRow = preferenceRow(notifications)
    planning.addArrangedSubview(notificationsRow)
    notificationsRow.widthAnchor.constraint(equalTo: planning.widthAnchor).isActive = true
    section("Календарь", in: planning)
    calendarIntegration.target = self
    calendarIntegration.action = #selector(toggleCalendarIntegration)
    calendarIntegration.setAccessibilityIdentifier("settings.calendar.enabled")
    calendarIntegration.focusRingType = .default
    planning.addArrangedSubview(calendarIntegration)
    calendarStatus.textColor = .secondaryLabelColor
    calendarStatus.setAccessibilityIdentifier("settings.calendar.status")
    planning.addArrangedSubview(calendarStatus)
    calendarStatus.widthAnchor.constraint(equalTo: planning.widthAnchor).isActive = true
    calendarPermissionsButton.target = self
    calendarPermissionsButton.action = #selector(openCalendarPermissions)
    calendarPermissionsButton.role = .secondary
    planning.addArrangedSubview(calendarPermissionsButton)
    section("Папка заметок", in: stack)
    folder.isSelectable = true
    folder.font = .systemFont(ofSize: 12)
    folder.textColor = .secondaryLabelColor
    stack.addArrangedSubview(folder)
    folder.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    row(in: stack,
      button("Выбрать папку…", #selector(changeFolder)),
      button("Открыть в Finder", #selector(openFolder)),
      button("Папка выбранной темы", #selector(openTopic)))
    for control in [dates, notifications] {
      control.target = self
      control.action = #selector(toggle(_:))
    }
    section("Доступ к данным", in: widget)
    widgetEnabled.target = self
    widgetEnabled.action = #selector(toggleWidget)
    widgetEnabled.setAccessibilityIdentifier("settings.widgets.enabled")
    widgetEnabled.focusRingType = .default
    widget.addArrangedSubview(widgetEnabled)
    refreshWidgets.target = self
    refreshWidgets.action = #selector(requestWidgetRefresh)
    refreshWidgets.role = .secondary
    refreshWidgets.setAccessibilityIdentifier("settings.widgets.refresh")
    widget.addArrangedSubview(refreshWidgets)
    widgetStatus.textColor = .secondaryLabelColor
    widget.addArrangedSubview(widgetStatus)
    widgetStatus.widthAnchor.constraint(equalTo: widget.widthAnchor).isActive = true
    section("Источник и оформление", in: widget)
    let sources = [
      ("calendar", "Список по датам", "Активные карточки полотна дат, по дате и приоритету"),
      ("square.grid.2x2", "Полотно дат", "Карточки, их расположение, размер и оформление"),
      ("star", "Избранные заметки", "Звёздочки из текущей библиотеки"),
      ("checklist", "План на день", "Дела на сегодня или завтра, порядок, время и отметки")
    ]
    for (symbol, title, source) in sources {
      let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
      icon.contentTintColor = .secondaryLabelColor
      icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
      icon.setAccessibilityElement(false)
      let heading = NSTextField(labelWithString: title)
      heading.font = .systemFont(ofSize: 13, weight: .medium)
      let detail = NSTextField(wrappingLabelWithString: source)
      detail.textColor = .secondaryLabelColor
      detail.font = .systemFont(ofSize: 12)
      let labels = NSStackView(views: [heading, detail])
      labels.orientation = .vertical
      labels.alignment = .leading
      labels.spacing = ModernSpacing.xs
      detail.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor).isActive = true
      let sourceRow = NSStackView(views: [icon, labels])
      sourceRow.alignment = .top
      sourceRow.spacing = 8
      widget.addArrangedSubview(sourceRow)
      sourceRow.widthAnchor.constraint(equalTo: widget.widthAnchor).isActive = true
    }
    let widgetHint = NSTextField(wrappingLabelWithString:
      "Малый, средний и большой размеры выбираются в галерее macOS. Система определяет время обновления и режим окраски.")
    widgetHint.textColor = .secondaryLabelColor
    widget.addArrangedSubview(widgetHint)
    widgetHint.widthAnchor.constraint(equalTo: widget.widthAnchor).isActive = true
    let exportHint = NSTextField(wrappingLabelWithString:
      "PDF открытой заметки включает несохранённые изменения.")
    export.addArrangedSubview(exportHint)
    exportHint.widthAnchor.constraint(equalTo: export.widthAnchor).isActive = true
    pdfNotes.setAccessibilityLabel("Заметка для экспорта в PDF")
    pdfNotes.target = self
    pdfNotes.action = #selector(selectPDFNote)
    export.addArrangedSubview(pdfNotes)
    pdfNotes.widthAnchor.constraint(equalTo: export.widthAnchor).isActive = true
    pdfExport.target = self
    pdfExport.action = #selector(exportPDF)
    export.addArrangedSubview(pdfExport)
    pdfStatus.textColor = .secondaryLabelColor
    pdfStatus.setAccessibilityIdentifier("settings.pdf.status")
    pdfStatus.setContentHuggingPriority(.defaultLow, for: .horizontal)
    pdfStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    pdfProgress.style = .spinning
    pdfProgress.controlSize = .small
    pdfProgress.isIndeterminate = true
    pdfProgress.isDisplayedWhenStopped = false
    pdfProgress.isHidden = true
    pdfProgress.setAccessibilityLabel("Создаётся PDF")
    pdfProgress.widthAnchor.constraint(equalToConstant: 16).isActive = true
    pdfProgress.heightAnchor.constraint(equalToConstant: 16).isActive = true
    let pdfFeedback = NSStackView(views: [pdfProgress, pdfStatus])
    pdfFeedback.alignment = .centerY
    pdfFeedback.spacing = 8
    export.addArrangedSubview(pdfFeedback)
    pdfFeedback.widthAnchor.constraint(equalTo: export.widthAnchor).isActive = true
    section("Быстрая заметка", in: keyboard)
    let globalRow = NSStackView(views: [
      NSTextField(labelWithString: "Из любого приложения"), NSView(),
      shortcut, button("Изменить…", #selector(changeShortcut)),
    ])
    shortcut.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    shortcut.textColor = .secondaryLabelColor
    globalRow.spacing = 12
    keyboard.addArrangedSubview(globalRow)
    globalRow.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    var group = ""
    for action in app.noteActions {
      if action.group != group {
        section(action.group, in: keyboard)
        group = action.group
      }
      let title = NSTextField(labelWithString: action.title)
      title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      let label = NSTextField(labelWithString: app.bindingLabel(action))
      label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
      label.textColor = .secondaryLabelColor
      label.alignment = .right
      label.widthAnchor.constraint(equalToConstant: 110).isActive = true
      actionLabels[action.id] = label
      let edit = button("Изменить…", #selector(changeActionShortcut(_:)))
      edit.identifier = NSUserInterfaceItemIdentifier(action.id)
      edit.setAccessibilityLabel("Изменить сочетание: " + action.title)
      let row = NSStackView(views: [title, NSView(), label, edit])
      row.spacing = 12
      keyboard.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    }
    let reset = button("Вернуть стандартные сочетания приложения", #selector(resetActionShortcuts))
    keyboard.addArrangedSubview(reset)
    if let workspace = app.floatingWorkspace {
      let panels = tab("Панели")
      let controls = workspace.makeSettings()
      panels.addArrangedSubview(controls)
      controls.widthAnchor.constraint(equalTo: panels.widthAnchor).isActive = true
    }
    let canvas = editorPage
    section("Доска", in: canvas)
    canvasBackground.addItems(withTitles: ["Как в приложении", "Светлый", "Тёмный", "Свой цвет"])
    for option in canvasGridOptions {
      if option.value == "sparse" || option.value == "squareSparse" {
        canvasGrid.menu?.addItem(.separator())
      }
      canvasGrid.addItem(withTitle: option.title)
      canvasGrid.lastItem?.representedObject = option.value
    }
    canvasBackground.setAccessibilityLabel("Фон доски")
    canvasBackgroundColor.setAccessibilityLabel("Свой цвет фона доски")
    canvasGrid.setAccessibilityLabel("Узор доски")
    for control in [canvasBackground as NSControl, canvasBackgroundColor, canvasGrid] {
      control.target = self
      control.action = #selector(changeCanvasAppearance(_:))
    }
    for controls in [
      [NSTextField(labelWithString: "Фон"), NSView(), canvasBackground, canvasBackgroundColor] as [NSView],
      [NSTextField(labelWithString: "Узор"), NSView(), canvasGrid]
    ] {
      let row = NSStackView(views: controls)
      row.spacing = 12
      row.alignment = .centerY
      canvas.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: canvas.widthAnchor).isActive = true
    }
    refreshCanvasAppearance()
    section("Инструменты доски", in: keyboard)
    canvasShortcutMode.addItems(withTitles: ["Переключать нажатием", "Выбирать удержанием"])
    canvasShortcutMode.item(at: 0)?.representedObject = FreeCanvasShortcutMode.toggle.rawValue
    canvasShortcutMode.item(at: 1)?.representedObject = FreeCanvasShortcutMode.hold.rawValue
    canvasShortcutMode.target = self
    canvasShortcutMode.action = #selector(changeCanvasShortcutMode(_:))
    canvasShortcutMode.setAccessibilityLabel("Режим горячих клавиш инструментов")
    let shortcutModeRow = NSStackView(views: [
      NSTextField(labelWithString: "Выбор инструмента"), NSView(), canvasShortcutMode
    ])
    shortcutModeRow.orientation = .horizontal
    shortcutModeRow.spacing = 8
    keyboard.addArrangedSubview(shortcutModeRow)
    shortcutModeRow.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    for action in FreeCanvasShortcut.allCases {
      let title = NSTextField(labelWithString: action.title)
      let label = NSTextField(labelWithString: "")
      label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
      label.textColor = .secondaryLabelColor
      label.alignment = .right
      label.widthAnchor.constraint(equalToConstant: 110).isActive = true
      canvasShortcutLabels[action] = label
      let edit = button("Изменить…", #selector(editCanvasShortcut(_:)))
      edit.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
      edit.setAccessibilityLabel("Изменить сочетание: " + action.title)
      let row = NSStackView(views: [title, NSView(), label, edit])
      row.spacing = 12
      keyboard.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    }
    keyboard.addArrangedSubview(button("Вернуть стандартные клавиши доски", #selector(resetCanvasShortcuts)))
    canvasShortcutStatus.textColor = .secondaryLabelColor
    keyboard.addArrangedSubview(canvasShortcutStatus)
    canvasShortcutStatus.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    refreshCanvasShortcuts()
    tabView(tabs, didSelect: tabs.selectedTabViewItem)
    refreshWidgetSettings()
    // Scroll views have no intrinsic height; restore the initial intended size
    // after the full tab hierarchy is installed, without resetting on reopen.
    window.setContentSize(initialSize)
    window.center()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func changeStartupScreen() {
    app.defaults.set(startupScreen.indexOfSelectedItem == 0, forKey: "startupShowHome")
  }

  @objc private func toggleWidget() {
    guard WidgetBoardBridge.available else { refreshWidgetSettings(); return }
    let enabled = widgetEnabled.state == .on
    app.defaults.set(enabled, forKey: "widgetEnabled")
    if enabled {
      app.refreshDesktopWidgets()
    } else {
      WidgetBoardBridge.clearSnapshots()
    }
    refreshWidgetSettings()
  }

  @objc private func requestWidgetRefresh() {
    guard WidgetBoardBridge.available && app.defaults.bool(forKey: "widgetEnabled") else {
      refreshWidgetSettings()
      return
    }
    app.refreshDesktopWidgets()
    widgetStatus.stringValue = "Обновление запрошено. Время следующей отрисовки определяет macOS."
  }

  private func refreshWidgetSettings() {
    let available = WidgetBoardBridge.available
    let enabled = app.defaults.bool(forKey: "widgetEnabled")
    widgetEnabled.isEnabled = available
    widgetEnabled.state = enabled ? .on : .off
    refreshWidgets.isEnabled = available && enabled
    if !available {
      widgetStatus.stringValue = "Виджеты недоступны в этой сборке или не подключено общее хранилище."
    } else if enabled {
      widgetStatus.stringValue = "Данные текущей библиотеки доступны виджетам. Добавь их через «Изменить виджеты» в macOS."
    } else {
      widgetStatus.stringValue = "Публикация отключена. macOS может не сразу перерисовать установленные виджеты."
    }
  }

  /// Theme changes must update the layer-backed surfaces as well as native
  /// text. A settings window can remain open while the main theme changes.
  func refreshStyle() {
    theme.selectItem(at: ["system", "light", "dark"].firstIndex(of: app.defaults.string(forKey: "appearance") ?? "system") ?? 0)
    for button in previews {
      let selected = button.tag == theme.indexOfSelectedItem
      button.state = selected ? .on : .off
      button.layer?.borderColor = (selected ? ModernPalette.accent : ModernPalette.line).cgColor
      button.layer?.borderWidth = selected ? 2 : 1
    }
    if let tabs = workspaceTabs { tabView(tabs, didSelect: tabs.selectedTabViewItem) }
    window?.backgroundColor = ModernPalette.surface
    window?.contentView?.layer?.backgroundColor = ModernPalette.surface.cgColor
    workspaceTabs?.layer?.backgroundColor = ModernPalette.canvas.cgColor
    window?.contentView?.needsDisplay = true
  }

  func refresh() {
    refreshWidgetSettings()
    startupScreen.selectItem(at: app.shouldShowHomeOnStartup ? 0 : 1)
    refreshStyle()
    dates.state = app.showDates ? .on : .off
    favoriteNotesFirst.state = app.prioritizeFavoriteNotes ? .on : .off
    notifications.state = app.notificationsEnabled ? .on : .off
    for control in switches {
      control.state = preferences[control.tag].state
      control.isEnabled = preferences[control.tag].isEnabled
    }
    shortcut.stringValue =
      (app.defaults.string(forKey: "quickNoteLabel") ?? "Не назначено")
    folder.stringValue = app.root.path
    refreshPDFNotes()
    refreshCalendarSettings()
    app.floatingWorkspace?.refreshControls()
    for action in app.noteActions {
      actionLabels[action.id]?.stringValue = app.bindingLabel(action)
    }
    refreshCanvasShortcuts()
    refreshCanvasAppearance()
  }

  private func refreshCanvasAppearance() {
    let background = app.defaults.string(forKey: "freeCanvas.background") ?? "theme"
    let grid = app.defaults.string(forKey: "freeCanvas.grid") ?? "regular"
    canvasBackground.selectItem(at: canvasBackgroundValues.firstIndex(of: background) ?? 0)
    let selectedGrid = canvasGrid.itemArray.first { ($0.representedObject as? String) == grid }
      ?? canvasGrid.itemArray.first { ($0.representedObject as? String) == "regular" }
    canvasGrid.select(selectedGrid)
    canvasBackgroundColor.isEnabled = background == "custom"
    let hex = app.defaults.string(forKey: "freeCanvas.backgroundHex") ?? "#242428"
    let rgb = UInt32(hex.dropFirst(hex.hasPrefix("#") ? 1 : 0), radix: 16) ?? 0x242428
    canvasBackgroundColor.color = NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
      green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  @objc private func changeCanvasAppearance(_ sender: NSControl) {
    if sender === canvasBackground, canvasBackgroundValues.indices.contains(canvasBackground.indexOfSelectedItem) {
      let value = canvasBackgroundValues[canvasBackground.indexOfSelectedItem]
      app.defaults.set(value, forKey: "freeCanvas.background")
      canvasBackgroundColor.isEnabled = value == "custom"
    } else if sender === canvasGrid, let value = canvasGrid.selectedItem?.representedObject as? String {
      app.defaults.set(value, forKey: "freeCanvas.grid")
    } else if sender === canvasBackgroundColor, let color = canvasBackgroundColor.color.usingColorSpace(.sRGB) {
      let channel: (CGFloat) -> Int = { Int((min(1, max(0, $0)) * 255).rounded()) }
      app.defaults.set(String(format: "#%02X%02X%02X",
        channel(color.redComponent), channel(color.greenComponent), channel(color.blueComponent)),
        forKey: "freeCanvas.backgroundHex")
    } else { return }
    NotificationCenter.default.post(name: Notification.Name("SimpleNotesFreeCanvasAppearanceChanged"), object: nil)
  }

  @objc private func changeCanvasShortcutMode(_ sender: NSPopUpButton) {
    guard let raw = sender.selectedItem?.representedObject as? String,
      let mode = FreeCanvasShortcutMode(rawValue: raw) else { return }
    app.defaults.set(mode.rawValue, forKey: FreeCanvasShortcutMode.key)
  }

  private func refreshCanvasShortcuts() {
    let mode = FreeCanvasShortcutMode.current(app.defaults)
    canvasShortcutMode.select(canvasShortcutMode.itemArray.first { ($0.representedObject as? String) == mode.rawValue })
    for action in FreeCanvasShortcut.allCases {
      canvasShortcutLabels[action]?.stringValue = FreeCanvasShortcut.bindingLabel(action.binding(app.defaults))
    }
  }

  @objc private func editCanvasShortcut(_ sender: NSButton) {
    guard let rawValue = sender.identifier?.rawValue,
      let action = FreeCanvasShortcut(rawValue: rawValue)
    else { return }
    let current = action.binding(app.defaults)
    let hasMouseButton = FreeCanvasShortcut.mouseButton(in: current) != nil
    let field = NSTextField(string: hasMouseButton ? "" : current.uppercased())
    field.frame = NSRect(x: 0, y: 35, width: 300, height: 24)
    field.placeholderString = "Одна буква"
    field.setAccessibilityLabel("Клавиша для инструмента «" + action.title + "»")
    let mouseRecorder = CanvasSideButtonRecorder(binding: hasMouseButton ? current : nil)
    mouseRecorder.frame = NSRect(x: 0, y: 0, width: 300, height: 28)
    mouseRecorder.onCapture = { [weak field] _ in field?.stringValue = "" }
    let inputs = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 59))
    inputs.addSubview(field)
    inputs.addSubview(mouseRecorder)
    let alert = NSAlert()
    alert.messageText = "Сочетание для инструмента «" + action.title + "»"
    alert.accessoryView = inputs
    alert.addButton(withTitle: "Назначить")
    alert.addButton(withTitle: "Отключить")
    alert.addButton(withTitle: "Отмена")
    alert.window.initialFirstResponder = field
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let value: String
      if text.count == 1, text.first?.isLetter == true { value = text }
      else if text.isEmpty, let mouseBinding = mouseRecorder.mouseBinding { value = mouseBinding }
      else {
        canvasShortcutStatus.stringValue = "Сочетание не изменено: введи одну букву или нажми кнопку мыши."
        return
      }
      if let other = FreeCanvasShortcut.allCases.first(where: { $0 != action && $0.binding(app.defaults) == value }) {
        canvasShortcutStatus.stringValue = FreeCanvasShortcut.bindingLabel(value) + " уже назначено: «" + other.title + "»."
        return
      }
      app.defaults.set(value, forKey: action.key)
      canvasShortcutStatus.stringValue = "Сочетание назначено: «" + action.title + "»."
    case .alertSecondButtonReturn:
      app.defaults.set("", forKey: action.key)
      canvasShortcutStatus.stringValue = "Клавиша отключена: «" + action.title + "»."
    default:
      return
    }
    refreshCanvasShortcuts()
  }

  @objc private func resetCanvasShortcuts() {
    for action in FreeCanvasShortcut.allCases { app.defaults.removeObject(forKey: action.key) }
    refreshCanvasShortcuts()
    canvasShortcutStatus.stringValue = "Стандартные клавиши доски восстановлены."
  }

  func windowDidBecomeKey(_ notification: Notification) { app.refreshCalendarControls() }

  func refreshCalendarSettings() {
    if app.calendarBackend.authorization == .authorized { calendarAccessError = "" }
    calendarIntegration.isEnabled = calendarAccessRequest == nil
    calendarPermissionsButton.isHidden = app.calendarBackend.authorization == .authorized
      || app.calendarBackend.authorization == .notDetermined
    calendarIntegration.state = (app.calendarIntegrationAvailable || calendarAccessRequest != nil) ? .on : .off
    if calendarAccessRequest != nil {
      calendarStatus.stringValue = "Подтверди доступ в системном запросе macOS…"
    } else if !calendarAccessError.isEmpty {
      calendarStatus.stringValue = calendarAccessError
    } else {
      switch app.calendarBackend.authorization {
      case .authorized:
        calendarStatus.stringValue = app.calendarIntegrationAvailable
          ? "Календарь подключён."
          : "Календарь отключён."
      case .notDetermined:
        calendarStatus.stringValue = "При подключении macOS запросит доступ."
      case .limited:
        calendarStatus.stringValue = "Для обновления событий нужен полный доступ к Календарю."
      case .denied:
        calendarStatus.stringValue = "Разреши доступ к Календарю в настройках macOS."
      }
    }
  }
  @objc func toggleCalendarIntegration() {
    calendarAccessError = ""
    guard calendarIntegration.state == .on else {
      calendarAccessRequest = nil
      app.defaults.set(false, forKey: "calendarIntegrationEnabled")
      app.refreshCalendarControls()
      return
    }
    if app.calendarBackend.authorization == .authorized {
      app.defaults.set(true, forKey: "calendarIntegrationEnabled")
      app.refreshCalendarControls()
      return
    }
    let request = UUID()
    calendarAccessRequest = request
    app.defaults.set(false, forKey: "calendarIntegrationEnabled")
    refreshCalendarSettings()
    app.calendarBackend.requestAccess { [weak self] allowed, error in
      guard let self = self, self.calendarAccessRequest == request else { return }
      self.calendarAccessRequest = nil
      let enabled = allowed && self.app.calendarBackend.authorization == .authorized
      self.app.defaults.set(enabled, forKey: "calendarIntegrationEnabled")
      if !enabled {
        self.calendarAccessError = error?.localizedDescription ?? "Разрешение не предоставлено. Кнопки календаря скрыты; доступ можно изменить в системных настройках macOS."
      }
      self.app.refreshCalendarControls()
    }
  }
  @objc func openCalendarPermissions() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
  }

  func refreshPDFNotes() {
    let preferred = pdfSelection.selectedURL ?? app.currentURL
    do {
      var scanner = NoteIndexScanner(root: app.root, order: [:], cache: [:])
      func files(_ nodes: [NoteNode]) -> [URL] {
        nodes.flatMap { $0.isFolder ? files($0.children) : [$0.url] }
      }
      let notes = files(try scanner.scan()).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
      pdfSelection = PDFNoteSelection(notes: notes, preferred: preferred)
      pdfNotes.removeAllItems()
      pdfNotes.addItems(withTitles: notes.map { String($0.path.dropFirst(app.root.path.count + 1)) })
      pdfNotes.selectItem(at: pdfSelection.selectedIndex)
      pdfNotes.isEnabled = !exportingPDF && !notes.isEmpty
      pdfExport.isEnabled = !exportingPDF && pdfSelection.selectedURL != nil
      refreshPDFStatus()
    } catch {
      pdfSelection = PDFNoteSelection(notes: [], preferred: nil)
      pdfNotes.removeAllItems()
      pdfNotes.isEnabled = false
      pdfExport.isEnabled = false
      if !exportingPDF {
        pdfOutcome = (app.root, nil, error.localizedDescription, true)
      }
      refreshPDFStatus()
    }
  }
  private func refreshPDFStatus() {
    pdfProgress.isHidden = !exportingPDF
    if exportingPDF {
      pdfProgress.startAnimation(nil)
      pdfStatus.textColor = .secondaryLabelColor
      pdfStatus.stringValue = "Создаётся PDF…"
      return
    }
    pdfProgress.stopAnimation(nil)
    if let outcome = pdfOutcome,
       outcome.library == app.root && outcome.note == pdfSelection.selectedURL {
      pdfStatus.textColor = outcome.isError ? .systemRed : .secondaryLabelColor
      pdfStatus.stringValue = outcome.message
    } else {
      pdfOutcome = nil
      pdfStatus.textColor = .secondaryLabelColor
      pdfStatus.stringValue = pdfSelection.notes.isEmpty ? "Сначала сохрани хотя бы одну заметку." : ""
    }
  }
  @objc func selectPDFNote() {
    pdfOutcome = nil
    pdfSelection.selectedIndex = pdfNotes.indexOfSelectedItem
    pdfExport.isEnabled = !exportingPDF && pdfSelection.selectedURL != nil
    refreshPDFStatus()
  }
  @objc func exportPDF() {
    guard !exportingPDF else { return }
    guard !app.saveInProgress else {
      pdfOutcome = (app.root, pdfSelection.selectedURL, "Дождись завершения сохранения заметки и повтори экспорт.", true)
      refreshPDFStatus()
      return
    }
    let sourceLibrary = app.root
    do {
      try pdfSelection.export { url in
        let note: NoteVersion
        if url == app.currentURL {
          note = NoteVersion(title: app.titleField.stringValue, body: app.editor.string)
        } else {
          note = NoteVersion.read(try String(contentsOf: url, encoding: .utf8), url: url)
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".pdf"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileReadNoSuchFile) }
        exportingPDF = true
        pdfOutcome = nil
        pdfExport.isEnabled = false
        pdfNotes.isEnabled = false
        refreshPDFStatus()
        pdfExporter.export(note: note, to: destination, resources: resources) { [weak self] result in
          guard let self = self else { return }
          self.exportingPDF = false
          self.pdfExport.isEnabled = self.pdfSelection.selectedURL != nil
          self.pdfNotes.isEnabled = !self.pdfSelection.notes.isEmpty
          switch result {
          case .success(let destination):
            self.pdfOutcome = (sourceLibrary, url, "PDF сохранён: " + destination.path, false)
          case .failure(let error):
            self.pdfOutcome = (sourceLibrary, url, "Ошибка экспорта: " + error.localizedDescription, true)
          }
          self.refreshPDFStatus()
        }
      }
    } catch {
      pdfOutcome = (sourceLibrary, pdfSelection.selectedURL, "Ошибка экспорта: " + error.localizedDescription, true)
      refreshPDFStatus()
    }
  }

  @objc func chooseFont() { app.chooseEditorFont() }
  @objc func importStyle() { app.importEditorStyle() }
  @objc func resetStyle() { app.resetEditorStyle() }
  @objc func changeTheme() {
    let item = NSMenuItem()
    item.representedObject = ["system", "light", "dark"][theme.indexOfSelectedItem]
    app.changeTheme(item)
  }
  @objc func toggle(_ sender: NSButton) {
    switch sender {
    case dates: app.toggleDate()
    case favoriteNotesFirst:
      app.defaults.set(sender.state == .on, forKey: "prioritizeFavoriteNotes")
      app.applySearch()
    default:
      if sender.state == .on {
        app.enableNotifications { [weak self] granted in
          if granted { self?.app.rescheduleReminders() }
          self?.refresh()
        }
      } else {
        app.toggleNotifications()
      }
    }
    refresh()
  }
  @objc func changeShortcut() {
    app.configureQuickNoteShortcut()
    refresh()
  }
  @objc func changeFolder() {
    app.chooseStorage()
    refresh()
  }
  @objc func changeActionShortcut(_ sender: NSButton) {
    guard let id = sender.identifier?.rawValue else { return }
    app.configureActionShortcut(id)
    refresh()
  }
  @objc func resetActionShortcuts() {
    if let key = app.defaults.string(forKey: "quickNoteServiceCharacter"),
      let conflict = app.noteActions.first(where: {
        $0.key == key
          && $0.modifiers
            == app.eventModifiers(UInt32(app.defaults.integer(forKey: "quickNoteModifiers")))
      })
    {
      app.showError(
        "Стандартное сочетание «\(conflict.title)» занято быстрой заметкой. Сначала измени её сочетание."
      )
      return
    }
    app.defaults.removeObject(forKey: "actionShortcuts")
    app.updateActionShortcuts()
    refresh()
  }
  @objc func openFolder() { app.openAllNotes() }
  @objc func openTopic() { app.openFolder() }
}

private final class SettingsDocumentView: NSView {
  override var isFlipped: Bool { true }
}
