import Cocoa

extension NotesApp {
  var calendarIntegrationAvailable: Bool {
    defaults.bool(forKey: "calendarIntegrationEnabled") && calendarBackend.authorization == .authorized
  }
  var calendarLinks: [String: Data] {
    get { defaults.dictionary(forKey: "calendarLinks") as? [String: Data] ?? [:] }
    set { defaults.set(newValue, forKey: "calendarLinks") }
  }
  func calendarLink(for path: String) -> NoteCalendarLink? {
    calendarLinks[path].flatMap { try? JSONDecoder().decode(NoteCalendarLink.self, from: $0) }
  }
  func setCalendarLink(_ link: NoteCalendarLink?, path: String) {
    var links = calendarLinks
    links[path] = link.flatMap { try? JSONEncoder().encode($0) }
    calendarLinks = links
  }
  func configureCalendarButton(_ button: NSButton) {
    button.setButtonType(.pushOnPushOff)
    button.bezelStyle = .rounded
    button.image = NSImage(systemSymbolName: "calendar.badge.plus", accessibilityDescription: nil)
    button.imagePosition = .imageLeading
    button.title = "В календарь"
    button.target = self
    button.action = #selector(editCurrentNoteCalendar)
    button.toolTip = "Добавить заметку в календарь или изменить связанное событие"
    button.setAccessibilityLabel("В календарь")
    button.isHidden = true
  }
  func refreshCalendarControls() {
    let linked = currentURL.map { calendarLink(for: relativePath($0)) != nil } ?? false
    for button in [calendarButton, quickCalendarButton] {
      button.title = linked ? "В календаре" : "В календарь"
      button.state = linked ? .on : .off
      button.isEnabled = !saveInProgress
    }
    // Authorized integration is accessible without showing an unavailable
    // action or prompting for permissions. Compact editor uses its Note menu;
    // the mini window and expanded tools keep their existing inline controls.
    let available = calendarIntegrationAvailable
    calendarButton.isHidden = !available || quickMode || readingFocus.isActive || (floatingWorkspace?.compact == true)
    quickCalendarButton.isHidden = !available || !quickMode || readingFocus.isActive
    settingsController?.refreshCalendarSettings()
  }
  @objc func editCurrentNoteCalendar() {
    defer { refreshCalendarControls() }
    guard calendarIntegrationAvailable else { return }
    guard !saveInProgress else { status.stringValue = "Дождись завершения сохранения…"; return }
    if dirty || currentURL == nil {
      guard saveCurrent(preservingExistingFile: true) else { return }
    }
    guard let url = currentURL else { return }
    editNoteCalendar(for: url)
  }
  @objc func contextCalendar(_ sender: NSMenuItem) {
    guard let url = contextURL(sender) else { return }
    if url == currentURL { editCurrentNoteCalendar() }
    else { editNoteCalendar(for: url) }
  }
  func editNoteCalendar(for url: URL) {
    guard calendarIntegrationAvailable else { return }
    if let editor = calendarEditor { editor.window?.makeKeyAndOrderFront(nil); return }
    do {
      let content = try String(contentsOf: url, encoding: .utf8)
      let note = NoteVersion.read(content, url: url)
      let path = relativePath(url), library = root
      let choices = calendarBackend.calendars()
      guard let first = choices.first else {
        throw NoteCalendarError.message("Нет календарей для записи. Создай календарь в приложении «Календарь» и попробуй снова.")
      }
      let previous = calendarLink(for: path)
      let existing = previous?.event.identifier.flatMap { calendarBackend.event(identifier: $0) }
      let now = Date()
      let start = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 / 900) * 900)
      var event = existing ?? NoteCalendarEvent(identifier: nil, calendarID: first.id,
        title: NoteCalendarText.eventTitle(note.title), body: "", start: start,
        end: start.addingTimeInterval(3600), allDay: false,
        noteURL: NoteCalendarText.link(root: root, path: path))
      event.body = NoteCalendarText.eventBody(note.body, path: path)
      event.noteURL = NoteCalendarText.link(root: root, path: path)
      let controller = NoteCalendarEditor(value: event, calendars: choices, linked: existing != nil)
      calendarEditor = controller
      controller.onSave = { [weak self] value in
        guard let self = self, self.root == library, self.calendarIntegrationAvailable,
          FileManager.default.fileExists(atPath: url.path) else {
          throw NoteCalendarError.message("Библиотека или доступ к календарю изменились. Открой заметку заново.")
        }
        guard (try? String(contentsOf: url, encoding: .utf8)) == content,
          self.currentURL?.path != url.path || !self.dirty else {
          throw NoteCalendarError.message("Заметка изменилась. Закрой это окно и открой «В календарь» заново.")
        }
        let saved = try self.calendarBackend.save(value)
        self.setCalendarLink(NoteCalendarLink(event: saved, noteTitle: note.title, noteBody: note.body), path: path)
        self.status.stringValue = "Событие сохранено в календаре"
      }
      controller.onRemove = { [weak self] in
        guard let self = self, self.root == library, self.calendarIntegrationAvailable else {
          throw NoteCalendarError.message("Нет доступа к календарю или изменилась библиотека.")
        }
        if let identifier = existing?.identifier { try self.calendarBackend.remove(identifier: identifier) }
        self.setCalendarLink(nil, path: path)
        self.status.stringValue = "Событие удалено из календаря"
      }
      controller.onClose = { [weak self] in
        self?.calendarEditor = nil
        self?.refreshCalendarControls()
      }
      if let window { controller.present(on: window) }
    } catch { showError(error.localizedDescription) }
  }

  /// Auto-save updates the linked event by ID; it never creates another event.
  func synchronizeCalendarNote(at url: URL, title: String, body: String) {
    guard calendarIntegrationAvailable else { return }
    let path = relativePath(url)
    guard var link = calendarLink(for: path), let identifier = link.event.identifier else { return }
    guard var event = calendarBackend.event(identifier: identifier) else {
      status.stringValue = "Заметка сохранена · событие удалено из календаря. Нажми «В календаре», чтобы создать новое."
      return
    }
    let eventBody = NoteCalendarText.eventBody(body, path: path)
    let noteURL = NoteCalendarText.link(root: root, path: path)
    if link.event.title == NoteCalendarText.eventTitle(link.noteTitle), event.title == link.event.title {
      event.title = NoteCalendarText.eventTitle(title)
    }
    guard event.body != eventBody || event.noteURL != noteURL || event.title != link.event.title else { return }
    event.body = eventBody
    event.noteURL = noteURL
    do {
      link.event = try calendarBackend.save(event)
      link.noteTitle = title
      link.noteBody = body
      setCalendarLink(link, path: path)
    } catch { status.stringValue = "Заметка сохранена · календарь: " + error.localizedDescription }
  }
  func remapCalendarLinks(from source: URL, to target: URL) {
    guard source != target else { return }
    let old = relativePath(source), new = relativePath(target)
    do { try DateBoardStore(defaults: defaults).remap(from: old, to: new, library: root) }
    catch { status.stringValue = "Полотно дат: " + error.localizedDescription }
    dateBoardController?.reloadLibrary()
    var links = calendarLinks
    for key in Array(links.keys) where key == old || key.hasPrefix(old + "/") {
      let updated = new + key.dropFirst(old.count)
      links[updated] = links.removeValue(forKey: key)
      pendingCalendarPaths.insert(updated)
    }
    calendarLinks = links
  }
  func flushPendingCalendarPaths() {
    let paths = pendingCalendarPaths
    pendingCalendarPaths.removeAll()
    for path in paths {
      let url = root.appendingPathComponent(path)
      guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
      let note = NoteVersion.read(content, url: url)
      synchronizeCalendarNote(at: url, title: note.title, body: note.body)
    }
  }
  func removeCalendarLinks(in source: URL) {
    let path = relativePath(source)
    calendarLinks = calendarLinks.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
    refreshCalendarControls()
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let link = urls.first(where: { $0.scheme?.lowercased() == "simplenotes" }) else { return }
    if Self.isUtilityWidgetLink(link) { cancelPendingRegularWindowForUtilityWidget() }
    if !startupComplete { pendingCalendarNoteURL = link; return }
    openCalendarNoteURL(link)
  }
  static func isUtilityWidgetLink(_ link: URL) -> Bool {
    guard link.scheme?.lowercased() == "simplenotes", let route = link.host?.lowercased() else { return false }
    return ["date-board", "day-plan", "refresh-widgets"].contains(route)
  }
  func openCalendarNoteURL(_ link: URL) {
    guard link.scheme?.lowercased() == "simplenotes" else { return }
    switch link.host?.lowercased() {
    case "note-id":
      guard NoteLinkIdentity.id(from: link) != nil else { return }
      openInternalNoteLink(link)
      return
    case "date-board":
      cancelPendingRegularWindowForUtilityWidget()
      showDateBoardFromWidget()
      return
    case "refresh-widgets":
      cancelPendingRegularWindowForUtilityWidget()
      refreshDesktopWidgets()
      return
    case "day-plan":
      cancelPendingRegularWindowForUtilityWidget()
      let day = URLComponents(url: link, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "day" })?.value
      showDayPlanFromWidget(day: day)
      return
    case "favorites":
      if isHomeVisible { showWorkArea() }
      revealNotesSidebar(favoritesOnly: true)
      return
    case "favorite":
      let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
      // A cached or pre-redesign widget timeline can outlive a library switch.
      // A relative path alone cannot prove which library it came from.
      guard items?.first(where: { $0.name == "library" })?.value == WidgetBoardBridge.libraryKey(root),
        let path = items?.first(where: { $0.name == "id" })?.value,
        favoritePaths.contains(path), let url = validatedFavoriteURL(path) else {
        if isHomeVisible { showWorkArea() }
        revealNotesSidebar(favoritesOnly: true)
        return
      }
      if quickMode { expandQuickNote() }
      if readingFocus.isActive { leaveReadingFocus() }
      floatingWorkspace?.setVisible("editor", true)
      showWindow()
      openNote(url)
      if currentURL == url, nativeLibraryRowsActive {
        nativeLibraryNavigation?.selectScope(.favorites)
      }
      return
    default: break
    }
    guard let (library, path) = NoteCalendarText.destination(link) else { return }
    guard library.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path else {
      showWindow()
      showError("Эта заметка находится в библиотеке «\(library.lastPathComponent)». Выбери её папку в настройках SimpleNotes.")
      return
    }
    if quickMode { expandQuickNote() }
    showWindow()
    openNote(root.appendingPathComponent(path))
  }
}
