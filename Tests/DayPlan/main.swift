import Cocoa
import SwiftUI

let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.day-plan-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let temporary = manager.temporaryDirectory.appendingPathComponent("SimpleNotes-DayPlan-" + UUID().uuidString)
let root = temporary.appendingPathComponent("Notes")
let secondary = temporary.appendingPathComponent("Other")
let unreachable = temporary.appendingPathComponent("Unreadable")
try manager.createDirectory(at: root, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: temporary) }
defaults.set(root.path, forKey: "notesDirectory")
let file = root.appendingPathComponent("untouched.md")
try "# Не менять".write(to: file, atomically: true, encoding: .utf8)

var passed = 0
func check(_ value: @autoclosure () throws -> Bool, _ why: String, line: UInt = #line) throws {
  guard try value() else { fatalError("FAIL \(line) \(why)") }
  passed += 1
}

let store = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true)
let today = DateBoardCard.day(Date())
let tomorrowDate = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
let tomorrow = DateBoardCard.day(tomorrowDate)
let breakfast = DayPlanTask(day: today, text: "Завтрак", time: "07:45", fontSize: 22, textColor: .purple)
let dinner = DayPlanTask(day: today, text: "Ужин", time: "19:15")
let later = DayPlanTask(day: today, text: "Без времени")
let different = DayPlanTask(day: tomorrow, text: "Другой день")
let quick = DayPlanTask.quickEntry(" 9:30 Разобрать билеты ", day: today)
try check(quick?.time == "09:30" && quick?.text == "Разобрать билеты", "recognizes a time typed in front of a task")
try check(DayPlanTask.quickEntry("Решить 3 задачи", day: today)?.time == "", "plain text still enters without a time")
try check(DayPlanTask.quickEntry("25:10 текст", day: today)?.text == "25:10 текст", "invalid later-like time never drops text")
let batch = [later, dinner, different, breakfast]
try store.save(batch, library: root)
try check(store.load(root) == batch, "preserves date, time, text color, type size and labels")
// Real Home preview sees the effective shared completion without becoming a
// second writer, acknowledging journals or publishing snapshots.
let previewKey = DateBoardStore(defaults: defaults, allowLegacyVirtualRoots: true).key(root)
let previewRaw = defaults.dictionary(forKey: "simpleNotesDayPlans")?[previewKey] as? Data
var previewWrites = 0
let previewCompletion = WidgetBoardBridge.DayCompletion(generation: UUID(), completed: true)
let readonlyPreview = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true, readCompletions: { _ in [breakfast.id: previewCompletion] },
  readCarryDecisions: { _ in [] }, recordSharedCarry: { _, _ in previewWrites += 1; return false })
let effectivePreview = try readonlyPreview.previewTasks(root)
try check(effectivePreview.first(where: { $0.id == breakfast.id })?.completed == true,
  "Home preview overlays effective completion")
try check(defaults.dictionary(forKey: "simpleNotesDayPlans")?[previewKey] as? Data == previewRaw && previewWrites == 0,
  "Home preview never persists, reconciles or publishes a widget timeline")

let ordinaryPayload = try JSONEncoder().encode(later)
try check(JSONDecoder().decode(DayPlanTask.self, from: ordinaryPayload).textColor == nil,
          "old task without text color decodes as default")
let swatches = breakfast.textColor!.swatches
var widgetRow = WidgetBoardBridge.DayTask(id: breakfast.id, day: breakfast.day, text: breakfast.text,
  time: breakfast.time, completed: false, priority: nil, fontSize: breakfast.fontSize)
widgetRow.textSwatches = swatches
let widgetPayload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(widgetRow)) as! [String: Any]
try check((widgetPayload["textSwatches"] as? [NSNumber])?.map(\.uint32Value) == swatches,
          "widget snapshot carries the same light and dark sRGB colors")
