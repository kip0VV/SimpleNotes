import Cocoa

final class FakeNoteCalendar: NoteCalendarBackend {
  var authorization = NoteCalendarAuthorization.notDetermined
  var grantAccess = true
  var accessRequests = 0
  var saves = 0
  var removals = 0
  var events: [String: NoteCalendarEvent] = [:]
  var failSave = false
  func requestAccess(_ completion: @escaping (Bool, Error?) -> Void) {
    accessRequests += 1
    authorization = grantAccess ? .authorized : .denied
    completion(grantAccess, nil)
  }
  func calendars() -> [NoteCalendarChoice] {
    authorization == .authorized ? [NoteCalendarChoice(id: "local-test", title: "Тестовый календарь")] : []
  }
  func event(identifier: String) -> NoteCalendarEvent? { authorization == .authorized ? events[identifier] : nil }
  func save(_ value: NoteCalendarEvent) throws -> NoteCalendarEvent {
    guard authorization == .authorized, !failSave else { throw NoteCalendarError.message("Тестовый отказ календаря") }
    if let id = value.identifier, events[id] == nil { throw NoteCalendarError.message("Событие удалено") }
    var result = value
    result.identifier = value.identifier ?? UUID().uuidString
    events[result.identifier!] = result
    saves += 1
    return result
  }
  func remove(identifier: String) throws { events.removeValue(forKey: identifier); removals += 1 }
}

setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.calendar-library-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let fixture = manager.temporaryDirectory.appendingPathComponent("SimpleNotes-calendar-library-" + UUID().uuidString).resolvingSymlinksInPath()
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
 if !value() { print("FAIL line \(line): \(message)"); exit(1) }; checks += 1
}
func rejects(_ message: String, _ body: () throws -> Void) {
 do { try body(); print("FAIL: " + message); exit(1) } catch { checks += 1 }
}
func write(_ path: String, _ body: String) throws {
 let url = fixture.appendingPathComponent(path)
 try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
 try body.write(to: url, atomically: true, encoding: .utf8)
}
func spin(_ seconds: TimeInterval = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
let backend = FakeNoteCalendar()
let notes = NotesApp()
notes.calendarBackend = backend
notes.defaults.set(fixture.path, forKey: "notesDirectory")
notes.defaults.set(true, forKey: "sidebarHidden")
notes.defaults.set(false, forKey: "startupShowHome")
notes.pendingRegularWindow = true
try write("Встреча по проекту.md", "# Обсудить проект\n\n**Повестка:** план запуска\n- [ ] Подготовить [документ](https://example.com)\n- [x] Позвать команду")
try write("Учёба/Тригонометрия.md", "Формулы синуса и косинуса. Подготовка к экзамену.")
try write("Учёба/Алгебра/Уравнения.md", "# Квадратные уравнения\n\n**Дискриминант** и корни.\n\n$D=b^2-4ac$")
try write("Группа 2/Список.md", "Купить молоко и хлеб.")
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
spin(0.3)
notes.openNote(fixture.appendingPathComponent("Встреча по проекту.md"))
let settings = NotesSettingsController(app: notes)
notes.settingsController = settings
notes.refreshCalendarControls()
check(settings.calendarIntegration.superview != nil && settings.calendarIntegration.target != nil && backend.accessRequests == 0,
      "Calendar setting is visible but startup never requests authorization")
check(notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Calendar buttons hidden initially")
notes.editCurrentNoteCalendar()
check(backend.accessRequests == 0 && notes.calendarEditor == nil, "Calendar actions never request permission outside settings")
notes.keyboardContextURL = notes.currentURL
let menu = NSMenu()
notes.menuNeedsUpdate(menu)
check(!menu.items.contains { $0.action == #selector(NotesApp.contextCalendar(_:)) }, "Context calendar action hidden without permission")
notes.keyboardContextURL = nil
check(notes.outline.action == #selector(NotesApp.openClickedNote), "Compact list opens notes with a single click")

// Settings are the only permission entry point, including denial and re-enabling.
backend.grantAccess = false
settings.calendarIntegration.state = .on
check(NSApp.sendAction(settings.calendarIntegration.action!, to: settings.calendarIntegration.target, from: settings.calendarIntegration), "Actual Calendar setting action")
check(backend.accessRequests == 1 && !notes.calendarIntegrationAvailable, "Denied request leaves integration off")
check(notes.calendarButton.isHidden && !settings.calendarStatus.stringValue.isEmpty, "Denial hides button and explains access")
backend.grantAccess = true
settings.calendarIntegration.state = .on
check(NSApp.sendAction(settings.calendarIntegration.action!, to: settings.calendarIntegration.target, from: settings.calendarIntegration), "Actual Calendar setting action")
check(backend.accessRequests == 2 && notes.calendarIntegrationAvailable, "Settings permission enables integration")
check(notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Legacy calendar buttons stay hidden after permission")
notes.keyboardContextURL = notes.currentURL
notes.menuNeedsUpdate(menu)
check(!menu.items.contains { $0.action == #selector(NotesApp.contextCalendar(_:)) }, "Calendar stays out of the context menu with legacy permission")
notes.keyboardContextURL = nil
print("PASS calendar permissions: off by default, settings-only request, denial and conditional visibility")

// Quick note → one event, with readable content and an app link.
notes.openQuickNote()
check(notes.quickMode && !notes.quickCalendarButton.isHidden && notes.calendarButton.isHidden, "Authorized quick Calendar has a real visible control")
notes.editor.string = "# Приём у врача\n\n**Взять:** результаты анализов\n- [ ] Паспорт"
notes.dirty = true
notes.quickCalendarButton.performClick(nil)
check(notes.currentURL != nil && notes.calendarEditor != nil, "Calendar action saves quick draft before opening editor")
check(backend.events.isEmpty, "Opening calendar editor does not create an event")
let cancelledEditor = notes.calendarEditor!
cancelledEditor.cancel()
check(notes.calendarEditor == nil && backend.events.isEmpty && notes.quickCalendarButton.state == .off, "Cancel leaves note unlinked")
notes.quickCalendarButton.performClick(nil)
let editor = notes.calendarEditor!
check(editor.titleInput.stringValue == "Приём у врача", "Event title is readable rather than a file path or Markdown heading")
check(editor.textPreview.string.contains("Взять: результаты анализов") && editor.textPreview.string.contains("☐ Паспорт"), "Event description cleans Markdown")
check(!editor.textPreview.string.contains("**") && !editor.textPreview.string.contains("Тема —"), "No internal header or Markdown emphasis in description")
editor.titleInput.stringValue = "Приём у врача · анализы"
editor.save()
check(backend.events.count == 1 && notes.calendarEditor == nil, "Save creates exactly one event")
let quickURL = notes.currentURL!
let quickPath = notes.relativePath(quickURL)
let link = notes.calendarLink(for: quickPath)!
let identifier = link.event.identifier!
check(backend.events[identifier]?.title == "Приём у врача · анализы", "Chosen event title saved")
check(NoteCalendarText.destination(link.event.noteURL)?.1 == quickPath, "Event links back to exact saved note")
check(notes.quickCalendarButton.state == .on, "Linked quick note has active calendar state")
notes.editor.string += "\nПрийти за 10 минут."
notes.dirty = true
notes.flushQuickSave()
check(backend.events.count == 1 && backend.events[identifier]?.body.contains("Прийти за 10 минут.") == false, "Saving does not write into the legacy calendar")
check(backend.events[identifier]?.title == "Приём у врача · анализы", "Previously created event keeps its custom title")
let savesBefore = backend.saves
notes.flushQuickSave()
check(backend.saves == savesBefore, "Unchanged quick save makes no calendar write")
notes.expandQuickNote()
check(!notes.quickMode && notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Regular/quick transition preserves button gating")
notes.editCurrentNoteCalendar()
check(notes.calendarEditor?.value.identifier == identifier, "Reopen edits existing event by ID")
notes.calendarEditor?.cancel()
print("PASS quick and regular calendar flow: readable event, cancel, saved draft, no implicit sync and no duplicates")

// Invalid date/title, all-day exclusive end and DST-safe round trip.
var value = link.event
let dateEditor = NoteCalendarEditor(value: value, calendars: backend.calendars(), linked: true)
dateEditor.titleInput.stringValue = " "
rejects("Empty event title rejected") { _ = try dateEditor.selectedEvent() }
dateEditor.titleInput.stringValue = "Событие"
dateEditor.endInput.dateValue = dateEditor.startInput.dateValue.addingTimeInterval(-60)
rejects("End before start rejected") { _ = try dateEditor.selectedEvent() }
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 29))!
value.start = day
value.end = calendar.date(byAdding: .day, value: 1, to: day)!
value.allDay = true
let allDayEditor = NoteCalendarEditor(value: value, calendars: backend.calendars(), linked: true)
let allDayValue = try allDayEditor.selectedEvent(calendar: calendar)
check(allDayValue.start == value.start && allDayValue.end == value.end, "All-day round trip does not add another day across DST")
let unicodeLink = NoteCalendarText.link(root: fixture, path: "Учёба/Алгебра/Уравнения.md")
check(NoteCalendarText.destination(unicodeLink)?.1 == "Учёба/Алгебра/Уравнения.md", "Unicode deep link round trip")
check(NoteCalendarText.destination(URL(string: "simplenotes://note?library=/tmp&path=../secret.md")!) == nil, "Deep link rejects parent traversal")
check(NoteCalendarText.destination(URL(string: "simplenotes://note?library=/tmp&path=run.sh")!) == nil, "Deep link accepts note file types only")
print("PASS calendar editor validation, all-day dates, DST and safe note links")

// Note rename/folder move carries calendar link, while disabled access makes no writes.
let renamed = quickURL.deletingLastPathComponent().appendingPathComponent("Приём.md")
try notes.moveEntry(quickURL, to: renamed)
notes.flushPendingCalendarPaths()
let renamedPath = notes.relativePath(renamed)
check(notes.calendarLink(for: quickPath) == nil && notes.calendarLink(for: renamedPath)?.event.identifier == identifier, "Rename preserves event identity")
check(NoteCalendarText.destination(backend.events[identifier]!.noteURL)?.1 == renamedPath, "Rename updates calendar return link")
backend.authorization = .denied
notes.refreshCalendarControls()
check(notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Revoked OS access hides both buttons")
let beforeDenied = backend.saves
notes.synchronizeCalendarNote(at: renamed, title: "No access", body: "No writes")
check(backend.saves == beforeDenied && backend.accessRequests == 2, "Revoked access never prompts or writes implicitly")
backend.authorization = .authorized
settings.calendarIntegration.state = .off
check(NSApp.sendAction(settings.calendarIntegration.action!, to: settings.calendarIntegration.target, from: settings.calendarIntegration), "Actual Calendar setting action")
check(!notes.calendarIntegrationAvailable && backend.events.count == 1, "Turning off keeps existing calendar event")
settings.calendarIntegration.state = .on
check(NSApp.sendAction(settings.calendarIntegration.action!, to: settings.calendarIntegration.target, from: settings.calendarIntegration), "Actual Calendar setting action")
check(backend.accessRequests == 2 && notes.calendarIntegrationAvailable, "Re-enable granted permission without new request")
notes.storeLibraryState(at: fixture)
notes.restoreLibraryState(at: fixture.appendingPathComponent("other"))
check(notes.calendarLinks.isEmpty, "Calendar links isolated per library")
notes.restoreLibraryState(at: fixture)
check(notes.calendarLink(for: renamedPath)?.event.identifier == identifier, "Library switch restores same link")
backend.failSave = true
notes.synchronizeCalendarNote(at: renamed, title: "Приём", body: "Ошибка записи")
check(notes.calendarLink(for: renamedPath)?.event.identifier == identifier && notes.status.stringValue.contains("календарь:"), "Failed calendar sync preserves link and explains error")
backend.failSave = false
// A calendar event deleted externally must not be recreated by auto-save.
let savedEvent = backend.events.removeValue(forKey: identifier)!
let savesBeforeMissing = backend.saves
notes.synchronizeCalendarNote(at: renamed, title: "Приём", body: "Изменения после удаления события")
check(backend.events.isEmpty && backend.saves == savesBeforeMissing, "Missing event is never recreated implicitly")
backend.events[identifier] = savedEvent
notes.editCurrentNoteCalendar()
let staleEditor = notes.calendarEditor!
try "Внешнее изменение".write(to: renamed, atomically: true, encoding: .utf8)
staleEditor.save()
check(notes.calendarEditor != nil && !staleEditor.errorLabel.stringValue.isEmpty, "Stale editor cannot publish outdated note text")
staleEditor.cancel()
try notes.loadedContent!.write(to: renamed, atomically: true, encoding: .utf8)
print("PASS calendar lifecycle: rename, link remap, access revocation, disable/re-enable, library isolation and write failure")

// Exercise the remaining sidebar and the actual widget URL handler.
for index in 0..<240 { try write("Архив/Заметка \(index).md", "Содержимое заметки \(index). Общая тема архива.") }
var scanner = NoteIndexScanner(root: fixture, order: [:], cache: [:])
notes.allNotes = try scanner.scan()
notes.showNotesSidebar()
check(notes.window.isVisible && notes.menuVisible, "Library entry shows sidebar in the main window")
check(notes.floatingWorkspace?.panelChoices.contains(where: { $0.0 == "library" }) == false, "Removed window is not a panel choice")
check(!notes.noteActions.contains(where: { $0.id == "notesLibrary" }), "Separate-window shortcut has been removed")
func flatten(_ nodes: [NoteNode]) -> [NoteNode] {
  nodes.flatMap { $0.isFolder ? flatten($0.children) : [$0] }
}
check(flatten(notes.tree).count == 245, "Sidebar includes all 245 notes")
notes.searchField.stringValue = "дискриминант"
notes.applySearch()
check(flatten(notes.tree).map { $0.url.deletingPathExtension().lastPathComponent } == ["Уравнения"], "Sidebar searches note contents")
check(notes.currentURL?.path == renamed.path, "Sidebar filtering leaves the current note open")
notes.searchField.stringValue = "нет такой заметки"
notes.applySearch()
check(notes.tree.isEmpty, "No-match sidebar clears the tree")
notes.showNotesSidebar()
check(flatten(notes.tree).count == 245, "Show sidebar resets the search")
notes.openCalendarNoteURL(backend.events[identifier]!.noteURL)
check(notes.currentURL?.path == renamed.path, "Calendar return link opens the linked note")

let sortFixture = fixture.appendingPathComponent("Сортировка")
try write("Сортировка/Альфа.md", "Первая")
try write("Сортировка/Янтарь.md", "Вторая")
let ordinary = sortFixture.appendingPathComponent("Альфа.md")
let prominent = sortFixture.appendingPathComponent("Янтарь.md")
let early = Date(timeIntervalSince1970: 1_600_000_000)
let later = Date(timeIntervalSince1970: 1_650_000_000)
let latest = Date(timeIntervalSince1970: 1_700_000_000)
try manager.setAttributes([.modificationDate: latest], ofItemAtPath: ordinary.path)
try manager.setAttributes([.creationDate: early], ofItemAtPath: ordinary.path)
try manager.setAttributes([.modificationDate: later], ofItemAtPath: prominent.path)
try manager.setAttributes([.creationDate: later], ofItemAtPath: prominent.path)
notes.refreshTree()
let sortDeadline = Date().addingTimeInterval(5)
while !flatten(notes.tree).contains(where: { $0.url.path == ordinary.path }) && Date() < sortDeadline { spin(0.05) }
func firstSortedNote() -> NoteNode? {
  flatten(notes.tree).first { $0.url.deletingLastPathComponent().lastPathComponent == "Сортировка" }
}
notes.setLibrarySortOrder(.modified)
check(firstSortedNote()?.url.path == ordinary.path, "Newest edit comes first; actual: \(firstSortedNote()?.url.path ?? "none")")
notes.setLibrarySortOrder(.added)
check(firstSortedNote()?.url.path == prominent.path, "Newest creation comes first; actual: \(firstSortedNote()?.url.path ?? "none")")
notes.setLibrarySortOrder(.title)
let pin = NSMenuItem()
pin.representedObject = ["path": notes.relativePath(prominent)]
notes.contextPinNote(pin)
check(firstSortedNote()?.url.path == prominent.path, "Independent pin overrides title sort")
check(!notes.isFavorite(prominent) && notes.pinnedNotePaths.contains(notes.relativePath(prominent)), "Pin does not favorite")
notes.contextPinNote(pin)
notes.contextFavorite(pin)
check(firstSortedNote()?.url.path != prominent.path, "Favorite alone does not affect ordering with setting off")
settings.favoriteNotesFirst.state = .on
settings.toggle(settings.favoriteNotesFirst)
check(firstSortedNote()?.url.path == prominent.path && notes.pinnedNotePaths.isEmpty, "Favorites-first setting affects order without creating a pin")
// Old snapshots remain decodable; adding the optional library identity does not
// prevent a previous widget build from reading an updated snapshot.
struct LegacyWidgetFavorite: Decodable { let id: String; let title: String }
let oldFavoriteJSON = Data("[{\"id\":\"Сортировка/Янтарь.md\",\"title\":\"Янтарь\"}]".utf8)
let decodedLegacyFavorite = try JSONDecoder().decode([WidgetBoardBridge.FavoriteNote].self, from: oldFavoriteJSON)
check(decodedLegacyFavorite.first?.libraryKey == nil && decodedLegacyFavorite.first?.title == "Янтарь",
      "Old widget snapshot without library identity stays readable")
let scopedFavorite = WidgetBoardBridge.FavoriteNote(id: notes.relativePath(prominent), title: "Янтарь", libraryKey: WidgetBoardBridge.libraryKey(notes.root))
let isolatedWidgetDomain = "SimpleNotes-widget-policy-tests-" + UUID().uuidString
let isolatedWidgetDefaults = UserDefaults(suiteName: isolatedWidgetDomain)!
defer { isolatedWidgetDefaults.removePersistentDomain(forName: isolatedWidgetDomain) }
check(!WidgetBoardBridge.isActiveLibrary(notes.root, defaults: isolatedWidgetDefaults), "No active library means no publication")
isolatedWidgetDefaults.set(notes.root.path, forKey: "notesDirectory")
check(WidgetBoardBridge.isActiveLibrary(notes.root, defaults: isolatedWidgetDefaults) &&
      !WidgetBoardBridge.isActiveLibrary(notes.root.appendingPathComponent("another"), defaults: isolatedWidgetDefaults),
      "Widget publication accepts only the active library context")
let oldDecoder = try JSONDecoder().decode([LegacyWidgetFavorite].self, from: JSONEncoder().encode([scopedFavorite]))
check(oldDecoder.first?.id == scopedFavorite.id && oldDecoder.first?.title == scopedFavorite.title,
      "Old widget decoder reads the updated snapshot without losing favorite identity")
var favoriteLink = URLComponents()
favoriteLink.scheme = "simplenotes"; favoriteLink.host = "favorite"
favoriteLink.queryItems = [URLQueryItem(name: "id", value: notes.relativePath(prominent))]
notes.openNote(ordinary)
notes.openCalendarNoteURL(favoriteLink.url!)
check(notes.currentURL?.path == ordinary.path && notes.menuVisible,
      "A legacy unscoped widget link does not open a possibly unrelated note")
favoriteLink.queryItems!.append(URLQueryItem(name: "library", value: WidgetBoardBridge.libraryKey(fixture.appendingPathComponent("Other Library"))))
notes.openCalendarNoteURL(favoriteLink.url!)
check(notes.currentURL?.path == ordinary.path && notes.menuVisible,
      "A stale widget link from a different library cannot open a same-named favorite")
favoriteLink.queryItems = [URLQueryItem(name: "id", value: notes.relativePath(prominent)),
                           URLQueryItem(name: "library", value: WidgetBoardBridge.libraryKey(notes.root))]
notes.openCalendarNoteURL(URL(string: "simplenotes://favorites")!)
check(notes.menuVisible && flatten(notes.tree).map(\.url.path) == [prominent.path], "Favorites widget background shows filtered sidebar")
notes.openCalendarNoteURL(favoriteLink.url!)
check(notes.currentURL?.path == prominent.path && notes.window.isVisible, "Favorite widget row opens the exact note in the main editor")
check(!application.windows.contains(where: { $0.title == "Библиотека заметок" }), "No detached library appears")
notes.showNotesSidebar()
settings.favoriteNotesFirst.state = .off
settings.toggle(settings.favoriteNotesFirst)
check(firstSortedNote()?.url.path != prominent.path, "Turning off the setting restores the chosen sort")
notes.contextFavorite(pin)
print("PASS library ordering: modified, created, natural title, independent pins and favorites preference")
let nav = notes.nativeLibraryNavigation!
notes.floatingWorkspace?.restoreStandardWorkspace()
nav.selectScope(.folder("Архив"))
notes.openCalendarNoteURL(URL(string: "simplenotes://favorites")!)
check(nav.scope == .favorites && notes.searchField.stringValue.isEmpty,
      "A widget opens the global Favorites scope rather than filtering a stale folder")
nav.selectScope(.all)
let loadStart = Date()
for index in 0..<1000 {
  try write("Большая библиотека/Запись \(index).md", "Синтетическое содержимое \(index). \(index == 999 ? "Единственный контрольный маркер" : "Обычная строка")")
}
notes.refreshTree()
let volumeDeadline = Date().addingTimeInterval(12)
while notes.tree.count < 1240 && Date() < volumeDeadline { spin(0.05) }
check(notes.tree.count >= 1240, "Standard list represents more than a thousand indexed test notes")
let searchStart = Date()
notes.searchField.stringValue = "единственный контрольный маркер"
notes.applySearch()
check(notes.tree.count == 1 && notes.tree.first?.url.lastPathComponent == "Запись 999.md",
      "Large standard library searches cached note text and returns one exact match")
print("PASS standard volume: \(String(format: "%.2f", Date().timeIntervalSince(loadStart))) s create+refresh, \(String(format: "%.3f", Date().timeIntervalSince(searchStart))) s search")
notes.showNotesSidebar()


if CommandLine.arguments.contains("--ui") {
 application.finishLaunching()
 notes.showNotesSidebar()
 print("UI_READY: fake calendar and temporary notes only")
 let stop = URL(fileURLWithPath: "/tmp/simplenotes-calendar-library-ui-stop")
 try? manager.removeItem(at: stop)
 let deadline = Date().addingTimeInterval(180)
 application.activate(ignoringOtherApps: true)
 while !manager.fileExists(atPath: stop.path) && Date() < deadline {
   if let event = application.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { application.sendEvent(event) }
   application.updateWindows()
 }
 try? manager.removeItem(at: stop)
}
notes.externalWatchWork?.cancel()
notes.externalFileWatch?.cancel()
notes.externalDirectoryWatch?.cancel()
notes.indexQueue.cancelAllOperations()
notes.window.orderOut(nil)
print("PASS \(checks) focused calendar/library checks. Real calendars and user notes were not modified.")
