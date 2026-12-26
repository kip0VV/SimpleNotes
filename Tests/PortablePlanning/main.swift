import Cocoa

let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.portable-planning-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let fm = FileManager.default
let temporary = fm.temporaryDirectory.appendingPathComponent("PortablePlanning-" + UUID().uuidString)
let original = temporary.appendingPathComponent("Original")
let moved = temporary.appendingPathComponent("Moved")
let copy = temporary.appendingPathComponent("Copy")
try fm.createDirectory(at: original, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? fm.removeItem(at: temporary) }
precondition(!WidgetBoardBridge.available, "Isolated test bundle must not access the real widget container")
var checks = 0
func check(_ value: @autoclosure () throws -> Bool, _ why: String, line: UInt = #line) throws {
  guard try value() else { fatalError("FAIL \(line): \(why)") }
  checks += 1
}
func rejects(_ why: String, _ action: () throws -> Void) {
  do { try action(); fatalError("FAIL: \(why)") } catch { checks += 1 }
}
struct FixtureDocument: Codable {
  let version: Int
  let revision: Int
  let cards: [DateBoardCard]
  let tasks: [DayPlanTask]
  let carry: [DayPlanCarryDecision]
}
func planningURL(_ root: URL) -> URL { root.appendingPathComponent(".simplenotes/planning.json") }
func document(_ root: URL) throws -> FixtureDocument { try JSONDecoder().decode(FixtureDocument.self, from: Data(contentsOf: planningURL(root))) }
let encoder = JSONEncoder()
let dateCard = DateBoardCard(id: "abcdef01-2345-4678-9abc-def012345678", day: "2026-12-25", text: "Карточка · перенос", notePath: "Папка/Заметка.md", x: 49, y: 121, completed: true, priority: 3, scale: 1.4, width: 325, height: 190, fontSize: 17, backgroundOpacity: 0.63)
let secondCard = DateBoardCard(day: "2026-12-26", text: "Вторая карточка", x: 12, y: 14, priority: 1)
let applied = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
let task = DayPlanTask(id: UUID(uuidString: "01234567-89AB-4CDE-8FAB-0123456789AB")!, day: "2026-12-25", text: "Дело · перенос", time: "07:43", completed: true, appliedWidgetCompletion: applied, appliedWidgetCarryDay: "2026-12-24", manuallyOrdered: true, fontSize: 22, textColor: .purple)
let otherTask = DayPlanTask(day: "2026-12-25", text: "Второе дело", time: "19:03", fontSize: 12, textColor: .green)
let carried = DayPlanCarryDecision(id: UUID(), fromDay: "2026-12-23", toDay: "2026-12-24", taskIDs: [task.id])
let dismissed = DayPlanCarryDecision(id: UUID(), fromDay: "2026-12-24", toDay: "2026-12-25", taskIDs: [])
let originalCards = [secondCard, dateCard]
let originalTasks = [otherTask, task]
let originalCarry = [carried, dismissed]
let keys = ["dateBoards", "simpleNotesDayPlans", "simpleNotesLocalDayPlanCarry"]
let rootKey = DateBoardStore(defaults: defaults).key(original)
let raw: [String: Data] = [keys[0]: try encoder.encode(originalCards), keys[1]: try encoder.encode(originalTasks), keys[2]: try encoder.encode(originalCarry)]
for (key, data) in raw { defaults.set([rootKey: data], forKey: key) }
let dates = DateBoardStore(defaults: defaults)
let plan = DateDayPlanStore(defaults: defaults)
try check(dates.load(original) == originalCards && plan.load(original) == originalTasks, "legacy read retains all fields and UUIDs")
try check(plan.previewTasks(original) == originalTasks && !fm.fileExists(atPath: original.appendingPathComponent(".simplenotes").path), "ordinary read/preview creates no portable folder")
for (key, data) in raw { try check(defaults.dictionary(forKey: key)?[rootKey] as? Data == data, "read leaves exact legacy bytes") }
let cardSource = AttachmentSource(kind: .dateCard, id: UUID(uuidString: dateCard.id)!)
try ensurePortablePlanningSource(cardSource, root: original, defaults: defaults)
let initial = try document(original)
try check(initial.version == 1 && initial.revision == 1, "first explicit attachment migrates one full v1 revision")
try check(initial.cards == originalCards && initial.tasks == originalTasks && initial.carry == originalCarry, "full document preserves every typed field, UUID, order and carry decision")
let migratedTask = initial.tasks[1], migratedCard = initial.cards[1]
print("Before/after tasks: \(originalTasks.count)/\(initial.tasks.count); representative UUID \(task.id) / \(migratedTask.id), day \(task.day)/\(migratedTask.day), time \(task.time)/\(migratedTask.time), completed \(task.completed)/\(migratedTask.completed), order \(String(describing: task.manuallyOrdered))/\(String(describing: migratedTask.manuallyOrdered)), font \(task.fontSize)/\(migratedTask.fontSize), color \(String(describing: task.textColor))/\(String(describing: migratedTask.textColor))")
print("Before/after cards: \(originalCards.count)/\(initial.cards.count); representative UUID \(dateCard.id)/\(migratedCard.id), priority \(String(describing: dateCard.priority))/\(String(describing: migratedCard.priority)), coordinates (\(dateCard.x),\(dateCard.y))/(\(migratedCard.x),\(migratedCard.y)), size \(dateCard.cardWidth)x\(dateCard.cardHeight)/\(migratedCard.cardWidth)x\(migratedCard.cardHeight), font \(dateCard.textSize)/\(migratedCard.textSize), opacity \(String(describing: dateCard.backgroundOpacity))/\(String(describing: migratedCard.backgroundOpacity))")
let backup = original.appendingPathComponent(".simplenotes/planning-legacy-backup.plist")
let savedBackup = try PropertyListSerialization.propertyList(from: Data(contentsOf: backup), options: [], format: nil) as! [String: Data]
try check(savedBackup == raw, "backup retains exact legacy bytes for all three arrays")
print("Backup: exact equality for all three original Data values; carry \(originalCarry.count)/\(initial.carry.count), revision \(initial.revision)")
let bytesAtMigration = try Data(contentsOf: planningURL(original))
try ensurePortablePlanningSource(.init(kind: .dayTask, id: task.id), root: original, defaults: defaults)
try check(Data(contentsOf: planningURL(original)) == bytesAtMigration, "repeated migration idempotent and revision unchanged")
let cardA = DateBoardStore(defaults: defaults), cardB = DateBoardStore(defaults: defaults)
var editA = try cardA.load(original), editB = try cardB.load(original)
editA[0].text = "First writer"; editB[0].text = "Stale writer"
try cardA.save(editA, library: original)
let afterCard = try document(original)
rejects("stale date card writer must conflict") { try cardB.save(editB, library: original) }
try check(document(original).cards == editA && document(original).tasks == originalTasks && document(original).revision == afterCard.revision, "stale card CAS leaves newer section and tasks intact")
let planA = DateDayPlanStore(defaults: defaults), planB = DateDayPlanStore(defaults: defaults)
var taskA = try planA.load(original), taskB = try planB.load(original)
taskA[0].text = "First task writer"; taskB[1].text = "Stale task writer"
_ = try planA.save(taskA, library: original)
let afterTask = try document(original)
rejects("stale task writer must conflict") { _ = try planB.save(taskB, library: original) }
try check(document(original).tasks == taskA && document(original).cards == editA && document(original).revision == afterTask.revision, "stale task CAS leaves newer section and cards intact")
let crossA = DateBoardStore(defaults: defaults), crossB = DateDayPlanStore(defaults: defaults)
var crossCards = try crossA.load(original), crossTasks = try crossB.load(original)
crossCards[0].x += 7; crossTasks[0].time = "20:01"
try crossA.save(crossCards, library: original)
_ = try crossB.save(crossTasks, library: original)
try check(document(original).cards == crossCards && document(original).tasks == crossTasks, "independent sections do not conflict or erase one another")
let originalBytes = try Data(contentsOf: planningURL(original))
try fm.copyItem(at: original, to: copy)
let copyStore = DateBoardStore(defaults: defaults)
var copyCards = try copyStore.load(copy)
try check(copyCards == crossCards && DateDayPlanStore(defaults: defaults).load(copy) == crossTasks, "copy carries graph sources with unchanged UUIDs and fields")
copyCards[0].text = "Independent copy"
try copyStore.save(copyCards, library: copy)
try check(Data(contentsOf: planningURL(original)) == originalBytes && document(copy).cards == copyCards, "copy edit never mutates original")
try fm.moveItem(at: original, to: moved)
try check(DateBoardStore(defaults: defaults).load(moved) == crossCards && DateDayPlanStore(defaults: defaults).load(moved) == crossTasks, "moved library restores independent task and card data without original defaults")
rejects("missing former root may not read stale legacy cards") { _ = try DateBoardStore(defaults: defaults).load(original) }
rejects("missing former root may not write legacy cards") { try DateBoardStore(defaults: defaults).save(originalCards, library: original) }
rejects("missing former root may not read stale legacy tasks") { _ = try DateDayPlanStore(defaults: defaults).load(original) }
rejects("missing former root may not write legacy tasks") { _ = try DateDayPlanStore(defaults: defaults).save(originalTasks, library: original) }
rejects("missing former root may not return stale preview") { _ = try DateDayPlanStore(defaults: defaults).previewTasks(original) }
let snapshot = try DateDayPlanStore(defaults: defaults).widgetSnapshot(moved)
try check(snapshot.libraryKey == WidgetBoardBridge.libraryKey(moved) && snapshot.carryDecisions == originalCarry, "moved widget snapshot uses new key and confirmed carry metadata")
for (key, data) in raw { try check(defaults.dictionary(forKey: key)?[rootKey] as? Data == data && defaults.dictionary(forKey: key)?[DateBoardStore(defaults: defaults).key(moved)] == nil, "portable writes never mutate or mirror legacy defaults") }
let corrupt = Data("invalid portable JSON".utf8)
try corrupt.write(to: planningURL(copy), options: .atomic)
let copyKey = DateBoardStore(defaults: defaults).key(copy)
var legacyCards = defaults.dictionary(forKey: keys[0]) ?? [:]
legacyCards[copyKey] = raw[keys[0]]!; defaults.set(legacyCards, forKey: keys[0])
rejects("malformed portable must not use legacy fallback") { _ = try DateBoardStore(defaults: defaults).load(copy) }
rejects("malformed portable must not be overwritten") { try DateBoardStore(defaults: defaults).save(copyCards, library: copy) }
try check(Data(contentsOf: planningURL(copy)) == corrupt && Data(contentsOf: planningURL(moved)) == originalBytes, "malformed file and separate moved library unchanged")
print("No-change proof: repeated migration bytes unchanged; stale writes rejected; moved library bytes unchanged after independent copy/corrupt-write attempt; original defaults exactly unchanged and no moved-root defaults populated.")
print("PASS portable planning: \(checks) checks; exact legacy backup, explicit full migration, revision, same-section CAS, cross-section merge, independent copy and move, strict corruption, widget snapshot")