// Exercise the exact journal path used by the installed widget, without
// signing a test process or touching the actual App Group.
let appGroupFixture = temporary.appendingPathComponent("AppGroup")
try manager.createDirectory(at: appGroupFixture, withIntermediateDirectories: true)
let fixtureKey = String(repeating: "a", count: 64)
let staleKey = String(repeating: "b", count: 64)
let fixtureSnapshot = DayPlanSnapshot(libraryKey: fixtureKey, tasks: [widgetRow])
let fixtureSnapshotURL = appGroupFixture.appendingPathComponent("day-plan.json")
try JSONEncoder().encode(fixtureSnapshot).write(to: fixtureSnapshotURL)
try DayPlanWidgetFiles.setCompletion(libraryKey: fixtureKey, id: widgetRow.id, completed: true, root: appGroupFixture)
let fixtureJournal = DayPlanWidgetFiles.completionFile(fixtureKey, widgetRow.id, root: appGroupFixture)
let firstEdit = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: fixtureJournal)
try check(firstEdit?.completed == true &&
          DayPlanWidgetFiles.effectiveTasks(fixtureSnapshot, carry: [], root: appGroupFixture).first?.completed == true,
          "widget marks a row using the shared app-group journal")
try DayPlanWidgetFiles.setCompletion(libraryKey: fixtureKey, id: widgetRow.id, completed: false, root: appGroupFixture)
let secondEdit = DayPlanWidgetFiles.read(DayPlanCompletion.self, from: fixtureJournal)
try check(secondEdit?.completed == false && secondEdit?.generation != firstEdit?.generation &&
          DayPlanWidgetFiles.effectiveTasks(fixtureSnapshot, carry: [], root: appGroupFixture).first?.completed == false,
          "widget unmarks the same row using a fresh persisted generation")
do {
  try DayPlanWidgetFiles.setCompletion(libraryKey: staleKey, id: widgetRow.id, completed: true, root: appGroupFixture)
  fatalError("stale library accepted")
} catch DayPlanWidgetFailure.libraryChanged { passed += 1 }
do {
  try DayPlanWidgetFiles.setCompletion(libraryKey: fixtureKey, id: UUID(), completed: true, root: appGroupFixture)
  fatalError("deleted record accepted")
} catch DayPlanWidgetFailure.missingTask { passed += 1 }
try check(DayPlanWidgetFiles.read(DayPlanCompletion.self, from: fixtureJournal)?.generation == secondEdit?.generation,
          "invalid or stale clicks do not modify the completion journal")
