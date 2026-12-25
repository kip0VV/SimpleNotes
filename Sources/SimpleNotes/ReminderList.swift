import Cocoa

extension NotesApp {
  func activeReminders(now: Date = Date()) -> [ActiveReminder] {
    guard notificationsEnabled else { return [] }
    return reminderRecords.compactMap { path, record in
      guard let time = record["time"] as? Double, time.isFinite else { return nil }
      let url = root.appendingPathComponent(path).standardizedFileURL
      guard url.path.hasPrefix(root.path + "/"),
        FileManager.default.fileExists(atPath: url.path)
      else { return nil }
      let repeating = ReminderRepeat(rawValue: record["repeat"] as? String ?? "") ?? .none
      guard let next = repeating.nextDate(
        reference: Date(timeIntervalSince1970: time), after: now)
      else { return nil }
      return ActiveReminder(path: path, date: next, repetition: repeating)
    }.sorted {
      $0.date == $1.date ? $0.path.localizedStandardCompare($1.path) == .orderedAscending
        : $0.date < $1.date
    }
  }

  func refreshReminderList() {
    floatingWorkspace?.standardPlanning?.refreshReminders()
    let hosted = floatingWorkspace?.standardPlanning?.showingEmbeddedPanelID == "reminders"
    guard hosted || remindersController?.window?.isVisible == true else { return }
    remindersController?.refresh(activeReminders())
  }

  @objc func showAllReminders() {
    if floatingWorkspace?.showStandardPlanning(.reminders) == true { return }
    if remindersController == nil { remindersController = RemindersWindowController(app: self) }
    remindersController?.refresh(activeReminders())
    if reminderListTimer?.isValid != true {
      reminderListTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
        self?.refreshReminderList()
      }
    }
    remindersController?.showWindow(nil)
    remindersController?.window?.makeKeyAndOrderFront(nil)
  }

  @objc func openListedReminder(_ sender: NSButton) {
    guard let path = sender.identifier?.rawValue else { return }
    let item = NSMenuItem()
    item.representedObject = ["path": path]
    guard let url = contextURL(item) else { return }
    searchField.stringValue = ""
    applySearch()
    if quickMode { expandQuickNote() }
    openNote(url)
    if currentURL == url { floatingWorkspace?.recordActiveNote() }
  }
}
