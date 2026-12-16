import Cocoa
import UniformTypeIdentifiers

final class NotesSettingsController: NSWindowController, NSWindowDelegate {
  unowned let app: NotesApp
  let widgetEnabled = NSButton(checkboxWithTitle: "Показывать полотно в виджете macOS", target: nil, action: nil)
  let calendarIntegration = NSButton(checkboxWithTitle: "Разрешить интеграцию с Календарём", target: nil, action: nil)
  let calendarStatus = NSTextField(wrappingLabelWithString: "")
  var calendarAccessRequest: UUID?
  var calendarAccessError = ""
  var workspaceTabs: NSTabView?
  let theme = NSPopUpButton()
  let pdfNotes = NSPopUpButton()
  let pdfExport = ModernButton(title: "Экспортировать PDF…", target: nil, action: nil)
  let pdfStatus = NSTextField(wrappingLabelWithString: "")
  let pdfExporter = NotePDFExporter()
  var pdfSelection = PDFNoteSelection(notes: [], preferred: nil)
  var exportingPDF = false
  let dates = NSButton(checkboxWithTitle: "Показывать дату заметки", target: nil, action: nil)
  let hide = NSButton(
    checkboxWithTitle: "Скрывать меню при уходе курсора", target: nil, action: nil)
  let reverse = NSButton(checkboxWithTitle: "Обратное направление свайпа", target: nil, action: nil)
  let disableSwipe = NSButton(checkboxWithTitle: "Выключить свайп", target: nil, action: nil)
  let notifications = NSButton(
    checkboxWithTitle: "Уведомления о заметках", target: nil, action: nil)
  let hideReminderPanel = NSButton(checkboxWithTitle: "Скрыть меню напоминаний", target: nil, action: nil)
  let shortcut = NSTextField(labelWithString: "")
  var actionLabels: [String: NSTextField] = [:]
  let folder = NSTextField(wrappingLabelWithString: "")

