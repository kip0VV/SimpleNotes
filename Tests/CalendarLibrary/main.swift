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
check(notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Calendar buttons hidden initially")
notes.editCurrentNoteCalendar()
check(backend.accessRequests == 0 && notes.calendarEditor == nil, "Calendar actions never request permission outside settings")
notes.keyboardContextURL = notes.currentURL
let menu = NSMenu()
notes.menuNeedsUpdate(menu)
check(!menu.items.contains { $0.action == #selector(NotesApp.contextCalendar(_:)) }, "Context calendar action hidden without permission")
notes.keyboardContextURL = nil
check(notes.outline.action == nil && notes.outline.doubleAction == #selector(NotesApp.openSelection), "Compact list opens with double click")

// Settings are the only permission entry point, including denial and re-enabling.
backend.grantAccess = false
settings.calendarIntegration.state = .on
settings.toggleCalendarIntegration()
check(backend.accessRequests == 1 && !notes.calendarIntegrationAvailable, "Denied request leaves integration off")
check(notes.calendarButton.isHidden && !settings.calendarStatus.stringValue.isEmpty, "Denial hides button and explains access")
backend.grantAccess = true
settings.calendarIntegration.state = .on
settings.toggleCalendarIntegration()
check(backend.accessRequests == 2 && notes.calendarIntegrationAvailable, "Settings permission enables integration")
check(!notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Only regular button visible in regular mode")
notes.keyboardContextURL = notes.currentURL
notes.menuNeedsUpdate(menu)
check(menu.items.contains { $0.action == #selector(NotesApp.contextCalendar(_:)) }, "Context calendar action appears after permission")
notes.keyboardContextURL = nil
print("PASS calendar permissions: off by default, settings-only request, denial and conditional visibility")

// Quick note → one event, with readable content and an app link.
notes.openQuickNote()
check(notes.quickMode && !notes.quickCalendarButton.isHidden && notes.calendarButton.isHidden, "Quick calendar button appears only with permission")
notes.editor.string = "# Приём у врача\n\n**Взять:** результаты анализов\n- [ ] Паспорт"
notes.dirty = true
notes.editCurrentNoteCalendar()
check(notes.currentURL != nil && notes.calendarEditor != nil, "Calendar action saves quick draft before opening editor")
check(backend.events.isEmpty, "Opening calendar editor does not create an event")
let cancelledEditor = notes.calendarEditor!
cancelledEditor.cancel()
check(notes.calendarEditor == nil && backend.events.isEmpty && notes.quickCalendarButton.state == .off, "Cancel leaves note unlinked")
notes.editCurrentNoteCalendar()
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
check(backend.events.count == 1 && backend.events[identifier]?.body.contains("Прийти за 10 минут.") == true, "Quick auto-save updates same event")
check(backend.events[identifier]?.title == "Приём у врача · анализы", "Auto-save preserves custom event title")
let savesBefore = backend.saves
notes.flushQuickSave()
check(backend.saves == savesBefore, "Unchanged quick save makes no calendar write")
notes.expandQuickNote()
check(!notes.quickMode && !notes.calendarButton.isHidden && notes.quickCalendarButton.isHidden, "Regular/quick transition preserves button gating")
notes.editCurrentNoteCalendar()
check(notes.calendarEditor?.value.identifier == identifier, "Reopen edits existing event by ID")
notes.calendarEditor?.cancel()
print("PASS quick and regular calendar flow: readable event, cancel, saved draft, same-event sync and no duplicates")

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
settings.toggleCalendarIntegration()
check(!notes.calendarIntegrationAvailable && backend.events.count == 1, "Turning off keeps existing calendar event")
settings.calendarIntegration.state = .on
settings.toggleCalendarIntegration()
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

// Library navigation and previews on real native tables, including many notes.
for index in 0..<240 { try write("Архив/Заметка \(index).md", "Содержимое заметки \(index). Общая тема архива.") }
var scanner = NoteIndexScanner(root: fixture, order: [:], cache: [:])
notes.allNotes = try scanner.scan()
notes.applySearch()
notes.showNotesLibrary()
let library = notes.libraryController!
library.window?.setFrame(NSRect(x: 80, y: 80, width: 1180, height: 760), display: true)
spin(0.2)
check(library.notes.count == 245, "Library contains all notes in nested folders")
check(library.visibleNotes.count == library.notes.count, "All-notes scope")
library.sort.selectItem(at: 1)
library.changeSort()
let globallySorted = library.notes.sorted { lhs, rhs in
 let order = lhs.title.localizedStandardCompare(rhs.title)
 return order == .orderedSame ? lhs.path < rhs.path : order == .orderedAscending
}
check(library.visibleNotes.map(\.path) == globallySorted.map(\.path), "All-notes title sort ignores folder prefixes")
if let studyFolder = library.folders.first(where: { $0.scope == .folder("Учёба") }) {
 library.foldersView.collapseItem(studyFolder)
 library.reload(nodes: notes.allNotes, root: notes.root)
 let reloaded = library.folders.first { $0.scope == .folder("Учёба") }!
 check(!library.foldersView.isItemExpanded(reloaded), "Folder collapse survives index reload")
}

check(library.foldersView.numberOfRows >= 5, "Folder outline contains virtual and real folders")
check(library.notesView.action == nil && library.notesView.doubleAction == #selector(NotesLibraryController.openSelectedNote), "One click previews; double click opens editor")
library.select(scope: .root)
check(library.visibleNotes.allSatisfy { $0.folder.isEmpty } && library.visibleNotes.count == 2, "Root scope contains only unfiled notes")
library.select(scope: .folder("Учёба"))
check(library.visibleNotes.count == 2, "Folder scope includes descendants")
library.search.stringValue = "дискриминант"
library.filterNotes()
check(library.visibleNotes.count == 1 && library.previewTitle.stringValue == "Уравнения", "Full-text search updates preview")
check(library.previewText.string.contains("Квадратные уравнения"), "Selection previews full note text")
var renderedMath: Int?
let renderDeadline = Date().addingTimeInterval(8)
while renderedMath != 1 && Date() < renderDeadline {
 library.renderedPreview.evaluateJavaScript("document.querySelectorAll('.katex').length") { result, _ in renderedMath = result as? Int }
 spin(0.1)
}
check(renderedMath == 1, "Library preview renders actual Markdown math using bundled WebKit resources")
check(!library.renderedPreview.isHidden, "Formatted preview is visible")

check(notes.currentURL?.path == renamed.path, "Selecting/searching does not replace main editor")
library.search.stringValue = "нет такой заметки"
library.filterNotes()
check(library.visibleNotes.isEmpty && !library.editButton.isEnabled && library.previewTitle.stringValue == "Ничего не найдено", "Empty results clear selection and actions")
library.search.stringValue = ""
library.filterNotes()
library.select(scope: .folder("Архив"))
check(library.visibleNotes.count == 240 && library.notesView.numberOfRows == 240, "Large folder remains a scrollable native list")
library.sort.selectItem(at: 1)
library.changeSort()
check(library.visibleNotes.first?.title == "Заметка 0", "Natural title sorting")
check(LibraryExpansionGesture.isArmed(requestedWidth: 700, maximumWidth: 620), "Deliberate overshoot arms windowed library")
check(!LibraryExpansionGesture.isArmed(requestedWidth: 699, maximumWidth: 620), "Ordinary resize does not expand")
check(notes.sideHandle.endResize != nil && notes.libraryButton.action == #selector(NotesApp.showNotesLibrary), "Resize-release and explicit library button connected")
check(library.window?.collectionBehavior.contains(.fullScreenAuxiliary) == true, "Library can appear above a full-screen editor without switching Spaces")
notes.showNotesLibrary()
check(library.window?.styleMask.contains(.fullScreen) == false && notes.window.isVisible, "Library opens as a regular window and preserves editor")
let libraryAction = notes.noteActions.first { $0.id == "notesLibrary" }!
check(notes.actionBinding(libraryAction).0 == "l" && notes.actionBinding(libraryAction).1 == [.command, .shift], "All-notes shortcut defaults to Command-Shift-L")
check(settings.actionLabels["notesLibrary"] != nil, "All-notes shortcut can be changed in settings")
library.window?.performClose(nil)
let shortcutItem = notes.shortcutMenuItems["notesLibrary"]!
notes.performNoteAction(shortcutItem)
check(library.window?.isVisible == true && library.window?.styleMask.contains(.fullScreen) == false, "Shortcut action opens ordinary all-notes window")
let resizedFrame = NSRect(x: 100, y: 120, width: 1010, height: 650)
library.window?.setFrame(resizedFrame, display: true)
library.window?.performClose(nil)
notes.showNotesLibrary()
check(library.window?.frame == resizedFrame, "Reopening library preserves user window size and position")
library.select(scope: .root)
library.toggleExclusion()
check(library.selectedNote.map { notes.groupingExclusions.contains($0.path) } == true, "Library exclusion action reaches shared state")
library.toggleExclusion()
library.select(scope: .folder("Учёба/Алгебра"))
let opening = library.selectedNote!.url
library.openSelectedNote()
check(notes.currentURL?.path == opening.path && library.window?.isVisible == false, "Double-click action opens selected note in sole editor")
notes.openCalendarNoteURL(backend.events[identifier]!.noteURL)
check(notes.currentURL?.path == renamed.path, "Calendar return link opens the linked note")
print("PASS library: 245 notes, folders, nested scopes, search, preview, empty state, sorting, double click, exclusions and fullscreen entry")

if CommandLine.arguments.contains("--ui") {
 application.finishLaunching()
 notes.showNotesLibrary()
 library.select(scope: .folder("Учёба"))
 library.window?.makeKeyAndOrderFront(nil)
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
notes.libraryController?.window?.orderOut(nil)
notes.window.orderOut(nil)
print("PASS \(checks) focused calendar/library checks. Real calendars and user notes were not modified.")
