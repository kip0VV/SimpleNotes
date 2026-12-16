import Cocoa

setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.date-board-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let fixture = manager.temporaryDirectory.appendingPathComponent("SimpleNotes-DateBoard-" + UUID().uuidString).appendingPathComponent("Мои заметки")
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
  guard value() else { print("FAIL \(line): \(message)"); exit(1) }
  checks += 1
}
func spin(_ duration: TimeInterval = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
let store = DateBoardStore(defaults: defaults)
let other = fixture.appendingPathComponent("other")
let today = DateBoardCard.day(Date())
let first = DateBoardCard(day: today, text: "Обсудить новый макет\nВыбрать размер окна", notePath: "Макет.md", x: 18, y: 18)
try "# Макет\n\nБелое полотно для важных дат".write(to: fixture.appendingPathComponent("Макет.md"), atomically: true, encoding: .utf8)
try store.save([first], library: fixture)
check(try! store.load(fixture) == [first], "Store round trip")
check(try! store.load(other).isEmpty, "Libraries isolated")
try store.remap(from: "Макет.md", to: "Идеи/Макет.md", library: fixture)
check(try! store.load(fixture).first?.notePath == "Идеи/Макет.md", "Rename link")
try store.save([first], library: fixture)
check(DateBoardStore.noteURL(path: "../private.md", library: fixture) == nil, "Traversal rejected")
check(DateBoardStore.noteURL(path: "/tmp/private.md", library: fixture) == nil, "Absolute link rejected")
check(DateBoardStore.noteURL(path: "file.app", library: fixture) == nil, "Non-note rejected")
let corruptKey = store.key(other)
var data = defaults.dictionary(forKey: "dateBoards") as! [String: Data]
data[corruptKey] = Data("not JSON".utf8); defaults.set(data, forKey: "dateBoards")
do { _ = try store.load(other); check(false, "Corruption must throw") } catch { checks += 1 }
check((defaults.dictionary(forKey: "dateBoards") as! [String: Data])[corruptKey] == Data("not JSON".utf8), "Corrupt data retained")

let notes = NotesApp()
notes.defaults.set(fixture.path, forKey: "notesDirectory")
notes.defaults.set(true, forKey: "sidebarHidden")
notes.defaults.set("light", forKey: "appearance")
notes.pendingRegularWindow = true
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
spin(0.3)
let appWindowCount = application.windows.count
let actionCount = notes.notesActionsMenu!.numberOfItems
notes.menuWillOpen(notes.notesActionsMenu!)
notes.menuNeedsUpdate(notes.notesActionsMenu!)
check(notes.menuTracking && notes.notesActionsMenu!.numberOfItems == actionCount, "Opening Notes menu retains its actions")
check(notes.dateBoardController == nil && application.windows.count == appWindowCount, "Opening Notes menu creates no canvas or blank app window")
notes.menuDidClose(notes.notesActionsMenu!)
check(!notes.menuTracking, "Menu tracking ends")
notes.setMenuVisible(false)
check(notes.floatingWorkspace?.viewMenu.items.contains { $0.representedObject as? String == "board" } == true, "Canvas is always reachable from native View menu")
notes.setMenuVisible(true, animated: true)
check(!notes.sidebarView.isHidden && notes.mainTrailing.constant < 0, "Sidebar opens synchronously")
notes.setMenuVisible(false, animated: true)
check(notes.sidebarView.isHidden && notes.mainTrailing.constant == 0, "Sidebar closes synchronously")
notes.showDateBoard()
guard let board = notes.dateBoardController else { fatalError() }
board.window?.setContentSize(NSSize(width: 520, height: 480)); spin()
check(abs(board.window!.contentView!.bounds.width - 520) < 1, "Default widget fits 520 points")
check(board.cards == [first], "Integrated board loads data")
check(notes.shortcutMenuItems["dateBoard"] != nil && notes.shortcutMenuItems["noteToDateBoard"] != nil, "Menu entries available")
board.addCard(); spin()
check(board.editor != nil, "New record sheet")
board.editor?.text.string = "   "
board.editor?.saveEditor()
check(board.editor != nil && !(board.editor?.errorLabel.stringValue.isEmpty ?? true), "Empty record prevented")
board.editor?.text.string = "Забрать заказ"
board.editor?.saveEditor(); spin()
check(board.cards.count == 2, "Create record")
let second = board.cards.last!
board.edit(second); spin()
board.editor?.text.string = "Забрать заказ после 18:00"
board.editor?.saveEditor(); spin()
check(board.cards.last?.text == "Забрать заказ после 18:00", "Edit record")
board.delete(second.id)
check(board.cards.count == 1 && !board.undoDelete.isHidden, "Delete with recovery")
board.restoreDeleted()
check(board.cards.count == 2, "Restore deleted")
board.pin.state = .on; board.togglePin()
check(board.window?.level == .floating, "Pin is native floating level")
board.pin.state = .off; board.togglePin()
check(board.window?.level == .normal, "Unpin")
var moved = board.cards; moved[0].x = 63; moved[0].y = 81; moved[0].completed = true
try board.persist(moved); board.reloadLibrary()
check(board.cards[0].x == 63 && board.cards[0].completed, "Position and completion persisted")
if let cardView = board.canvas.subviews.first as? DateBoardCardView {
  cardView.handle.onMove?(NSPoint(x: 22, y: 17))
  cardView.handle.onFinish?()
  check(board.cards[0].x == 85 && board.cards[0].y == 98, "Drag handler persists updated position")
} else { check(false, "Missing card view") }
var prioritized = board.cards; prioritized[0].scale = 1.7
try board.persist(prioritized); board.reloadLibrary()
check(board.cards[0].displayScale == 1.7, "Priority size persists")
if let large = board.canvas.subviews.first as? DateBoardCardView {
  check(abs(large.frame.width - 214 * 1.7) < 0.1, "Priority scales the actual card")
  large.onResize?(0.75)
  check(board.cards[0].displayScale == 0.75, "Resize callback persists smaller priority")
}
if let free = board.canvas.subviews.first as? DateBoardCardView {
  free.onPriority?(3); board.reloadLibrary()
  check(board.cards[0].priority == 3, "Color priority survives reload")
  free.onGeometry?(NSRect(x: 85, y: 98, width: 170, height: 125))
  free.onFont?(24)
  board.reloadLibrary()
  check(board.cards[0].cardWidth == 170 && board.cards[0].cardHeight == 125, "Independent width and height persist")
  check(board.cards[0].textSize == 24, "Large font persists on small card")
  if let resized = board.canvas.subviews.first as? DateBoardCardView {
    check(resized.body.font?.pointSize == 24 && resized.bounds.size == resized.frame.size, "Card resize does not scale text")
    let edge = NSPoint(x: resized.bounds.width - 2, y: resized.bounds.midY)
    check(resized.hitTest(resized.convert(edge, to: resized.superview)) === resized, "Card side captures horizontal resize")
    check(resized.subviews.compactMap { $0 as? NSButton }.filter { $0.toolTip == "Действия карточки" }.count == 1, "Single actions button replaces footer controls")
  }
}
board.arrangeCards()
check(board.cards.map(\.x).max()! < 500, "Arrange fits current width")
board.openNote(first); spin()
check(notes.currentURL?.lastPathComponent == "Макет.md", "Card opens linked note")
notes.addCurrentNoteToDateBoard(); spin()
check(board.editor?.original.notePath == "Макет.md", "Editor can send current note to board")
board.editor?.saveEditor(); spin()
check(board.cards.count == 3 && board.cards.last?.notePath == "Макет.md", "Note link saved without duplicate Markdown")
check(try! String(contentsOf: fixture.appendingPathComponent("Макет.md"), encoding: .utf8) == "# Макет\n\nБелое полотно для важных дат", "Board leaves note contents intact")

func snapshot(_ view: NSView, name: String) throws {
  guard let output = ProcessInfo.processInfo.environment["DATE_BOARD_SNAPSHOTS"] else { return }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No bitmap") }
  view.cacheDisplay(in: view.bounds, to: rep)
  guard let png = rep.representation(using: .png, properties: [:]) else { fatalError() }
  try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
}
var preview = [first,
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 1, to: Date())!), text: "Записаться к стоматологу\nУточнить время приёма", x: 250, y: 18),
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 3, to: Date())!), text: "Ужин с друзьями\nВстречаемся в 19:00", x: 18, y: 224),
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 7, to: Date())!), text: "Отправить готовый проект", notePath: "Макет.md", x: 250, y: 224)]
try board.persist(preview)
board.window?.makeKeyAndOrderFront(nil); spin(0.2)
board.scroll.contentView.scroll(to: .zero); board.scroll.reflectScrolledClipView(board.scroll.contentView); spin()
try snapshot(board.window!.contentView!, name: "Виджет — 520.png")
board.window?.setContentSize(NSSize(width: 350, height: 480)); spin(); board.arrangeCards(); spin()
check(abs(board.window!.contentView!.bounds.width - 350) < 1, "Narrow widget actually fits 350 points")
try snapshot(board.window!.contentView!, name: "Виджет — 350.png")
board.window?.setContentSize(NSSize(width: 760, height: 500)); spin(); board.arrangeCards(); spin()
try snapshot(board.window!.contentView!, name: "Виджет — 760.png")
notes.defaults.set("dark", forKey: "appearance"); notes.applyTheme(); spin()
let neutral = GraphitePalette.canvas.usingColorSpace(.deviceRGB)!
let accent = ModernPalette.accent.usingColorSpace(.deviceRGB)!
check(ModernPalette.dark && abs(neutral.redComponent - neutral.greenComponent) < 0.001, "Dark canvas has no green tint")
check(accent.blueComponent > accent.greenComponent && accent.blueComponent > accent.redComponent, "Accent is blue")
notes.setMenuVisible(true); notes.window.setContentSize(NSSize(width: 1060, height: 680)); spin()
try snapshot(notes.window.contentView!, name: "Тёмная тема — редактор.png")
notes.presentNotesLibrary(); spin(0.2)
try snapshot(notes.libraryController!.window!.contentView!, name: "Тёмная тема — библиотека.png")
notes.defaults.set("light", forKey: "appearance"); notes.applyTheme(); spin()
try snapshot(notes.libraryController!.window!.contentView!, name: "SimpleNotes — библиотека.png")
board.window?.makeKeyAndOrderFront(nil); board.addCard(); spin()
board.editor?.text.string = "Подготовить материалы к встрече"
board.editor?.text.needsDisplay = true; spin(0.3)
try snapshot(board.editor!.window!.contentView!, name: "Добавить дату.png")
board.editor?.cancelEditor(); spin()

let before = try store.load(fixture)
notes.root = other
board.reloadLibrary()
check(board.cards.isEmpty, "Switch clears visible cards even on corrupt library")
do { try board.persist([]); check(false, "Corrupt library cannot be overwritten by UI") } catch { checks += 1 }
check(try! store.load(fixture) == before, "Other library untouched")
notes.root = fixture; board.reloadLibrary()
check(board.cards == before, "Original library restored")
board.close(); notes.libraryController?.close(); notes.window?.orderOut(nil)
print("PASS: \(checks) DateBoard checks (storage, isolation, CRUD, links, pin, arrangement, corruption, snapshots)")
