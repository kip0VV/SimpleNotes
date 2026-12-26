import Cocoa
import Foundation

// Synthetic independent host / widget processes. Never resolve production AppGroup,
// perform an AppIntent, open a real widget, or instantiate NotesApp.
let arguments = CommandLine.arguments
precondition(arguments.count == 3, "phase and fixture directory required")
let phase = arguments[1]
let temporary = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
precondition(temporary.lastPathComponent.hasPrefix("simplenotes-widget-processes."), "test fixture only")
let domain = "io.github.kip0vv.SimpleNotes.widget-journal-process-tests"
precondition(Bundle.main.bundleIdentifier == domain)
precondition(!WidgetBoardBridge.available, "no real embedded WidgetKit extension allowed")
let defaults = UserDefaults.standard // isolated bundle identifier, unlike an App Group suite
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain) }
let fm = FileManager.default
let appGroup = temporary.appendingPathComponent("MockGroup", isDirectory: true)
let root = temporary.appendingPathComponent("Original", isDirectory: true)
let beforeCopy = temporary.appendingPathComponent("CopyBeforeReconcile", isDirectory: true)
let afterCopy = temporary.appendingPathComponent("CopyAfterReconcile", isDirectory: true)
let movedRoot = temporary.appendingPathComponent("Moved", isDirectory: true)
let other = temporary.appendingPathComponent("Other", isDirectory: true)
let dismissedRoot = temporary.appendingPathComponent("Dismissed", isDirectory: true)
let dismissedSnapshot = temporary.appendingPathComponent("dismissed-snapshot.json")
let fixtureFile = temporary.appendingPathComponent("expected.json")
let snapshotFile = appGroup.appendingPathComponent("day-plan.json")
let key = WidgetBoardBridge.libraryKey(root)
let movedKey = WidgetBoardBridge.libraryKey(movedRoot)
let otherKey = WidgetBoardBridge.libraryKey(other)
var passed = 0
func check(_ value: @autoclosure () throws -> Bool, _ why: String, line: UInt = #line) throws {
  guard try value() else { fatalError("FAIL \(phase):\(line) \(why)") }
  passed += 1
}
func encode<T: Encodable>(_ value: T, to file: URL) throws {
  let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
  try encoder.encode(value).write(to: file, options: .atomic)
}
func decode<T: Decodable>(_ type: T.Type, at file: URL) throws -> T {
  try JSONDecoder().decode(type, from: Data(contentsOf: file))
}
func planningFile(_ library: URL) -> URL {
  library.appendingPathComponent(".simplenotes/planning.json")
}
struct PortableFixture: Decodable {
  let version: Int
  let cards: [DateBoardCard]
  let tasks: [DayPlanTask]
  let carry: [DayPlanCarryDecision]
}
struct Fixture: Codable {
  let now: Date
  let yesterday: String
  let today: String
  let tomorrow: String
  let card: DateBoardCard
  let pending: DayPlanTask
  let widgetChecked: DayPlanTask
  let alreadyDone: DayPlanTask
  let todayTask: DayPlanTask
  let tomorrowTask: DayPlanTask
  var original: [DayPlanTask] { [pending, widgetChecked, alreadyDone, todayTask, tomorrowTask] }
}
func journal(_ library: URL) -> [UUID: DayPlanCompletion] {
  let hash = WidgetBoardBridge.libraryKey(library)
  guard let sample = DayPlanWidgetFiles.completionFile(hash, UUID(), root: appGroup) else { return [:] }
  let folder = sample.deletingLastPathComponent()
  let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
  var changes: [UUID: DayPlanCompletion] = [:]
  for file in files where file.pathExtension == "json" {
    if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
       let change = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: file) { changes[id] = change }
  }
  return changes
}
func carryJournal(_ library: URL) -> [DayPlanCarryDecision] {
  guard let folder = DayPlanWidgetFiles.carryFolder(WidgetBoardBridge.libraryKey(library), root: appGroup) else { return [] }
  return DayPlanCarryFiles.decisions(in: folder)
}
func hostStore() -> DateDayPlanStore {
  DateDayPlanStore(defaults: defaults, readCompletions: journal, readCarryDecisions: carryJournal,
    recordSharedCarry: { decision, library in
      guard let folder = DayPlanWidgetFiles.carryFolder(WidgetBoardBridge.libraryKey(library), root: appGroup) else { return false }
      try DayPlanCarryFiles.record(decision, in: folder); return true
    })
}
func snapshot(_ store: DateDayPlanStore, _ library: URL) throws -> DayPlanSnapshot {
  try store.widgetSnapshot(library)
}
func task(_ id: UUID, in tasks: [DayPlanTask]) -> DayPlanTask { tasks.first(where: { $0.id == id })! }
func expectedCarried(_ original: Fixture, journalKey: URL) -> [UUID: DayPlanTask] {
  var pending = original.pending; pending.day = original.today; pending.appliedWidgetCarryDay = original.today
  var checked = original.widgetChecked; checked.completed = true
  checked.appliedWidgetCompletion = journal(journalKey)[checked.id]?.generation
  return Dictionary(uniqueKeysWithValues: [pending, checked, original.alreadyDone, original.todayTask, original.tomorrowTask].map { ($0.id, $0) })
}
func taskDictionary(_ tasks: [DayPlanTask]) -> [UUID: DayPlanTask] {
  Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
}
func checkUntouchedNote(_ library: URL) throws {
  try check(String(contentsOf: library.appendingPathComponent("sample.md"), encoding: .utf8) == "# Синтетическая заметка\n", "planning never rewrites linked note")
}