try check(store.load(secondary).isEmpty, "records do not leak across libraries")
try check(DayPlanTask.ordered(batch, day: today) == [breakfast, dinner, later], "sorts timed tasks before unscheduled")
try check(DayPlanTask.ordered(batch, day: tomorrow) == [different], "distinct day plans")
var invalid = breakfast
invalid.time = "25:00"
do { try store.save([invalid], library: root); fatalError("invalid input accepted") } catch { passed += 1 }
try check(store.load(root) == batch, "invalid input leaves saved entries unchanged")
let invalidJSON = Data("invalid".utf8)
let invalidKey = DateBoardStore(defaults: defaults, allowLegacyVirtualRoots: true).key(unreachable)
var all = defaults.dictionary(forKey: "simpleNotesDayPlans") ?? [:]
all[invalidKey] = invalidJSON
defaults.set(all, forKey: "simpleNotesDayPlans")
do { try store.save([breakfast], library: unreachable); fatalError("corrupt value overwritten") } catch { passed += 1 }
try check(defaults.dictionary(forKey: "simpleNotesDayPlans")?[invalidKey] as? Data == invalidJSON, "invalid stored data preserved")
var chosen = root
let model = DayPlanModel(store: store, library: root, currentLibrary: { chosen })
model.toggle(breakfast)
try check(store.load(root).first(where: { $0.id == breakfast.id })?.completed == true, "completion persists")
model.remove(dinner)
try check(!store.load(root).contains(dinner), "removal updates the plan")
model.undoRemove()
try check(store.load(root).contains(dinner), "undo restores only removed item")
chosen = secondary
try check(!model.update(breakfast), "stale editor cannot modify another library")
try check(!model.update(breakfast), "a reloaded stale editor cannot insert an old task")
try check(store.load(secondary).isEmpty, "stale editor did not write destination")
model.date = tomorrowDate
try check(model.day == tomorrow, "picker uses civil date")
let weekCalendar = DayPlanCalendar.calendar
let february = weekCalendar.date(from: DateComponents(year: 2028, month: 2, day: 29))!
let februaryGrid = DayPlanCalendar.grid(for: february)
try check(februaryGrid.count == 42 && februaryGrid[0] == nil, "calendar grid begins on Monday and pads Tuesday month start")
try check(februaryGrid.compactMap { $0 }.count == 29, "calendar handles leap February")
try check(DateBoardCard.day(DayPlanCalendar.shifted(february, by: 1, unit: .day)) == "2028-03-01", "next-day shortcut crosses month")
let january = DayPlanCalendar.shifted(DayPlanCalendar.monthStart(february), by: -1, unit: .month)
try check(DateBoardCard.day(january) == "2028-01-01", "month arrow moves from first day")
try check(DayPlanTask.normalizedTime(" 9:30 ") == "09:30" && DayPlanTask.normalizedTime("") == "", "optional clock accepts keyboard entry")
try check(DayPlanTask.normalizedTime("24:00") == nil && DayPlanTask.normalizedTime("12:72") == nil && DayPlanTask.normalizedTime("930") == nil, "invalid clock disabled")
let dragRoot = temporary.appendingPathComponent("Drag")
let dragModel = DayPlanModel(store: store, library: dragRoot, currentLibrary: { dragRoot })
let alpha = DayPlanTask(day: dragModel.day, text: String(repeating: "Длинное дело без времени. ", count: 160))
let beta = DayPlanTask(day: dragModel.day, text: "Второе дело")
let gamma = DayPlanTask(day: dragModel.day, text: "Третье дело")
try store.save([dinner, alpha, different, beta, breakfast, gamma], library: dragRoot)
dragModel.reload()
try check(dragModel.moveUntimed(alpha.id, onto: gamma.id), "drag untimed to end")
try check(dragModel.dayTasks.map(\.id) == [breakfast, dinner, beta, gamma, alpha].map(\.id), "timed chronological and untimed in drag order")
try check(dragModel.moveUntimed(alpha.id, onto: beta.id), "drag untimed to start")
try check(dragModel.moveUntimed(alpha.id, onto: dinner.id), "untimed can move between timed tasks")
try check(dragModel.dayTasks.map(\.id) == [breakfast, alpha, dinner, beta, gamma].map(\.id),
          "timed remain chronological with untimed item in between")
try check(!dragModel.moveUntimed(dinner.id, onto: alpha.id), "a timed task cannot be dragged")
try check(!dragModel.moveUntimed(alpha.id, onto: different.id), "other-day task is not a drop target")
let secondDragModel = DayPlanModel(store: store, library: dragRoot, currentLibrary: { dragRoot })
try check(secondDragModel.dayTasks.map(\.id) == [breakfast, alpha, dinner, beta, gamma].map(\.id) && secondDragModel.dayTasks[1].text == alpha.text, "drag order and long title survive reopen")
try check(DayPlanCalendar.date(for: "2028-02-29").map(DateBoardCard.day) == "2028-02-29", "valid widget deep link date")
try check(DayPlanCalendar.date(for: "2028-02-30") == nil && DayPlanCalendar.date(for: "2028-2-9") == nil, "malformed widget deep link rejected")
let widgetRoot = temporary.appendingPathComponent("Widget")
var completion: WidgetBoardBridge.DayCompletion?
let widgetStore = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true, readCompletions: { library in
  guard library == widgetRoot, let completion else { return [:] }
  return [alpha.id: completion]
})
try widgetStore.save([alpha, beta], library: widgetRoot)
let widgetModel = DayPlanModel(store: widgetStore, library: widgetRoot, currentLibrary: { widgetRoot })
let generation = UUID()
completion = .init(generation: generation, completed: true)
var renamed = alpha
renamed.text = "Переименовано"
renamed.textColor = .green
try check(widgetModel.update(renamed), "app edit can be saved after widget toggle")
try check(widgetModel.dayTasks.first?.completed == true && widgetModel.dayTasks.first?.appliedWidgetCompletion == generation,
          "stale app field edit preserves widget completion")
