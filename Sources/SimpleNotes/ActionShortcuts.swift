import Carbon
import Cocoa

struct NoteAction {
  let id: String
  let title: String
  let group: String
  var key = ""
  var modifiers: NSEvent.ModifierFlags = [.command]
  var formatTag: Int?
}

extension NotesApp {
  var noteActions: [NoteAction] {
    [
      NoteAction(id: "new", title: "Новая заметка", group: "Заметки", key: "n"),
      NoteAction(id: "normalWindow", title: "Открыть обычное окно", group: "Заметки", key: "\r", modifiers: [.command, .shift]),
      NoteAction(id: "save", title: "Сохранить заметку", group: "Заметки", key: "s"),
      NoteAction(
        id: "topic", title: "Новая папка", group: "Заметки", key: "n", modifiers: [.command, .shift]),
      NoteAction(id: "search", title: "Поиск по всем заметкам", group: "Навигация", key: "o",
        modifiers: [.command, .shift]),
      NoteAction(id: "refresh", title: "Обновить список", group: "Навигация", key: "r"),
      NoteAction(id: "noteFind", title: "Поиск в открытой заметке", group: "Навигация", key: "f"),
      NoteAction(id: "noteFindNext", title: "Следующее совпадение", group: "Навигация", key: "g"),
      NoteAction(id: "noteFindPrevious", title: "Предыдущее совпадение", group: "Навигация", key: "g", modifiers: [.command, .shift]),
      NoteAction(
        id: "sidebar", title: "Показать / скрыть библиотеку", group: "Навигация", key: "m",
        modifiers: [.command, .shift]),
      NoteAction(
        id: "preview", title: "Чтение", group: "Навигация", key: "p",
        modifiers: [.command, .shift]),
      NoteAction(id: "readingFocus", title: "Режим фокуса", group: "Навигация", key: "f",
        modifiers: [.command, .shift]),
      NoteAction(id: "editor", title: "Редактировать текст", group: "Навигация", key: "e"),
      NoteAction(id: "recent", title: "Недавние заметки", group: "Навигация"),
      NoteAction(id: "folder", title: "Открыть папку темы в Finder", group: "Навигация"),
      NoteAction(id: "dateBoard", title: "Полотно дат", group: "Навигация", key: "d", modifiers: [.command, .shift]),
      NoteAction(id: "noteToDateBoard", title: "Заметку на полотно дат…", group: "Навигация"),
      NoteAction(id: "library", title: "Открыть всю библиотеку в Finder", group: "Навигация"),
      NoteAction(id: "zoomIn", title: "Увеличить масштаб", group: "Масштаб", key: "="),
      NoteAction(id: "zoomOut", title: "Уменьшить масштаб", group: "Масштаб", key: "-"),
      NoteAction(id: "zoomReset", title: "Масштаб 100%", group: "Масштаб", key: "0"),
      NoteAction(id: "bold", title: "Жирный", group: "Форматирование", key: "b", formatTag: 1),
      NoteAction(id: "italic", title: "Курсив", group: "Форматирование", key: "i", formatTag: 2),
      NoteAction(
        id: "heading1", title: "Крупный заголовок", group: "Форматирование", formatTag: 101),
      NoteAction(
        id: "heading2", title: "Средний заголовок", group: "Форматирование", formatTag: 102),
      NoteAction(id: "heading3", title: "Малый заголовок", group: "Форматирование", formatTag: 103),
      NoteAction(
        id: "bullets", title: "Маркированный список", group: "Форматирование", formatTag: 3),
      NoteAction(
        id: "numbers", title: "Нумерованный список", group: "Форматирование", formatTag: 4),
      NoteAction(id: "tasks", title: "Список задач", group: "Форматирование", formatTag: 5),
      NoteAction(id: "quote", title: "Цитата", group: "Форматирование", formatTag: 6),
      NoteAction(id: "code", title: "Код", group: "Форматирование", formatTag: 7),
      NoteAction(
        id: "link", title: "Добавить ссылку", group: "Форматирование", key: "k", formatTag: 8),
      NoteAction(id: "actions", title: "Действия с заметкой / папкой", group: "Работа с файлами"),
      NoteAction(id: "rename", title: "Переименовать запись / папку", group: "Работа с файлами"),
      NoteAction(id: "duplicate", title: "Создать копию", group: "Работа с файлами"),
      NoteAction(id: "trash", title: "Переместить в Корзину…", group: "Работа с файлами"),
      NoteAction(id: "reminder", title: "Напомнить о заметке…", group: "Напоминания"),
      NoteAction(id: "cancelReminder", title: "Отменить напоминание", group: "Напоминания"),
      NoteAction(
        id: "notifications", title: "Включить / выключить уведомления", group: "Напоминания"),
      NoteAction(id: "dates", title: "Показать / скрыть дату", group: "Оформление"),
      NoteAction(id: "autoHide", title: "Автоскрытие библиотеки", group: "Оформление"),
      NoteAction(id: "theme", title: "Следующая тема приложения", group: "Оформление"),
    ]
  }