switch phase {
case "seed-host":
  _ = NSApplication.shared // Host only, no window or NotesApp.
  for directory in [root, appGroup, other] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
  try "# Синтетическая заметка\n".write(to: root.appendingPathComponent("sample.md"), atomically: true, encoding: .utf8)
  let now = Date()
  let days = DayPlanCarry.days(at: now)!
  let tomorrow = DayPlanWidgetFiles.day(Calendar.current.date(byAdding: .day, value: 1, to: now)!)
  let card = DateBoardCard(day: days.today, text: "Синтетическая карточка", notePath: "sample.md", x: 37, y: 121, priority: 3,
    scale: 1.3, width: 290, height: 211, fontSize: 19, backgroundOpacity: 0.72)
  let source = Fixture(now: now, yesterday: days.yesterday, today: days.today, tomorrow: tomorrow, card: card,
    pending: DayPlanTask(day: days.yesterday, text: "Перенести вчерашнее", time: "08:10", manuallyOrdered: true, fontSize: 22, textColor: .purple),
    widgetChecked: DayPlanTask(day: days.yesterday, text: "Отметить с виджета", time: "11:30", fontSize: 18, textColor: .amber),
    alreadyDone: DayPlanTask(day: days.yesterday, text: "Уже выполнено", completed: true, fontSize: 16, textColor: .green),
    todayTask: DayPlanTask(day: days.today, text: "Сегодня", manuallyOrdered: true, textColor: .blue),
    tomorrowTask: DayPlanTask(day: tomorrow, text: "Завтра", time: "13:45", fontSize: 24, textColor: .red))
  let store = hostStore()
  try DateBoardStore(defaults: defaults).save([card], library: root)
  try store.save(source.original, library: root)
  try check(fm.fileExists(atPath: planningFile(root).path), "portable planning created in real synthetic library")
  try check(store.load(root) == source.original, "exact source fields survive first host write")
  let portable = try decode(PortableFixture.self, at: planningFile(root))
  try check(portable.version == 1 && portable.cards == [card] && portable.tasks == source.original && portable.carry.isEmpty, "portable file has card and tasks in one versioned document")
  try encode(source, to: fixtureFile)
  let published = try snapshot(store, root)
  try encode(published, to: snapshotFile)
  try check(published.libraryKey == key && published.tasks.count == 5 && (published.carryDecisions ?? []).isEmpty, "host builds real WidgetKit snapshot payload with isolated library key")
  try check(published.tasks.first(where: { $0.id == source.pending.id })?.textSwatches == source.pending.textColor?.swatches, "published task preserves presentation swatches")
  try fm.copyItem(at: root, to: beforeCopy)
  try fm.copyItem(at: root, to: dismissedRoot)
  try encode(snapshot(store, dismissedRoot), to: dismissedSnapshot)
  try check(Data(contentsOf: planningFile(beforeCopy)) == Data(contentsOf: planningFile(root)), "copy before widget actions is exact file copy")
  try check(key != WidgetBoardBridge.libraryKey(beforeCopy) && key != movedKey && key != otherKey, "distinct canonical roots have isolated widget journal keys")
case "closed-widget":
  // No host `DateDayPlanStore`, `NotesApp`, NSApplication or real container here.
  let source = try decode(Fixture.self, at: fixtureFile)
  let before = try Data(contentsOf: planningFile(root))
  let published = try decode(DayPlanSnapshot.self, at: snapshotFile)
  let checkedID = source.widgetChecked.id
  try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: checkedID, completed: true, root: appGroup)
  let file = DayPlanWidgetFiles.completionFile(key, checkedID, root: appGroup)
  let first = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: file)!
  try check(first.completed && DayPlanWidgetFiles.effectiveTasks(published, carry: [], root: appGroup).first(where: { $0.id == checkedID })?.completed == true, "checked state appears with host closed")
  try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: checkedID, completed: false, root: appGroup)
  let second = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: file)!
  try check(!second.completed && first.generation != second.generation, "uncheck persisted as new generation")
  try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: checkedID, completed: true, root: appGroup)
  let final = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: file)!
  do { try DayPlanWidgetFiles.setCompletion(libraryKey: otherKey, id: checkedID, completed: false, root: appGroup); fatalError("stale key accepted") }
  catch DayPlanWidgetFailure.libraryChanged { passed += 1 }
  do { try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: UUID(), completed: true, root: appGroup); fatalError("missing id accepted") }
  catch DayPlanWidgetFailure.missingTask { passed += 1 }
  try check(DayPlanWidgetFiles.read(DayPlanCompletion.self, from: file)?.generation == final.generation && final.completed, "invalid commands didn't modify journal")
  try check(DayPlanWidgetFiles.decideCarry(libraryKey: key, shownDay: source.today, accept: true, root: appGroup, now: source.now), "production carry helper accepted pending yesterday task while host closed")
  try check(!DayPlanWidgetFiles.decideCarry(libraryKey: key, shownDay: source.today, accept: false, root: appGroup, now: source.now), "second same-day dismissal can't overwrite accepted carry")
  try check(!DayPlanWidgetFiles.decideCarry(libraryKey: otherKey, shownDay: source.today, accept: true, root: appGroup, now: source.now), "wrong library cannot write carry")
  try check(!DayPlanWidgetFiles.decideCarry(libraryKey: key, shownDay: source.tomorrow, accept: true, root: appGroup, now: source.now), "stale calendar day cannot write carry")
  let decisions = carryJournal(root)
  try check(decisions.count == 1 && decisions[0].taskIDs == [source.pending.id], "carry excludes previously completed and freshly checked tasks")
  let effective = DayPlanWidgetFiles.effectiveTasks(published, carry: decisions, root: appGroup)
  let carried = effective.first(where: { $0.id == source.pending.id })!
  try check(carried.day == source.today && carried.appliedWidgetCarryDay == source.today && carried.text == source.pending.text && carried.time == source.pending.time && carried.fontSize == source.pending.fontSize && carried.manuallyOrdered == true && carried.textSwatches == source.pending.textColor?.swatches, "widget move preserves original ID, time, order and appearance")
  try check(Set(effective.map(\.id)).count == source.original.count && effective.first(where: { $0.id == source.alreadyDone.id })?.day == source.yesterday, "carry is move not duplicate and leaves completed yesterday task")
  try check(DayPlanWidgetFiles.setNavigation(libraryKey: key, tomorrow: true, root: appGroup, now: source.now), "widget tomorrow action writes navigation journal while host closed")
  let navigation = DayPlanWidgetFiles.read(DayPlanNavigation.self, from: DayPlanWidgetFiles.navigationFile(key, root: appGroup))
  try check(navigation?.baseDay == source.today && navigation?.tomorrow == true, "tomorrow navigation is readable in fixture")
  try check(!DayPlanWidgetFiles.setNavigation(libraryKey: otherKey, tomorrow: false, root: appGroup, now: source.now), "stale navigation key cannot modify current snapshot")
  try check(DayPlanWidgetFiles.setNavigation(libraryKey: key, tomorrow: false, root: appGroup, now: source.now), "widget back-to-today action is persisted while host closed")
  try check(DayPlanWidgetFiles.read(DayPlanNavigation.self, from: DayPlanWidgetFiles.navigationFile(key, root: appGroup))?.tomorrow == false, "today navigation is readable in fixture")
  // Declining carry is a real separate immutable answer, not an accepted
  // move with an empty source caused by completing every task.
  let decline = try decode(DayPlanSnapshot.self, at: dismissedSnapshot)
  try encode(decline, to: snapshotFile)
  try check(DayPlanWidgetFiles.decideCarry(libraryKey: decline.libraryKey, shownDay: source.today, accept: false, root: appGroup, now: source.now), "widget leave-yesterday action persisted while host closed")
  try check(!DayPlanWidgetFiles.decideCarry(libraryKey: decline.libraryKey, shownDay: source.today, accept: true, root: appGroup, now: source.now), "later same-day accept cannot overwrite dismissal")
  try check(carryJournal(dismissedRoot).count == 1 && carryJournal(dismissedRoot)[0].taskIDs.isEmpty, "dismissal journal contains no moved tasks")
  try encode(published, to: snapshotFile)
  try check(Data(contentsOf: planningFile(root)) == before, "widget process affects group journals only, never portable file directly")