try check(widgetModel.dayTasks.first?.textColor == .green, "color edit survives widget completion merge")
widgetModel.toggle(widgetModel.dayTasks[0])
try check(widgetStore.load(widgetRoot).first?.completed == false, "app toggle wins over already observed widget generation")
completion = .init(generation: UUID(), completed: true)
widgetModel.refreshCompletions()
try check(widgetModel.dayTasks.first?.completed == true, "new widget generation refreshes open plan")
let returnGeneration = UUID()
completion = .init(generation: returnGeneration, completed: false)
widgetModel.refreshCompletions()
let reopenedWidgetModel = DayPlanModel(store: widgetStore, library: widgetRoot, currentLibrary: { widgetRoot })
try check(widgetModel.dayTasks.first?.completed == false &&
          reopenedWidgetModel.dayTasks.first?.completed == false &&
          reopenedWidgetModel.dayTasks.first?.appliedWidgetCompletion == returnGeneration,
          "returning a completed task from the widget persists across reopen")
try check(reopenedWidgetModel.dayTasks.first?.text == renamed.text &&
          reopenedWidgetModel.dayTasks.first?.textColor == .green,
          "unmarking from the widget preserves task text and formatting")
let carryRoot = temporary.appendingPathComponent("Carry")
let journal = temporary.appendingPathComponent("CarryJournal")
let dates = DayPlanCarry.days(at: Date())!
let yesterday = dates.yesterday
let earlierDate = DayPlanCalendar.shifted(Date(), by: -2, unit: .day)
let earlier = DateBoardCard.day(earlierDate)
let old = DayPlanTask(day: yesterday, text: "Проверить счёт", time: "08:17", manuallyOrdered: true,
                      fontSize: 23, textColor: .purple)
let finished = DayPlanTask(day: yesterday, text: "Уже сделано", completed: true)
let markedFromWidget = DayPlanTask(day: yesterday, text: "Отмечено на рабочем столе")
let outside = DayPlanTask(day: earlier, text: "Позавчера")
let openToday = DayPlanTask(day: today, text: "Уже в плане", time: "17:45")
let move = DayPlanCarryDecision(id: UUID(), fromDay: yesterday, toDay: today, taskIDs: [old.id])
let widgetDone = WidgetBoardBridge.DayCompletion(generation: UUID(), completed: true)
let carryStore = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true, readCompletions: { _ in [markedFromWidget.id: widgetDone] },
                                readCarryDecisions: { $0 == carryRoot ? DayPlanCarryFiles.decisions(in: journal) : [] })
try carryStore.save([old, finished, outside, openToday, markedFromWidget], library: carryRoot)
try check(DayPlanCarry.pendingIDs(carryStore.load(carryRoot), yesterday: yesterday) == [old.id],
          "counts only unfinished items from yesterday, including widget completion")
try DayPlanCarryFiles.record(move, in: journal)
try DayPlanCarryFiles.record(.init(id: UUID(), fromDay: yesterday, toDay: today, taskIDs: []), in: journal)
try check(DayPlanCarryFiles.decision(in: journal, day: today)?.id == move.id, "a second tap cannot replace today's decision")
let carried = try carryStore.load(carryRoot)
var moved = old
moved.day = today
moved.appliedWidgetCarryDay = today
try check(carried.contains(moved) && carried.count == 5 && !carried.contains(old),
          "moving preserves the same identity, time, color, size and custom placement")
try check(carried.contains(finished) && carried.contains(outside) && carried.contains(openToday),
          "leaves completed tasks, older tasks and today's existing work alone")