  func actionBinding(_ action: NoteAction) -> (String, NSEvent.ModifierFlags) {
    let saved = defaults.dictionary(forKey: "actionShortcuts") as? [String: [String: Any]] ?? [:]
    guard let binding = saved[action.id], let key = binding["key"] as? String,
      let modifiers = binding["modifiers"] as? UInt
    else {
      // The new quick-open default must not steal an existing custom or global
      // shortcut from an older installation. Keep it unbound on conflict.
      if action.id == "search", !action.key.isEmpty,
        shortcutConflict(key: action.key, modifiers: action.modifiers, excluding: action.id) != nil {
        return ("", [])
      }
      return (action.key, action.modifiers)
    }
    return (key, NSEvent.ModifierFlags(rawValue: modifiers))
  }

  // The key-binding model stays unchanged; only the menu placement changes.
  // One menu item per configurable action keeps shortcuts and the menu in sync.
  private func addShortcutItems(_ ids: [String], to menu: NSMenu) {
    for id in ids {
      guard let action = noteActions.first(where: { $0.id == id }) else { continue }
      let item = NSMenuItem(title: action.title, action: #selector(performNoteAction(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = action.id
      shortcutMenuItems[action.id] = item
      menu.addItem(item)
    }
  }

  private func addMenuCommand(_ title: String, _ selector: Selector, to menu: NSMenu) {
    let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
    item.target = self
    menu.addItem(item)
  }

  func installActionShortcuts(in menu: NSMenu) {
    let actions = NSMenu(title: "Заметка")
    notesActionsMenu = actions
    actions.delegate = self
    addShortcutItems(["new", "normalWindow", "save", "topic"], to: actions)
    actions.addItem(.separator())
    addShortcutItems(["rename", "duplicate"], to: actions)
    addMenuCommand("В избранное / убрать из избранного", #selector(toggleActiveFavoriteFromMenu), to: actions)
    let move = NSMenuItem(title: "Переместить в…", action: nil, keyEquivalent: "")
    move.submenu = NSMenu(title: "Переместить в…")
    actions.addItem(move)
    addMenuCommand("Материалы заметки…", #selector(showNoteAttachments), to: actions)
    addMenuCommand("История версий…", #selector(showNoteHistory), to: actions)
    addMenuCommand("Экспорт PDF…", #selector(openPDFExportSettings), to: actions)
    addMenuCommand("Экспорт доски…", #selector(exportNoteBoardFromMenu), to: actions)
    addMenuCommand("В календарь…", #selector(showCalendarFromMenu), to: actions)
    actions.addItem(.separator())
    addShortcutItems(["reminder", "cancelReminder", "trash", "actions"], to: actions)
    addMenuCommand("Группировать заметки по смыслу…", #selector(groupNotesByMeaning), to: actions)
    let notesItem = NSMenuItem(title: "Заметка", action: nil, keyEquivalent: "")
    notesItem.submenu = actions
    menu.insertItem(notesItem, at: 1)

    let insertion = NSMenu(title: "Вставка")
    insertionActionsMenu = insertion
    insertion.delegate = self
    addShortcutItems(["link", "tasks"], to: insertion)
    addMenuCommand("Создать отдельную доску…", #selector(showNoteBoardFromMenu), to: insertion)
    addMenuCommand("Ссылка на заметку…", #selector(showNoteLinkPickerFromMenu), to: insertion)
    let insertItem = NSMenuItem(title: "Вставка", action: nil, keyEquivalent: "")
    insertItem.submenu = insertion
    menu.insertItem(insertItem, at: 2)

    let planning = NSMenu(title: "План")
    addMenuCommand("План дня", #selector(showDayPlanFromMenu), to: planning)
    addMenuCommand("Напоминания", #selector(showAllReminders), to: planning)
    addShortcutItems(["dateBoard", "noteToDateBoard", "notifications"], to: planning)
    let planItem = NSMenuItem(title: "План", action: nil, keyEquivalent: "")
    planItem.submenu = planning
    menu.insertItem(planItem, at: 3)

    if let editMenu = menu.items.compactMap(\.submenu).first(where: { $0.title == "Правка" }) {
      editMenu.addItem(.separator())
      let formatItem = NSMenuItem(title: "Форматирование", action: nil, keyEquivalent: "")
      let formats = NSMenu(title: "Форматирование")
      addShortcutItems(["bold", "italic", "heading1", "heading2", "heading3", "bullets", "numbers", "quote", "code"], to: formats)
      formatItem.submenu = formats
      editMenu.addItem(formatItem)
    }
    // Register the whole shortcut map before constructing the native window.
    // The workspace replaces this initial View menu with its panel-aware one.
    let initialView = NSMenu(title: "Вид")
    appendViewActionShortcuts(to: initialView)
    let initialViewItem = NSMenuItem(title: "Вид", action: nil, keyEquivalent: "")
    initialViewItem.submenu = initialView
    menu.insertItem(initialViewItem, at: max(1, menu.numberOfItems - 1))
    updateActionShortcuts()
  }

  func appendViewActionShortcuts(to menu: NSMenu) {
    addMenuCommand("Главная", #selector(showHomeFromMenu), to: menu)
    addMenuCommand("Граф связей…", #selector(showNoteMap), to: menu)
    if let sidebar = menu.items.first(where: { ($0.representedObject as? String) == "sidebar" }) {
      shortcutMenuItems["sidebar"] = sidebar
    } else { addShortcutItems(["sidebar"], to: menu) }
    menu.addItem(.separator())
    addShortcutItems(["search", "noteFind", "noteFindNext", "noteFindPrevious", "refresh", "recent"], to: menu)
    menu.addItem(.separator())
    addShortcutItems(["preview", "editor", "readingFocus", "zoomIn", "zoomOut", "zoomReset"], to: menu)
    addMenuCommand("Комфортная ширина текста", #selector(toggleReadableNoteWidth), to: menu)
    menu.addItem(.separator())
    addShortcutItems(["folder", "library", "dates", "theme", "autoHide"], to: menu)
    updateActionShortcuts()
  }

  func menuDocumentURL() -> URL? {
    if window.firstResponder === outline, outline.selectedRow >= 0, let node = outline.item(atRow: outline.selectedRow) as? NoteNode {
      return node.url
    }
    return currentURL
  }

  func updateNoteActionMenu(_ menu: NSMenu) {
    if let export = menu.items.first(where: { $0.action == #selector(exportNoteBoardFromMenu) }) {
      export.isHidden = currentDocumentKind != .board
    }
    if let calendar = menu.items.first(where: { $0.action == #selector(showCalendarFromMenu) }) {
      calendar.title = calendarIntegrationAvailable ? "В календарь…" : "Настроить интеграцию с Календарём…"
    }
    let url = menuDocumentURL()
    let entry = url.map { $0.standardizedFileURL }
    if let favorite = menu.items.first(where: { $0.action == #selector(toggleActiveFavoriteFromMenu) }) {
      favorite.title = entry.map { isFavorite($0) } == true ? "Убрать из избранного" : "В избранное"
    }
    if let grouping = menu.items.first(where: { $0.action == #selector(groupNotesByMeaning) }) {
      grouping.title = groupingJob == nil ? "Группировать заметки по смыслу…" : "Отменить анализ заметок"
    }
    guard let move = menu.items.first(where: { $0.title == "Переместить в…" }), let submenu = move.submenu else { return }
    submenu.removeAllItems()
    guard let url else { return }
    func folders(_ nodes: [NoteNode]) -> [URL] { nodes.filter { $0.isFolder }.flatMap { [$0.url] + folders($0.children) } }
    for target in [root] + folders(allNotes) where target != url && !target.path.hasPrefix(url.path + "/") && target != url.deletingLastPathComponent() {
      let item = NSMenuItem(title: target == root ? "Без папки" : relativePath(target), action: #selector(contextMove(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = ["path": relativePath(url), "destination": relativePath(target)]
      submenu.addItem(item)
    }
  }

  @objc func toggleActiveFavoriteFromMenu() {
    guard let url = menuDocumentURL(), (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { return }
    let item = NSMenuItem()
    item.representedObject = ["path": relativePath(url)]
    contextFavorite(item)
  }

  @objc func openPDFExportSettings() { showPDFSettings() }

  @objc func showCalendarFromMenu() {
    if calendarIntegrationAvailable {
      showWorkArea()
      editCurrentNoteCalendar()
    } else {
      showSettings()
      if let tabs = settingsController?.workspaceTabs,
         let page = tabs.tabViewItems.first(where: { $0.label == "Планирование" }) {
        tabs.selectTabViewItem(page)
      }
    }
  }

  @objc func showDayPlanFromMenu() { showDayPlan(day: nil) }
  @objc func showNoteBoardFromMenu() {
    if isBoardWorkspaceActive && floatingWorkspace?.isEmptyBoardScopeVisible == true {
      _ = createBoardNote(); return
    }
    if currentDocumentKind == .board { showWorkArea(); floatingWorkspace?.showFreeCanvas(); return }
    _ = createBoardNote()
  }
  @objc func exportNoteBoardFromMenu() { floatingWorkspace?.exportFreeCanvasNote() }

  func installActionKeyMonitor() {
    if let monitor = actionKeyMonitor { NSEvent.removeMonitor(monitor) }
    actionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self, self.window.isKeyWindow, NSApp.modalWindow == nil,
        event.window == nil || event.window === self.window
      else { return event }
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
      if event.keyCode == 53, flags.isEmpty, self.readingFocus.isActive,
        self.window.attachedSheet == nil {
        self.leaveReadingFocus()
        return nil
      }
      if flags.isEmpty, self.nativeLibraryRowsActive, self.window.firstResponder === self.outline,
        event.keyCode == 36 || event.keyCode == 76 {
        self.openSelection()
        return nil
      }
      guard !flags.intersection([.command, .option, .control]).isEmpty else { return event }
      let character = Self.shortcutCharacter(keyCode: UInt32(event.keyCode))
      if let graph = self.floatingWorkspace?.fullGraphController,
        character == "z", flags == [.command] || flags == [.command, .shift] {
        if flags.contains(.shift) { graph.redoMap() } else { graph.undoMap() }
        return nil
      }
      if let board = self.floatingWorkspace?.canvasBoard, board.hasFocus {
        if board.handleClipboardShortcut(event) { return nil }
        if character == "z", flags == [.command] || flags == [.command, .shift] { return event }
      }
      if self.floatingWorkspace?.isPlanningInputFocused != true, self.mode.selectedSegment == 1, character == "z",
        flags == [.command] || flags == [.command, .shift]
      {
        if flags.contains(.shift) {
          self.editor.redo(nil)
        } else {
          self.editor.undo(nil)
        }
        self.renderMarkdown()
        self.status.stringValue = self.dirty ? "Есть несохранённые изменения" : "Готово"
        return nil
      }
      let saved =
        self.defaults.dictionary(forKey: "actionShortcuts") as? [String: [String: Any]] ?? [:]
      for action in self.noteActions {
        let (key, modifiers) = self.actionBinding(action)
        guard !key.isEmpty else { continue }
        let code = saved[action.id]?["keyCode"] as? UInt32
        let matchesKey = code.map { $0 == UInt32(event.keyCode) } ?? (key == character)
        let zoomPlus =
          action.id == "zoomIn" && key == "=" && modifiers == [.command]
          && flags == [.command, .shift]
        if matchesKey && (modifiers == flags || zoomPlus),
          let item = self.shortcutMenuItems[action.id]
        {
          self.performNoteAction(item)
          return nil
        }
      }
      if character == "\r", flags == [.command], saved["save"] == nil,
        self.floatingWorkspace?.isPlanningInputFocused != true {
        self.saveNote()
        return nil
      }
      return event
    }
  }

  func updateActionShortcuts() {
    updateReadingFocusButton()
    if let action = noteActions.first(where: { $0.id == "normalWindow" }) {
      let suffix = actionBinding(action).0.isEmpty ? "" : "  " + bindingLabel(action)
      expandButton.title = "Развернуть"
      expandButton.toolTip = "Продолжить эту же запись в полном окне" + suffix
    }
    if let action = noteActions.first(where: { $0.id == "save" }) {
      let label = actionBinding(action).0.isEmpty ? "" : "  " + bindingLabel(action)
      saveNoteButton?.toolTip = "Сохранить заметку" + label
    }
    if let action = noteActions.first(where: { $0.id == "new" }) {
      newNoteButton.toolTip =
        "Новая заметка" + (actionBinding(action).0.isEmpty ? "" : " · " + bindingLabel(action))
    }
    for action in noteActions {
      let binding = actionBinding(action)
      shortcutMenuItems[action.id]?.keyEquivalent = binding.0
      shortcutMenuItems[action.id]?.keyEquivalentModifierMask = binding.1
    }
  }

  func bindingLabel(_ action: NoteAction) -> String {
    let (key, modifiers) = actionBinding(action)
    guard !key.isEmpty else { return "Не назначено" }
    var label = ""
    if modifiers.contains(.control) { label += "⌃" }
    if modifiers.contains(.option) { label += "⌥" }
    if modifiers.contains(.shift) { label += "⇧" }
    if modifiers.contains(.command) { label += "⌘" }
    let names = [
      "\r": "↩", "\t": "⇥", " ": "Пробел", "\u{1b}": "⎋", "\u{7f}": "⌫", "\u{8}": "⌫", "=": "+",
    ]
    return label + (names[key] ?? key.uppercased())
  }

  func configureActionShortcut(_ id: String) {
    guard let action = noteActions.first(where: { $0.id == id }) else { return }
    suspendQuickNoteHotkey()
    defer { restoreQuickNoteHotkey() }
    let alert = NSAlert()
    alert.messageText = action.title
    alert.informativeText =
      "Сочетание должно включать ⌘, ⌥ или ⌃."
    let recorder = ShortcutRecorder(frame: NSRect(x: 0, y: 0, width: 420, height: 54))
    alert.accessoryView = recorder
    alert.addButton(withTitle: "Назначить")
    alert.addButton(withTitle: "Отмена")
    alert.addButton(withTitle: "По умолчанию")
    alert.addButton(withTitle: "Убрать сочетание")
    alert.window.initialFirstResponder = recorder
    let result = alert.runModal()
    var saved = defaults.dictionary(forKey: "actionShortcuts") as? [String: [String: Any]] ?? [:]
    if result == .alertThirdButtonReturn {
      if !action.key.isEmpty,
        let conflict = shortcutConflict(key: action.key, modifiers: action.modifiers, excluding: id)
      {
        showError("Стандартное сочетание сейчас используется для «\(conflict)».")
        return
      }
      saved.removeValue(forKey: id)
    } else if result.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3 {
      saved[id] = ["key": "", "modifiers": UInt(0)]
    } else {
      guard result == .alertFirstButtonReturn, let key = recorder.serviceCharacter, key.count == 1
      else { return }
      let modifiers = eventModifiers(recorder.modifiers)
      if let conflict = shortcutConflict(key: key, modifiers: modifiers, excluding: id) {
        showError("Это сочетание используется для «\(conflict)».")
        return
      }
      saved[id] = ["key": key, "modifiers": modifiers.rawValue, "keyCode": recorder.keyCode ?? 0]
    }
    defaults.set(saved, forKey: "actionShortcuts")
    updateActionShortcuts()
  }

  func eventModifiers(_ carbon: UInt32) -> NSEvent.ModifierFlags {
    var flags: NSEvent.ModifierFlags = []
    if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
    if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
    if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
    if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
    return flags
  }

  func shortcutConflict(key: String, modifiers: NSEvent.ModifierFlags, excluding id: String)
    -> String?
  {
    for action in noteActions where action.id != id {
      let binding = actionBinding(action)
      let zoomAlias =
        action.id == "zoomIn" && binding.0 == "=" && binding.1 == [.command]
        && key == "=" && modifiers == [.command, .shift]
      if (binding.0 == key && binding.1 == modifiers) || zoomAlias { return action.title }
    }
    func reserved(_ menu: NSMenu?) -> String? {
      for item in menu?.items ?? [] {
        if !shortcutMenuItems.values.contains(where: { $0 === item }),
          item.action != #selector(performNoteAction(_:)), item.keyEquivalent == key,
          item.keyEquivalentModifierMask == modifiers
        {
          return item.title
        }
        if let found = reserved(item.submenu) { return found }
      }
      return nil
    }
    if let found = reserved(NSApp.mainMenu) { return found }
    if id != "global", let character = defaults.string(forKey: "quickNoteServiceCharacter"),
      character == key,
      eventModifiers(UInt32(defaults.integer(forKey: "quickNoteModifiers"))) == modifiers
    {
      return "Быстрая заметка из любого приложения"
    }
    return nil
  }

  @objc func performNoteAction(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String,
      let action = noteActions.first(where: { $0.id == id })
    else { return }
    if let workspace = floatingWorkspace, workspace.isFullPlanningVisible {
      if ["search", "editor", "preview", "readingFocus", "noteFind", "new"].contains(id) { showWorkArea() }
      else if action.formatTag != nil || ["save", "rename", "duplicate", "trash", "reminder", "cancelReminder", "noteToDateBoard", "actions", "folder", "noteFindNext", "noteFindPrevious", "zoomIn", "zoomOut", "zoomReset"].contains(id) { return }
    }
    // When deletion leaves no active document, only explicit creation or
    // browsing is available. Hidden editor actions cannot target a stale row.
    if floatingWorkspace?.isEmptyDocumentScopeVisible == true &&
      (action.formatTag != nil || ["save", "rename", "duplicate", "trash", "reminder", "cancelReminder",
        "noteToDateBoard", "actions", "folder", "preview", "editor", "readingFocus",
        "noteFind", "noteFindNext", "noteFindPrevious"].contains(id)) { return }
    if isBoardWorkspaceActive {
      if action.formatTag != nil || ["preview", "editor", "readingFocus", "noteFind", "noteFindNext", "noteFindPrevious"].contains(id) { return }
    }
    if isHomeVisible && !["new", "refresh", "theme", "dates", "notifications", "autoHide"].contains(id) { showWorkArea() }
    if readingFocus.isActive && !["readingFocus", "preview", "editor", "save", "zoomIn", "zoomOut", "zoomReset",
      "noteFindNext", "noteFindPrevious", "dates", "theme", "refresh"].contains(id) {
      leaveReadingFocus()
    }
    if let workspace = floatingWorkspace, workspace.isPlanningInputFocused {
      if ["editor", "preview", "readingFocus", "noteFind"].contains(id) {
        window.makeFirstResponder(editor)
      } else if action.formatTag != nil || ["zoomIn", "zoomOut", "zoomReset", "rename",
        "duplicate", "trash", "reminder", "cancelReminder", "noteFindNext", "noteFindPrevious",
        "save", "noteToDateBoard", "actions", "folder"].contains(id) {
        // A focused planning input must never mutate the adjacent document.
        return
      }
    }
    if let workspace = floatingWorkspace, let board = workspace.canvasBoard {
      if ["zoomIn", "zoomOut", "zoomReset"].contains(id) {
        board.dispatchZoom(id)
        return
      }
      if action.formatTag != nil { return }
      if ["readingFocus", "noteFind"].contains(id) { workspace.showRegularNote() }
    }
    if let tag = action.formatTag {
      let control = ModernButton()
      control.tag = tag
      formatText(control)
      return
    }
    if quickMode && !["new", "save", "normalWindow", "zoomIn", "zoomOut", "zoomReset", "refresh", "preview", "editor"].contains(id) {
      expandQuickNote()
    }
    switch id {
    case "readingFocus": toggleReadingFocus()
    case "normalWindow": expandQuickNoteImmediately()
    case "new":
      if quickMode { openQuickNote() } else { newNote() }
    case "save": saveNote()
    case "topic": addTopic()
    case "noteFind": focusNoteFind()
    case "noteFindNext": nextNoteMatch()
    case "noteFindPrevious": previousNoteMatch()
    case "search":
      if nativeLibraryRowsActive { focusNativeLibrarySearch(); return }
      suppressHoverUntil = Date().addingTimeInterval(2)
      manualRevealUntil = Date().addingTimeInterval(2)
      setMenuVisible(true, animated: true)
      window.makeFirstResponder(searchField)
    case "sidebar": toggleMenu()
    case "preview": setNoteReading(true)
    case "editor": setNoteReading(false)
    case "recent":
      if nativeLibraryRowsActive, let navigation = nativeLibraryNavigation {
        navigation.selectScope(.recent)
      } else { recentButton.performClick(nil) }
    case "refresh": refreshLibrary()
    case "folder": openFolder()
    case "dateBoard": showDateBoard()
    case "noteToDateBoard": addCurrentNoteToDateBoard()
    case "library": openAllNotes()
    case "zoomIn": zoomIn()
    case "zoomOut": zoomOut()
    case "zoomReset": resetZoom()
    case "dates": toggleDate()
    case "autoHide": toggleAutoHide()
    case "notifications": toggleNotifications()
    case "theme":
      let values = ["system", "light", "dark"]
      let index = values.firstIndex(of: defaults.string(forKey: "appearance") ?? "system") ?? 0
      defaults.set(values[(index + 1) % values.count], forKey: "appearance")
      applyTheme()
    default: performFileShortcut(id)
    }
    settingsController?.refresh()
  }

  func performFileShortcut(_ id: String) {
    let selected =
      outline.selectedRow >= 0 ? outline.item(atRow: outline.selectedRow) as? NoteNode : nil
    let url = window.firstResponder === outline ? selected?.url : currentURL
    guard let url = url else {
      showError("Выбери запись или папку в меню. Для текущей заметки сначала сохрани текст.")
      return
    }
    let item = NSMenuItem()
    item.representedObject = ["path": relativePath(url)]
    switch id {
    case "rename": contextRename(item)
    case "duplicate": contextDuplicate(item)
    case "trash": contextTrash(item)
    case "reminder", "cancelReminder":
      guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else {
        return
      }
      if id == "reminder" { contextReminder(item) } else { contextCancelReminder(item) }
    case "actions":
      suppressHoverUntil = Date().addingTimeInterval(2)
      manualRevealUntil = Date().addingTimeInterval(2)
      setMenuVisible(true)
      window.contentView?.layoutSubtreeIfNeeded()
      let menu = NSMenu()
      menu.delegate = self
      keyboardContextURL = url
      defer { keyboardContextURL = nil }
      menuNeedsUpdate(menu)
      menu.popUp(
        positioning: nil, at: NSPoint(x: 0, y: settingsButton.bounds.height + 4), in: settingsButton
      )
    default: break
    }
  }
}
