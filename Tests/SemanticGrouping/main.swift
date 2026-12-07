import Cocoa

setbuf(stdout, nil)
let application = NSApplication.shared
let manager = FileManager.default
let testDomain = "io.github.kip0vv.SimpleNotes.semantic-tests"
precondition(Bundle.main.bundleIdentifier == testDomain, "Tests must never use real app preferences")
UserDefaults.standard.removePersistentDomain(forName: testDomain)
defer { UserDefaults.standard.removePersistentDomain(forName: testDomain) }
let fixture = manager.temporaryDirectory.appendingPathComponent("SimpleNotes-semantic-" + UUID().uuidString).resolvingSymlinksInPath()
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defer { try? manager.removeItem(at: fixture) }
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
  if !condition() { print("FAIL line \(line): \(message)"); exit(1) }; checks += 1
}
func rejects(_ message: String, _ body: () throws -> Void) {
  do { try body(); print("FAIL: " + message); exit(1) } catch { checks += 1 }
}
func write(_ path: String, _ text: String, root: URL = fixture) throws {
  let url = root.appendingPathComponent(path)
  try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try text.write(to: url, atomically: true, encoding: .utf8)
}
func exists(_ path: String, root: URL = fixture) -> Bool { manager.fileExists(atPath: root.appendingPathComponent(path).path) }

let embedder = try SemanticEmbedder()
let reference = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [[String: Any]]
for row in reference {
  check(embedder.tokenizer.tokens(row["text"] as! String) == row["ids"] as! [Int], "Tokenizer parity with Hugging Face: \(row["text"]!)")
}
print("PASS tokenizer: Russian, Unicode normalization, emoji, special tokens, Chinese and Arabic")

// Real multilingual model: derivatives go into a pre-existing, generically named folder.
let derivative = "Производные\nПроизводная функции, правила дифференцирования, производная сложной функции."
let math = "Математический анализ\nВычисление производных функций. Правила дифференцирования и цепное правило."
let integral = "Интегралы\nНеопределённый интеграл. Первообразная функции и интегрирование по частям."
let groceries = "Продукты\nКупить в магазине молоко, хлеб, яйца и сыр."
let shopping = "Покупки\nСходить за продуктами: молоко, хлеб, яйца, сыр."
let swift = "Swift\nРазработка macOS приложения на Swift и AppKit. Обработка событий окна."
let programming = "Программирование\nКак создать окно приложения macOS с помощью AppKit на языке Swift."
try write("Группа 7/Производные.md", derivative)
try write("Группа 7/Пределы.md", math)
try write("Анализ.md", integral)
try write("Молоко.md", groceries)
try write("Покупки.txt", shopping)
try write("AppKit.md", swift)
try write("Разработка.markdown", programming)
try write("Не трогать.md", groceries)
try write("Одинокая.md", "Суп\nРецепт куриного супа с картофелем и морковью.")
try write("Пустая.md", "")
try manager.createDirectory(at: fixture.appendingPathComponent("Группа 12"), withIntermediateDirectories: false)
try manager.createDirectory(at: fixture.appendingPathComponent("Hidden.app"), withIntermediateDirectories: false)
try write("Hidden.app/Ignore.md", groceries)
try write(".hidden.md", groceries)
try manager.createSymbolicLink(at: fixture.appendingPathComponent("Ссылка.md"), withDestinationURL: fixture.appendingPathComponent("Молоко.md"))
let excluded: Set<String> = ["Не трогать.md"]
let snapshot = try SemanticLibrarySnapshot.read(root: fixture, exclusions: excluded)
check(!snapshot.documents.contains { $0.path.hasPrefix("Hidden.app") || $0.path == ".hidden.md" || $0.path == "Ссылка.md" }, "Ignore bundles, hidden files and symlinks")
let plan = try SemanticGrouping.plan(snapshot: snapshot, vector: { try embedder.vector(for: $0) })
print("Real model plan:", plan.moves)
check(plan.moves.count == 5, "Five eligible notes should move")
check(plan.moves.contains(SemanticMove(source: "Анализ.md", destination: "Группа 7/Анализ.md")), "Match existing folder by note content")
check(plan.newFolders == ["Группа 13", "Группа 14"], "Continue numbering after highest existing group")
let groceryMoves = plan.moves.filter { ["Молоко.md", "Покупки.txt"].contains($0.source) }
check(Set(groceryMoves.map { ($0.destination as NSString).deletingLastPathComponent }).count == 1, "Related groceries share a group")
check(!plan.moves.contains { $0.source == "Не трогать.md" || $0.source == "Одинокая.md" || $0.source == "Пустая.md" || $0.source.contains("/") }, "Protected, unrelated, empty and already filed notes stay put")
let originalContent = try Dictionary(uniqueKeysWithValues: snapshot.documents.map { ($0.path, try Data(contentsOf: fixture.appendingPathComponent($0.path))) })
print("PASS real model: existing folder, new groups, increasing names, exclusions and unrelated notes")

