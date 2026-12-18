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

let store = DateDayPlanStore(defaults: defaults)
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
try check(store.load(secondary).isEmpty, "records do not leak across libraries")
try check(DayPlanTask.ordered(batch, day: today) == [breakfast, dinner, later], "sorts timed tasks before unscheduled")
try check(DayPlanTask.ordered(batch, day: tomorrow) == [different], "distinct day plans")
var invalid = breakfast
invalid.time = "25:00"
do { try store.save([invalid], library: root); fatalError("invalid input accepted") } catch { passed += 1 }
try check(store.load(root) == batch, "invalid input leaves saved entries unchanged")
let invalidJSON = Data("invalid".utf8)
let invalidKey = DateBoardStore(defaults: defaults).key(unreachable)
var all = defaults.dictionary(forKey: "simpleNotesDayPlans")!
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
let widgetStore = DateDayPlanStore(defaults: defaults, readCompletions: { library in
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
let app = NotesApp()
app.root = root
app.showDayPlan()
try check(application.windows.contains { $0.isVisible && $0.title == "План на день · SimpleNotes" }, "opens through the app entry point")
try check(String(contentsOf: file, encoding: .utf8) == "# Не менять", "test note not modified")
let crowded = temporary.appendingPathComponent("Crowded")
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
print("PASS: \(passed) Day Plan checks")