case "reconcile-host":
  _ = NSApplication.shared
  let source = try decode(Fixture.self, at: fixtureFile)
  let store = hostStore()
  let originalBytes = try Data(contentsOf: planningFile(root))
  let expected = expectedCarried(source, journalKey: root)
  try check(taskDictionary(store.previewTasks(root)) == expected, "read-only preview sees both journal operations")
  try check(Data(contentsOf: planningFile(root)) == originalBytes, "preview does not reconcile portable file")
  let tasks = try store.load(root)
  try check(taskDictionary(tasks) == expected, "fresh host process reconciles exact original IDs and field changes")
  let reconciled = try decode(PortableFixture.self, at: planningFile(root))
  try check(reconciled.cards == [source.card] && taskDictionary(reconciled.tasks) == expected && reconciled.carry == carryJournal(root), "host persisted card, day tasks and confirmed carry atomically")
  let version = try Data(contentsOf: planningFile(root))
  try check(store.load(root) == tasks && Data(contentsOf: planningFile(root)) == version, "second reconciliation idempotent byte-for-byte")
  try check(store.load(beforeCopy) == source.original && store.carryDecisions(beforeCopy).isEmpty, "copy-before-reconcile never consumes old-root journal")
  try check(store.load(dismissedRoot) == source.original, "fresh host reconciliation of dismissal does not move or duplicate any task")
  let dismissed = try decode(PortableFixture.self, at: planningFile(dismissedRoot))
  try check(dismissed.tasks == source.original && dismissed.carry.count == 1 && dismissed.carry[0].taskIDs.isEmpty, "dismissal decision is portable and tasks stay untouched")
  try check(store.load(other).isEmpty && !fm.fileExists(atPath: planningFile(other).path), "unrelated library neither mutated nor created planning file")
  try checkUntouchedNote(root); try checkUntouchedNote(beforeCopy)
  try fm.copyItem(at: root, to: afterCopy)
  try fm.moveItem(at: root, to: movedRoot)
  try check(!fm.fileExists(atPath: root.path) && Data(contentsOf: planningFile(movedRoot)) == version && Data(contentsOf: planningFile(afterCopy)) == version, "actual filesystem copy and move preserve reconciled portable file")