// Long notes: later chunks affect the result, rather than silently truncating at 128 tokens.
let longText = String(repeating: "Производная функции. ", count: 100) + String(repeating: "Путешествие к морю, отель и билеты. ", count: 100)
let longVector = try embedder.vector(for: longText)
check(longVector.count == 384 && longVector.allSatisfy { $0.isFinite }, "Long notes produce valid vectors")
let shortVector = try embedder.vector(for: "Производная функции.")
check(semanticSimilarity(longVector, shortVector) < 0.99, "Later note chunks contribute")
rejects("Cancelled embedding should throw") { _ = try embedder.vector(for: "Unique cancellation " + UUID().uuidString, cancelled: { true }) }
rejects("Cancelled plan should throw") { _ = try SemanticGrouping.plan(snapshot: snapshot, vector: { try embedder.vector(for: $0) }, cancelled: { true }) }
print("PASS long-note chunking and cancellation")

// Native integration: context menu checkmark, persistent state, folder moves and library isolation.
let notes = NotesApp()
notes.root = fixture
notes.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
let sidebar = NSView(frame: notes.window.contentView!.bounds)
sidebar.autoresizingMask = [.width, .height]
notes.window.contentView!.addSubview(sidebar)
notes.buildSidebar(sidebar)
notes.indexedRoot = fixture
var scanner = NoteIndexScanner(root: fixture, order: [:], cache: [:])
notes.allNotes = try scanner.scan()
notes.applySearch()
let item = NSMenuItem()
item.representedObject = ["path": "Не трогать.md"]
notes.contextToggleGroupingExclusion(item)
check(notes.groupingExclusions == excluded, "Context menu toggles protection on")
check(NotesApp().groupingExclusions == excluded, "Protection survives a new app instance")
notes.keyboardContextURL = fixture.appendingPathComponent("Не трогать.md")
let menu = NSMenu()
notes.menuNeedsUpdate(menu)
check(menu.items.first { $0.title == "Не группировать" }?.state == .on, "Context menu checkmark reflects flag")
notes.contextToggleGroupingExclusion(item)
check(notes.groupingExclusions.isEmpty, "Context menu toggles protection off")
notes.menuNeedsUpdate(menu)
check(menu.items.first { $0.title == "Не группировать" }?.state == .off, "Unmarked context menu")
notes.contextToggleGroupingExclusion(item)
notes.storeLibraryState(at: fixture)
let otherLibrary = fixture.appendingPathComponent("other-library")
notes.restoreLibraryState(at: otherLibrary)
check(notes.groupingExclusions.isEmpty, "Another library has its own exclusions")
notes.restoreLibraryState(at: fixture)
check(notes.groupingExclusions == excluded, "Restoring library restores exclusions")
try notes.moveEntry(fixture.appendingPathComponent("Не трогать.md"), to: fixture.appendingPathComponent("Переименована.md"))
check(notes.groupingExclusions == ["Переименована.md"], "Real rename remaps protection")
try notes.moveEntry(fixture.appendingPathComponent("Переименована.md"), to: fixture.appendingPathComponent("Не трогать.md"))
let nestedFlag = NSMenuItem()
nestedFlag.representedObject = ["path": "Группа 7/Производные.md"]
notes.contextToggleGroupingExclusion(nestedFlag)
try notes.moveEntry(fixture.appendingPathComponent("Группа 7"), to: fixture.appendingPathComponent("Переименованная папка"))
check(notes.groupingExclusions.contains("Переименованная папка/Производные.md"), "Folder rename preserves child protection")
try notes.moveEntry(fixture.appendingPathComponent("Переименованная папка"), to: fixture.appendingPathComponent("Группа 7"))
notes.contextToggleGroupingExclusion(nestedFlag)
check(notes.groupingExclusions == excluded, "Toggle after folder rename")
notes.keyboardContextURL = fixture.appendingPathComponent("Группа 7")
notes.menuNeedsUpdate(menu)
check(!menu.items.contains { $0.title == "Не группировать" }, "Folder context menu has no note-only flag")
notes.keyboardContextURL = nil
check(notes.groupingButton.target === notes && notes.groupingButton.action == #selector(NotesApp.groupNotesByMeaning), "Sidebar button connected")
notes.window.contentView!.layoutSubtreeIfNeeded()
notes.window.orderFront(nil)
RunLoop.current.run(until: Date().addingTimeInterval(0.15))
check(notes.groupingButton.frame.width > 200 && notes.groupingButton.frame.minY > 0, "Grouping button visible at sidebar width")
if let bitmap = sidebar.bitmapImageRepForCachingDisplay(in: sidebar.bounds) {
 sidebar.cacheDisplay(in: sidebar.bounds, to: bitmap)
 if let png = bitmap.representation(using: .png, properties: [:]) {
  try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("semantic-sidebar.png"))
 }
}
let preview = notes.makeSemanticGroupingPreview(plan)
check(preview.messageText == "Группировка по смыслу", "Preview title")
check(preview.buttons.map(\.title) == ["Разложить заметки", "Отмена"], "Preview offers apply and cancel")
let previewText = ((preview.accessoryView as? NSScrollView)?.documentView as? NSTextView)?.string ?? ""
check(previewText.contains("Группа 7 · существующая папка") && previewText.contains("Группа 13 · новая папка"), "Preview distinguishes existing and new folders")
check(!previewText.contains("Не трогать.md"), "Preview omits protected note")
check(!previewText.contains("→"), "Unchanged filenames are listed once without arrows")
notes.groupNotesByMeaning()
check(notes.groupingJob != nil, "Sidebar starts background grouping")
notes.groupNotesByMeaning()
let deadline = Date().addingTimeInterval(10)
while notes.groupingJob != nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
check(notes.groupingJob == nil && notes.groupingButton.isEnabled, "Cancel analysis restores sidebar button")
check(exists("Анализ.md") && !exists("Группа 13"), "Cancel analysis makes no changes")
print("PASS native sidebar, right-click menu, toggle persistence, rename, library switching, preview and cancel")