try check(try carryStore.load(carryRoot) == carried, "reopening does not duplicate tasks")
var stale = old
stale.text = "Изменено в открытом редакторе"
let savedAfterStaleEdit = try carryStore.save(carried.map { $0.id == stale.id ? stale : $0 }, library: carryRoot)
try check(savedAfterStaleEdit.contains(where: { $0.id == old.id && $0.day == today && $0.text == stale.text }),
          "a stale editor cannot undo the move")
var manuallyMovedBack = moved
manuallyMovedBack.day = yesterday
try check(DayPlanCarry.applied([move], to: [manuallyMovedBack]) == [manuallyMovedBack],
          "an already applied decision never repeats even if a task is moved back")
let dismissalFolder = temporary.appendingPathComponent("Dismiss")
let dismiss = DayPlanCarryDecision(id: UUID(), fromDay: yesterday, toDay: today, taskIDs: [])
try DayPlanCarryFiles.record(dismiss, in: dismissalFolder)
try DayPlanCarryFiles.record(move, in: dismissalFolder)
let dismissed = DayPlanCarryFiles.decisions(in: dismissalFolder)
try check(dismissed.count == 1 && dismissed[0].id == dismiss.id &&
          DayPlanCarry.applied(dismissed, to: [old]) == [old], "dismissal is durable and never changes tasks")
try check(DayPlanCarryFiles.decision(in: dismissalFolder, day: tomorrow) == nil, "dismissal expires for the next local day")
let chain = DayPlanCarryDecision(id: UUID(), fromDay: today, toDay: tomorrow, taskIDs: [old.id])
try check(DayPlanCarry.applied([chain, move], to: [old]).first?.day == tomorrow,
          "consecutive moves made with the app closed reconcile chronologically")
try check(carryStore.load(secondary).isEmpty, "moves never cross the library boundary")
let localCarryRoot = temporary.appendingPathComponent("LocalCarry")
let localDismissRoot = temporary.appendingPathComponent("LocalDismiss")
let secondPending = DayPlanTask(day: yesterday, text: "Ещё не закончено", fontSize: 17, textColor: .green)
let localBatch = [old, secondPending, finished, openToday]
let localCarryStore = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true, readCompletions: { _ in [:] },
    readCarryDecisions: { _ in [] }, recordSharedCarry: { _, _ in false })
try localCarryStore.save(localBatch, library: localCarryRoot)
let localCarried = try localCarryStore.decideCarry(true, library: localCarryRoot)
var localSecond = secondPending; localSecond.day = today; localSecond.appliedWidgetCarryDay = today
try check(localCarried.count == localBatch.count && localCarried.contains(moved) && localCarried.contains(localSecond) &&
          localCarried.contains(finished) && localCarried.contains(openToday),
          "Local Today carry preserves task identities, formatting, times and completed entries")
try check(try localCarryStore.decideCarry(true, library: localCarryRoot) == localCarried,
          "Repeating local carry is a no-op")
try localCarryStore.save(localBatch, library: localDismissRoot)
let locallyDismissed = try localCarryStore.decideCarry(false, library: localDismissRoot)
let afterRepeatedLocalCarry = try localCarryStore.decideCarry(true, library: localDismissRoot)
try check(locallyDismissed == localBatch && afterRepeatedLocalCarry == localBatch,
          "Local dismissal preserves tasks and prevents another carry for the same day")
let raceRoot = temporary.appendingPathComponent("CarryRace")
var authoritativeCarry: [DayPlanCarryDecision] = []
let raceStore = DateDayPlanStore(defaults: defaults, allowLegacyVirtualRoots: true, readCompletions: { _ in [:] },
    readCarryDecisions: { _ in authoritativeCarry }, recordSharedCarry: { candidate, _ in
      // The widget dismisses just before the app's move reaches the shared journal.
      authoritativeCarry = [.init(id: UUID(), fromDay: candidate.fromDay, toDay: candidate.toDay, taskIDs: [])]
      return true
    })