case "stale-widget":
  let source = try decode(Fixture.self, at: fixtureFile)
  // The WidgetKit snapshot is still keyed to the old path. A stale desktop
  // action can write only that old hash; it must not affect copied/moved root.
  try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: source.widgetChecked.id, completed: false, root: appGroup)
  try check(journal(root)[source.widgetChecked.id]?.completed == false && journal(movedRoot).isEmpty && journal(afterCopy).isEmpty, "late old-root action remains in old-key journal only")
case "publish-new-host":
  _ = NSApplication.shared
  let source = try decode(Fixture.self, at: fixtureFile)
  let store = hostStore()
  let moved = try store.load(movedRoot), copied = try store.load(afterCopy)
  try check(moved == copied, "fresh host sees same reconciled portable plan in moved and copied folders")
  try check(task(source.widgetChecked.id, in: moved).completed && task(source.pending.id, in: moved).day == source.today, "late stale widget does not undo copied/moved data")
  try check(store.carryDecisions(movedRoot).count == 1 && store.carryDecisions(movedRoot) == store.carryDecisions(afterCopy), "confirmed portable carry travels but not previous-origin journal")
  try check(DateBoardStore(defaults: defaults).load(movedRoot) == [source.card] && DateBoardStore(defaults: defaults).load(afterCopy) == [source.card], "card geometry, note path, font, opacity, priority retained after copy and move")
  try checkUntouchedNote(movedRoot); try checkUntouchedNote(afterCopy)
  let updated = try snapshot(store, movedRoot)
  try check(updated.libraryKey == movedKey && (updated.carryDecisions ?? []).count == 1, "new-root publication contains confirmed portable carry and new key")
  try encode(updated, to: snapshotFile)