// Stale plans and changed flags are rejected before creating folders or moving files.
rejects("Changed exclusions must reject plan") {
 try SemanticGroupingTransaction.apply(plan, exclusions: []) { _, _ in }
}
try write("Анализ.md", "Изменённый текст")
rejects("Changed content must reject plan") {
 try SemanticGroupingTransaction.apply(plan, exclusions: excluded) { _, _ in }
}
try originalContent["Анализ.md"]!.write(to: fixture.appendingPathComponent("Анализ.md"))
check(!exists("Группа 13"), "No folders created for stale plan")
try manager.createDirectory(at: fixture.appendingPathComponent("Группа 13"), withIntermediateDirectories: false)
rejects("New destination collision must reject plan") {
 try SemanticGroupingTransaction.apply(plan, exclusions: excluded) { _, _ in }
}
try manager.removeItem(at: fixture.appendingPathComponent("Группа 13"))
print("PASS stale-content, changed-flags and destination-collision checks")

// Inject a failure after at least one move and verify complete filesystem rollback.
var mutations = 0
rejects("Injected failure must propagate") {
 try SemanticGroupingTransaction.apply(plan, exclusions: excluded) { _, _ in
  mutations += 1
  if mutations == 2 { throw SemanticError.message("Injected failure") }
 }
}
check(mutations >= 3, "Rollback invoked for completed moves")
for (path, data) in originalContent { check((try? Data(contentsOf: fixture.appendingPathComponent(path))) == data, "Rollback preserved \(path)") }
check(!exists("Группа 13") && !exists("Группа 14"), "Rollback removes only newly created empty folders")
print("PASS injected partial-failure rollback without note loss")