try raceStore.save(localBatch, library: raceRoot)
let afterRace = try raceStore.decideCarry(true, library: raceRoot)
try check(afterRace == localBatch && authoritativeCarry.first?.taskIDs.isEmpty == true,
          "An authoritative widget dismissal wins if the app and widget race on today's carry decision")



// The user-facing checkbox reflects the last confirmed write, not an
// optimistic animation or a stale task instance.
let checkboxRoot = temporary.appendingPathComponent("Checkbox")
let checkboxTask = DayPlanTask(day: today, text: "Подтверждённое состояние")
_ = try store.save([checkboxTask], library: checkboxRoot)
let checkboxModel = DayPlanModel(store: store, library: checkboxRoot, currentLibrary: { checkboxRoot })
try check(checkboxModel.setCompleted(true, id: checkboxTask.id) && checkboxModel.dayTasks.first?.completed == true,
          "Actual desired checkbox true commits")
try check(checkboxModel.setCompleted(true, id: checkboxTask.id) && checkboxModel.dayTasks.first?.completed == true,
          "Repeated checkbox event is idempotent and never toggles twice")
try check(checkboxModel.setCompleted(false, id: checkboxTask.id) && checkboxModel.dayTasks.first?.completed == false,
          "Desired unchecked state commits")
let planKey = "simpleNotesDayPlans", checkboxKey = DateBoardStore(defaults: defaults, allowLegacyVirtualRoots: true).key(checkboxRoot)
let originalPlans = defaults.dictionary(forKey: planKey)!
var corruptPlans = originalPlans
let corruptCheckbox = Data("invalid plan bytes".utf8)
corruptPlans[checkboxKey] = corruptCheckbox; defaults.set(corruptPlans, forKey: planKey)
try check(!checkboxModel.setCompleted(true, id: checkboxTask.id) && checkboxModel.error != nil &&
          checkboxModel.dayTasks.first?.completed == false &&
          defaults.dictionary(forKey: planKey)?[checkboxKey] as? Data == corruptCheckbox,
          "Failed checkbox write preserves last confirmed model state and corrupt stored bytes")
defaults.set(originalPlans, forKey: planKey)
let app = NotesApp()
app.root = root
app.showDayPlan()
try check(application.windows.contains { $0.isVisible && $0.title == "План на день · SimpleNotes" }, "opens through the app entry point")
try check(String(contentsOf: file, encoding: .utf8) == "# Не менять", "test note not modified")
let crowded = temporary.appendingPathComponent("Crowded")
try manager.createDirectory(at: crowded, withIntermediateDirectories: true)
let longTitle = String(repeating: "Очень длинная запись для проверки переноса. ", count: 50)
let many = (0..<120).map { index in
  DayPlanTask(day: today, text: index == 0 ? longTitle : "Проверочное дело \(index)",
              time: index % 2 == 0 ? String(format: "%02d:%02d", index / 60, index % 60) : "")
}
try store.save(many, library: crowded)
try check(store.load(crowded).count == 120 && store.load(crowded).first?.text == longTitle,
          "120 mixed tasks and long title survive storage")