case "new-root-widget":
  let source = try decode(Fixture.self, at: fixtureFile)
  do { try DayPlanWidgetFiles.setCompletion(libraryKey: key, id: source.widgetChecked.id, completed: false, root: appGroup); fatalError("old key accepted after new-root publication") }
  catch DayPlanWidgetFailure.libraryChanged { passed += 1 }
  try check(!DayPlanWidgetFiles.decideCarry(libraryKey: movedKey, shownDay: source.today, accept: true, root: appGroup, now: source.now), "published confirmed decision prevents a second carry even without local new-root journal")
  try check(carryJournal(movedRoot).isEmpty, "duplicate carry didn't create new journal")
  try DayPlanWidgetFiles.setCompletion(libraryKey: movedKey, id: source.widgetChecked.id, completed: false, root: appGroup)
  try check(journal(movedRoot)[source.widgetChecked.id]?.completed == false && journal(afterCopy).isEmpty, "new-key action persists only to moved-root journal")
case "final-host":
  _ = NSApplication.shared
  let source = try decode(Fixture.self, at: fixtureFile)
  let store = hostStore()
  let moved = try store.load(movedRoot)
  let copy = try store.load(afterCopy)
  var expected = task(source.widgetChecked.id, in: copy)
  expected.completed = false; expected.appliedWidgetCompletion = journal(movedRoot)[expected.id]?.generation
  try check(task(expected.id, in: moved) == expected && task(expected.id, in: copy).completed, "fresh host reconciles new-key change without touching after-copy")
  try check(task(source.pending.id, in: moved) == task(source.pending.id, in: copy) && moved.count == source.original.count, "no duplicate/missing task and independent carried record preserved")
  try check(store.load(beforeCopy) == source.original && store.load(other).isEmpty, "original-before copy and third root still isolated")
  let onDisk = try decode(PortableFixture.self, at: planningFile(movedRoot))
  try check(onDisk.cards == [source.card] && taskDictionary(onDisk.tasks) == taskDictionary(moved) && onDisk.carry.count == 1, "final portable document valid and full fields preserved")
  try checkUntouchedNote(movedRoot); try checkUntouchedNote(afterCopy)
  try check(!WidgetBoardBridge.available, "no production app group or desktop widget was used")
default: fatalError("unknown phase")
}
print("PASS \(phase) pid=\(ProcessInfo.processInfo.processIdentifier) checks=\(passed)")