// Real application apply: byte-for-byte files, open note, history and preferences follow moves.
notes.currentURL = fixture.appendingPathComponent("Анализ.md")
notes.editor.string = integral
notes.defaults.set(["Анализ.md": "blue"], forKey: "itemColors")
notes.defaults.set(["Анализ.md"], forKey: "recentNotes")
notes.defaults.set(["Анализ.md": ["id": "test", "time": Date().addingTimeInterval(3600).timeIntervalSince1970, "repeat": ""]], forKey: "reminders")
let version = NoteVersion(title: "Анализ", body: integral)
try NoteVersionHistory(root: fixture).record(version, for: fixture.appendingPathComponent("Анализ.md"))
try notes.applySemanticGrouping(plan)
check(notes.currentURL == fixture.appendingPathComponent("Группа 7/Анализ.md"), "Open note follows move")
check(notes.itemColors["Группа 7/Анализ.md"] == "blue", "Color follows move")
check(notes.reminderRecords["Группа 7/Анализ.md"]?["id"] as? String == "test", "Reminder follows move")
check(notes.defaults.stringArray(forKey: "recentNotes") == ["Группа 7/Анализ.md"], "Recent note follows move")
let versions = try NoteVersionHistory(root: fixture).versions(for: fixture.appendingPathComponent("Группа 7/Анализ.md"))
check(versions == [version], "History follows move")
for move in plan.moves {
 check(!exists(move.source), "Source moved")
 check((try? Data(contentsOf: fixture.appendingPathComponent(move.destination))) == originalContent[move.source], "Exact note bytes preserved")
}
check(exists("Не трогать.md") && exists("Одинокая.md") && exists("Пустая.md"), "Skipped notes stay at root")
check(notes.groupingExclusions == excluded, "Protected note still protected")
let next = try SemanticGrouping.plan(snapshot: SemanticLibrarySnapshot.read(root: fixture, exclusions: excluded), vector: { try embedder.vector(for: $0) })
check(next.moves.isEmpty, "Repeat grouping is stable")
print("PASS actual apply: files, open editor, colors, reminders, recent notes, history and repeat stability")

// Filename collisions preserve both notes; closest nested folder wins.
let collision = fixture.appendingPathComponent("collision")
try manager.createDirectory(at: collision, withIntermediateDirectories: false)
try write("Тема/Одинаково.md", math, root: collision)
try write("Тема/Подтема/Образец.md", derivative, root: collision)
try write("Одинаково.md", math, root: collision)
let collisionPlan = try SemanticGrouping.plan(snapshot: SemanticLibrarySnapshot.read(root: collision, exclusions: []), vector: { try embedder.vector(for: $0) })
check(collisionPlan.moves.first?.destination == "Тема/Одинаково (2).md", "Duplicate filename gets unique suffix")
let collisionPreview = notes.makeSemanticGroupingPreview(collisionPlan)
let collisionPreviewText = ((collisionPreview.accessoryView as? NSScrollView)?.documentView as? NSTextView)?.string ?? ""
check(collisionPreviewText.contains("  • Одинаково.md → Одинаково (2).md"), "Renamed files retain an explicit old-to-new arrow")
try SemanticGroupingTransaction.apply(collisionPlan, exclusions: []) { _, _ in }
check(exists("Тема/Одинаково.md", root: collision) && exists("Тема/Одинаково (2).md", root: collision), "Both colliding files preserved")
try write("Новая.md", derivative, root: collision)
let nestedPlan = try SemanticGrouping.plan(snapshot: SemanticLibrarySnapshot.read(root: collision, exclusions: []), vector: { try embedder.vector(for: $0) })
check(nestedPlan.moves.first?.destination == "Тема/Подтема/Новая.md", "Closest nested folder selected")
print("PASS filename collisions and nested-folder matching")
notes.indexQueue.cancelAllOperations()
notes.window.orderOut(nil)
print("PASS \(checks) focused checks. No real user notes or app preferences were modified.")