app.root = crowded
app.showDayPlan()
if let window = application.windows.first(where: { $0.isVisible && $0.title == "План на день · SimpleNotes" }),
   let content = window.contentView {
  window.setContentSize(NSSize(width: 450, height: 390))
  content.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.2))
  func findScroll(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap(findScroll).first
  }
  if let scroll = findScroll(content), let document = scroll.documentView {
    try check(document.bounds.height > scroll.contentView.bounds.height * 2, "native document extends beyond the viewport")
    let bottom = document.isFlipped ? document.bounds.maxY - scroll.contentView.bounds.height : document.bounds.minY
    let before = scroll.contentView.bounds.origin.y
    let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - scroll.contentView.bounds.height
    let destination = abs(before - bottom) >= 1 ? bottom : top
    scroll.contentView.scroll(to: NSPoint(x: 0, y: destination))
    scroll.reflectScrolledClipView(scroll.contentView)
    try check(abs(scroll.contentView.bounds.origin.y - before) >= 1, "native viewport scrolls across crowded plan")
  } else {
    try check(false, "crowded plan exposes a native scroll view")
  }
} else {
  try check(false, "crowded plan opens through the native window")
}
// Measure exactly the same SwiftUI label used inside the real Plan window.
func renderedLabelHeight(_ text: String, time: String = "", fontSize: Double = 26, width: CGFloat) -> CGFloat {
  let task = DayPlanTask(day: today, text: text, time: time, fontSize: fontSize)
  let host = NSHostingView(rootView: DayPlanTaskLabel(task: task).frame(width: width))
  host.layoutSubtreeIfNeeded()
  return host.fittingSize.height
}
let single = renderedLabelHeight("Короткое дело", width: 300)
try check(abs(renderedLabelHeight("Короткое дело", time: "09:10", width: 300) - single) < 1,
          "placeholder and clock keep the same first-row height")
let normalWrap = renderedLabelHeight(longTitle, width: 300)
let narrowWrap = renderedLabelHeight(longTitle, width: 220)
try check(normalWrap > single * 5 && narrowWrap > normalWrap, "long task wraps more in a narrow column")
let oneLongWord = renderedLabelHeight(String(repeating: "д", count: 160), width: 220)
try check(oneLongWord > single * 2, "one unbroken word fits by wrapping without pushing out the pencil")
// Real SwiftUI task rows at standalone minimum and narrow dock widths.
let geometry = temporary.appendingPathComponent("RowGeometry")
try manager.createDirectory(at: geometry, withIntermediateDirectories: true)
let geometryTasks = [
  DayPlanTask(day: today, text: "Короткое", time: "07:00"),
  DayPlanTask(day: today, text: "Проверка длинной строки, которая должна переноситься, не вытесняя кнопки справа", time: "08:00"),
  DayPlanTask(day: today, text: "Без времени"),
  DayPlanTask(day: today, text: "Другой текст без времени, длинный и требующий нескольких строк")
]
try store.save(geometryTasks, library: geometry)
app.root = geometry
let geometryController = app.dateBoardController!.sharedDayPlanController()
app.dateBoardController!.presentDayPlan(day: today)
let geometryWindow = geometryController.window!
geometryWindow.setContentSize(NSSize(width: 450, height: 390))
RunLoop.main.run(until: Date().addingTimeInterval(0.25))
let geometryView = geometryWindow.contentView!
try check(abs(geometryView.bounds.width - 450) < 1, "standalone task rows at minimum window width")
let dockWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 390),
  styleMask: [.titled, .closable], backing: .buffered, defer: false)
let dock = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 390))
dockWindow.contentView!.addSubview(dock)
dock.translatesAutoresizingMaskIntoConstraints = false
NSLayoutConstraint.activate([
  dock.leadingAnchor.constraint(equalTo: dockWindow.contentView!.leadingAnchor),
  dock.topAnchor.constraint(equalTo: dockWindow.contentView!.topAnchor),
  dock.widthAnchor.constraint(equalToConstant: 280),
  dock.heightAnchor.constraint(equalToConstant: 390)
])
try check(geometryController.host(in: dock), "actual day plan host moves to narrow dock")
dockWindow.orderFront(nil)
dockWindow.contentView!.layoutSubtreeIfNeeded()
geometryController.setHostedActive(true)
RunLoop.main.run(until: Date().addingTimeInterval(0.25))
NSLog("DayPlan geometry: dock=\(dock.bounds), host=\(geometryView.bounds), parent=\(geometryView.superview === dock)")
try check(abs(dock.bounds.width - 280) < 1 && abs(geometryView.bounds.width - 280) < 1 && geometryView.superview === dock,
  "same native SwiftUI task rows fit 280pt dock")
geometryController.setHostedActive(false)
try check(geometryController.restoreStandalone(), "narrow dock returns to standalone")
dockWindow.orderOut(nil)
print("PASS: \(passed) Day Plan checks")