  init(app: NotesApp) {
    self.app = app
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 700, height: 650),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.minSize = NSSize(width: 650, height: 560)
    window.title = "Настройки SimpleNotes"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.delegate = self
    window.center()
    let tabs = NSTabView()
    workspaceTabs = tabs
    tabs.translatesAutoresizingMaskIntoConstraints = false
    let contentView = NSView()
    contentView.wantsLayer = true
    contentView.layer?.backgroundColor = ModernPalette.surface.cgColor
    window.backgroundColor = ModernPalette.surface
    window.contentView = contentView
    contentView.addSubview(tabs)
    NSLayoutConstraint.activate([
      tabs.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      tabs.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
      tabs.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
      tabs.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
    ])
    func tab(_ title: String) -> NSStackView {
      let item = NSTabViewItem(identifier: title)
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
      stack.spacing = 12
      stack.translatesAutoresizingMaskIntoConstraints = false
      document.addSubview(stack)
      NSLayoutConstraint.activate([
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
        stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
        stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
        stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
      ])
      item.view = scroll
      tabs.addTabViewItem(item)
      return stack
    }
    let stack = tab("Основные")
    func heading(_ title: String) {
      let label = NSTextField(labelWithString: title)
      label.font = .boldSystemFont(ofSize: 14)
      stack.addArrangedSubview(label)
    }
    func row(_ views: NSView...) {
      let row = NSStackView(views: views)
      row.spacing = 12
      row.alignment = .centerY
      stack.addArrangedSubview(row)
    }
    func button(_ title: String, _ action: Selector) -> NSButton {
      ModernButton(title: title, target: self, action: action)
    }
    func divider() {
      let line = NSBox()
      line.boxType = .separator
      stack.addArrangedSubview(line)
      line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    heading("Оформление")
    theme.addItems(withTitles: ["Системная", "Светлая", "Тёмная", "Графит · лавандовый акцент", "Матовый оранжевый"])
    theme.target = self
    theme.action = #selector(changeTheme)
    row(NSTextField(labelWithString: "Тема приложения"), theme)
    row(button("Шрифт…", #selector(chooseFont)), button("Загрузить стиль…", #selector(importStyle)),
      button("Сбросить стиль", #selector(resetStyle)))
    let styleHint = NSTextField(wrappingLabelWithString: "Шрифт и стиль применяются ко всему тексту заметок. Свой стиль — файл JSON; формат описан в README.")
    styleHint.textColor = .secondaryLabelColor
    stack.addArrangedSubview(styleHint)
    styleHint.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    stack.addArrangedSubview(dates)
    divider()
    heading("Боковое меню")
    stack.addArrangedSubview(hide)
    stack.addArrangedSubview(reverse)
    stack.addArrangedSubview(disableSwipe)
    let hint = NSTextField(labelWithString: "Два пальца влево — открыть, вправо — скрыть.")
    hint.textColor = .secondaryLabelColor
    stack.addArrangedSubview(hint)
    divider()
    heading("Напоминания")
    stack.addArrangedSubview(notifications)
    stack.addArrangedSubview(hideReminderPanel)
    let remindersHint = NSTextField(wrappingLabelWithString: "Потяни верхнюю границу блока вверх, чтобы видеть больше записей. Уменьшение до минимума скрывает блок.")
    remindersHint.textColor = .secondaryLabelColor
    stack.addArrangedSubview(remindersHint)
    remindersHint.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    divider()
    heading("Папка заметок")
    folder.isSelectable = true
    folder.font = .systemFont(ofSize: 12)
    folder.textColor = .secondaryLabelColor
    stack.addArrangedSubview(folder)
    folder.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    row(
      button("Выбрать папку…", #selector(changeFolder)),
      button("Открыть в Finder", #selector(openFolder)),
      button("Папка выбранной темы", #selector(openTopic)))
    for control in [dates, hide, reverse, disableSwipe, notifications, hideReminderPanel] {
      control.target = self
      control.action = #selector(toggle(_:))
    }
    let calendarTab = tab("Календарь")
    let calendarHeading = NSTextField(labelWithString: "Заметки в календаре")
    calendarHeading.font = .systemFont(ofSize: 18, weight: .semibold)
    calendarTab.addArrangedSubview(calendarHeading)
    let calendarHint = NSTextField(wrappingLabelWithString:
      "Включи интеграцию и разреши доступ macOS. После этого кнопка «В календарь» появится в обычном окне, быстрой записи и библиотеке. Доступ позволяет создавать и обновлять связанные события.")
    calendarTab.addArrangedSubview(calendarHint)
    calendarHint.widthAnchor.constraint(equalTo: calendarTab.widthAnchor).isActive = true
    calendarIntegration.target = self
    calendarIntegration.action = #selector(toggleCalendarIntegration)
    calendarTab.addArrangedSubview(calendarIntegration)
    calendarStatus.textColor = .secondaryLabelColor
    calendarTab.addArrangedSubview(calendarStatus)
    calendarStatus.widthAnchor.constraint(equalTo: calendarTab.widthAnchor).isActive = true
    calendarTab.addArrangedSubview(button("Разрешения календаря в macOS…", #selector(openCalendarPermissions)))
    let calendarDetails = NSTextField(wrappingLabelWithString:
      "В событии будут название и читаемый текст заметки, выбранные дата и время, ссылка обратно в SimpleNotes. Изменения сохранённой заметки обновляют то же событие. Выключение интеграции скрывает кнопки и останавливает обновление; уже созданные события сохраняются. Удалить событие можно через кнопку «В календаре».")
    calendarDetails.textColor = .secondaryLabelColor
    calendarTab.addArrangedSubview(calendarDetails)
    calendarDetails.widthAnchor.constraint(equalTo: calendarTab.widthAnchor).isActive = true
    let widget = tab("Виджет")
    widgetEnabled.target = self; widgetEnabled.action = #selector(toggleWidget)
    widget.addArrangedSubview(widgetEnabled)
    let widgetHint = NSTextField(wrappingLabelWithString: WidgetBoardBridge.available
      ? "После включения добавь «Полотно дат» через системное «Изменить виджеты». Размер карточек на полотне задаёт их приоритет."
      : "Подготовлен настоящий модуль WidgetKit. Он пока не установлен: для сборки расширения и App Group нужен Xcode. Закреплённое окно полотна остаётся отдельной возможностью и не заменяет системный виджет.")
    widgetHint.textColor = .secondaryLabelColor; widget.addArrangedSubview(widgetHint)
    widgetHint.widthAnchor.constraint(equalTo: widget.widthAnchor).isActive = true
    let export = tab("Экспорт PDF")
    let exportHeading = NSTextField(labelWithString: "Экспорт в PDF")
    exportHeading.font = .boldSystemFont(ofSize: 14)
    export.addArrangedSubview(exportHeading)
    let exportHint = NSTextField(wrappingLabelWithString:
      "Выбери заметку и место сохранения PDF. Markdown, таблицы, формулы и цвета сохраняются. Для открытой заметки экспортируется текущий текст редактора.")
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
    export.addArrangedSubview(pdfStatus)
    pdfStatus.widthAnchor.constraint(equalTo: export.widthAnchor).isActive = true
    let keyboard = tab("Горячие клавиши")
    let description = NSTextField(
      wrappingLabelWithString:
        "Быстрая заметка запускает приложение из других окон. Остальные сочетания действуют внутри SimpleNotes. Нажми «Изменить», чтобы назначить своё сочетание или вернуть стандартное."
    )
    description.textColor = .secondaryLabelColor
    keyboard.addArrangedSubview(description)
    description.widthAnchor.constraint(equalTo: keyboard.widthAnchor).isActive = true
    let globalRow = NSStackView(views: [
      NSTextField(labelWithString: "Быстрая заметка из любого приложения"),
      shortcut, button("Изменить…", #selector(changeShortcut)),
    ])
    shortcut.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    shortcut.textColor = .secondaryLabelColor
    globalRow.spacing = 12
    keyboard.addArrangedSubview(globalRow)
    var group = ""
    for action in app.noteActions {
      if action.group != group {
        let heading = NSTextField(labelWithString: action.group)
        heading.font = .boldSystemFont(ofSize: 14)
        keyboard.addArrangedSubview(heading)
        keyboard.setCustomSpacing(8, after: heading)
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
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func toggleWidget() {
    app.defaults.set(widgetEnabled.state == .on, forKey: "widgetEnabled")
    if let cards = try? DateBoardStore(defaults: app.defaults).load(app.root) { WidgetBoardBridge.publish(cards) }
  }
  func refresh() {
    widgetEnabled.isEnabled = WidgetBoardBridge.available
    widgetEnabled.state = app.defaults.bool(forKey: "widgetEnabled") ? .on : .off
    theme.selectItem(
      at: ["system", "light", "dark", "graphite", "matteOrange"].firstIndex(
        of: app.defaults.string(forKey: "appearance") ?? "system") ?? 0)
    dates.state = app.showDates ? .on : .off
    hide.state = app.autoHide.state
    reverse.state = app.defaults.bool(forKey: "reverseSidebarSwipe") ? .on : .off
    disableSwipe.state = app.defaults.bool(forKey: "disableSidebarSwipe") ? .on : .off
    reverse.isEnabled = disableSwipe.state == .off
    notifications.state = app.notificationsEnabled ? .on : .off
    hideReminderPanel.state = app.reminderSidebarHidden ? .on : .off
    shortcut.stringValue =
      (app.defaults.string(forKey: "quickNoteLabel") ?? "Не назначено")
    folder.stringValue = app.root.path
    refreshPDFNotes()
    refreshCalendarSettings()
    app.floatingWorkspace?.refreshControls()
    for action in app.noteActions {
      actionLabels[action.id]?.stringValue = app.bindingLabel(action)
    }
  }

  func windowDidBecomeKey(_ notification: Notification) { app.refreshCalendarControls() }

  func refreshCalendarSettings() {
    if app.calendarBackend.authorization == .authorized { calendarAccessError = "" }
    calendarIntegration.isEnabled = calendarAccessRequest == nil
    calendarIntegration.state = (app.calendarIntegrationAvailable || calendarAccessRequest != nil) ? .on : .off
    if calendarAccessRequest != nil {
      calendarStatus.stringValue = "Подтверди доступ в системном запросе macOS…"
    } else if !calendarAccessError.isEmpty {
      calendarStatus.stringValue = calendarAccessError
    } else {
      switch app.calendarBackend.authorization {
      case .authorized:
        calendarStatus.stringValue = app.calendarIntegrationAvailable
          ? "Доступ предоставлен. Кнопки «В календарь» доступны."
          : "Доступ macOS предоставлен. Включи интеграцию, чтобы показать кнопки."
      case .notDetermined:
        calendarStatus.stringValue = "Интеграция выключена. При включении macOS запросит разрешение."
      case .limited:
        calendarStatus.stringValue = "Нужен полный доступ к календарям для обновления связанных событий. Включи интеграцию, чтобы запросить его."
      case .denied:
        calendarStatus.stringValue = "Доступ к календарю запрещён. Разреши его в системных настройках macOS, затем включи интеграцию."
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
      if !exportingPDF { pdfStatus.stringValue = notes.isEmpty ? "Сначала сохрани хотя бы одну заметку." : "" }
    } catch {
      pdfSelection = PDFNoteSelection(notes: [], preferred: nil)
      pdfNotes.removeAllItems()
      pdfNotes.isEnabled = false
      pdfExport.isEnabled = false
      pdfStatus.stringValue = error.localizedDescription
    }
  }
  @objc func selectPDFNote() {
    pdfSelection.selectedIndex = pdfNotes.indexOfSelectedItem
    pdfExport.isEnabled = !exportingPDF && pdfSelection.selectedURL != nil
  }
  @objc func exportPDF() {
    guard !exportingPDF, !app.saveInProgress else { return }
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
        pdfExport.isEnabled = false
        pdfNotes.isEnabled = false
        pdfStatus.stringValue = "Создаётся PDF…"
        pdfExporter.export(note: note, to: destination, resources: resources) { [weak self] result in
          guard let self = self else { return }
          self.exportingPDF = false
          self.pdfExport.isEnabled = self.pdfSelection.selectedURL != nil
          self.pdfNotes.isEnabled = !self.pdfSelection.notes.isEmpty
          switch result {
          case .success(let url): self.pdfStatus.stringValue = "✓ Сохранено: " + url.path
          case .failure(let error): self.pdfStatus.stringValue = "Ошибка экспорта: " + error.localizedDescription
          }
        }
      }
    } catch { pdfStatus.stringValue = "Ошибка экспорта: " + error.localizedDescription }
  }

  @objc func chooseFont() { app.chooseEditorFont() }
  @objc func importStyle() { app.importEditorStyle() }
  @objc func resetStyle() { app.resetEditorStyle() }
  @objc func changeTheme() {
    let item = NSMenuItem()
    item.representedObject = ["system", "light", "dark", "graphite", "matteOrange"][theme.indexOfSelectedItem]
    app.changeTheme(item)
  }
  @objc func toggle(_ sender: NSButton) {
    switch sender {
    case hideReminderPanel: app.toggleReminderSidebar()
    case dates: app.toggleDate()
    case hide: app.toggleAutoHide()
    case disableSwipe: app.defaults.set(sender.state == .on, forKey: "disableSidebarSwipe")
    case reverse: app.defaults.set(sender.state == .on, forKey: "reverseSidebarSwipe")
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
