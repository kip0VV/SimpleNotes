import Cocoa
setbuf(stdout, nil)
let _ = NSApplication.shared
let suite = "CanvasTableRevision-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defaults.set("dark", forKey: "freeCanvas.background")
defer { defaults.removePersistentDomain(forName: suite) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
  guard value() else { fatalError("FAIL \(line): \(message)") }
  checks += 1
  print("PASS: " + message)
}
func spin() { RunLoop.current.run(until: Date().addingTimeInterval(0.08)) }
func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
func click(_ id: String, _ view: NSView) {
  let button = views(view).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == id }
  check(button != nil && button!.isEnabled, "actual control \(id)")
  button!.performClick(nil); spin()
}
func menu(_ title: String, prefix: Bool = false) {
  let buttons = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views).compactMap { $0 as? NSButton }
  let matches = buttons.filter { String(describing: type(of: $0)) == "DropdownRow" &&
    (prefix ? ($0.accessibilityLabel() ?? "").hasPrefix(title) : $0.accessibilityLabel() == title) }
  check(matches.count == 1 && matches[0].isEnabled, "actual reachable menu \(title)")
  matches[0].performClick(nil); spin()
}
func snapshot(_ view: NSView, _ filename: String) throws {
  guard let directory = ProcessInfo.processInfo.environment["CANVAS_TABLE_SNAPSHOTS"] else { return }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
  view.cacheDisplay(in: view.bounds, to: bitmap)
  try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(filename))
}

var model = FreeCanvasTable(rows: 3, columns: 3)
model.setText("retain", at: 4); model.setText("remove", at: 8)
check(model.wouldDiscard(rows: 2, columns: 2), "nonempty shrinking requires confirmation")
let smaller = model.resizing(rows: 2, columns: 2)
check(smaller.cells == ["", "", "", "retain"], "overlapping cell contents stay in the same row and column")
check(model.resizing(rows: 4, columns: 4).cells[5] == "retain", "growing preserves row and column locations")
let invalid = Data("{\"rows\":31,\"columns\":3,\"cells\":[]}".utf8)
check((try? JSONDecoder().decode(FreeCanvasTable.self, from: invalid)) == nil, "invalid dimensions rejected")
let legacy = FreeCanvasObject(kind: .shape, points: [CGPoint(x: 45, y: 80), CGPoint(x: 85, y: 115)], shape: .rectangle)
let initial = FreeCanvasDocument(version: 1, objects: [legacy])
check(try! JSONDecoder().decode(FreeCanvasDocument.self, from: JSONEncoder().encode(initial)) == initial, "legacy canvas JSON round-trip")

let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 900, height: 650), styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.appearance = NSAppearance(named: .darkAqua)
window.title = "Synthetic Canvas Table"
var changes: [FreeCanvasDocument] = []
var viewport = FreeCanvasViewport(offset: CGPoint(x: 30, y: 24), zoom: 2.63)
let board = FreeCanvasView(document: initial, viewport: viewport, defaults: defaults,
  onChange: { changes.append($0) }, onViewport: { viewport = $0 })
board.allowsReturnToNote = false
window.contentView = board
window.makeKeyAndOrderFront(nil); board.layoutSubtreeIfNeeded(); spin()
let surface = board.subviews.first!
func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * viewport.zoom + viewport.offset.x, y: p.y * viewport.zoom + viewport.offset.y) }
func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) {
  let event = NSEvent.mouseEvent(with: type, location: surface.convert(p, to: nil), modifierFlags: [],
    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
  if type == .leftMouseDown { surface.mouseDown(with: event) }
  else if type == .leftMouseDragged { surface.mouseDragged(with: event) }
  else { surface.mouseUp(with: event) }
}
func table() -> FreeCanvasObject { board.documentSnapshot.objects.first { $0.kind == .table }! }
func select(_ point: CGPoint) { mouse(.leftMouseDown, screen(point)); mouse(.leftMouseUp, screen(point)) }
func popover() -> NSView {
  let matches = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).filter {
    views($0).contains { $0.identifier?.rawValue == "canvasApplyTable" }
  }
  check(matches.count == 1, "native table configuration reached")
  return matches[0]
}
func configure(_ r: Int, _ c: Int) throws {
  let panel = popover()
  let rows = views(panel).compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "canvasTableRows" }!
  let columns = views(panel).compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "canvasTableColumns" }!
  rows.integerValue = r; columns.integerValue = c
  if r == 2 && c == 3 { try snapshot(panel, "table-config.png") }
  click("canvasApplyTable", panel)
}
click("canvasMoreTools", board)
try snapshot(NSApp.windows.first { $0.identifier?.rawValue == "modernDropdownPanel" && $0.isVisible }!.contentView!, "table-menu.png")
menu("Таблица…")
try configure(2, 3)
check(board.documentSnapshot.version == 3 && table().table?.rows == 2 && table().table?.columns == 3, "menu inserts table and upgrades schema only then")
check(board.documentSnapshot.objects.first == legacy, "legacy shape unchanged")
let inserted = table()
let cell = inserted.table!.cellFrame(1, in: inserted.frame)
mouse(.leftMouseDown, screen(CGPoint(x: cell.midX, y: cell.midY)), clicks: 2)
mouse(.leftMouseUp, screen(CGPoint(x: cell.midX, y: cell.midY)), clicks: 2)
let editor = surface.subviews.compactMap { $0 as? NSTextView }.first!
editor.insertText("Пример", replacementRange: editor.selectedRange()); spin()
check(editor.frame.width > 40 && editor.accessibilityLabel() == "Ячейка таблицы", "native editor confined to cell")
board.finishEditing()
check(table().table?.cells[1] == "Пример", "actual typed text saved in cell")
let edited = table()
surface.undoManager?.undo()
check(table().table?.cells[1] == "", "cell edit undo")
surface.undoManager?.redo()
check(table() == edited, "cell edit redo")
select(CGPoint(x: edited.frame.midX, y: edited.frame.midY))
let end = screen(CGPoint(x: edited.frame.maxX, y: edited.frame.maxY))
let handle = CGPoint(x: end.x + 4, y: end.y + 4)
let grown = CGPoint(x: handle.x + 120, y: handle.y + 55)
mouse(.leftMouseDown, handle); mouse(.leftMouseDragged, grown); mouse(.leftMouseUp, grown)
let enlarged = table()
check(abs(enlarged.frame.width - edited.frame.width - 120 / 2.63) < 0.1 &&
      abs(enlarged.frame.height - edited.frame.height - 55 / 2.63) < 0.1, "nonuniform corner resize at 263 percent")
check(enlarged.table == edited.table && enlarged.frame.origin == edited.frame.origin, "resize retains contents/origin")
try snapshot(board, "table-resized-dark.png")
surface.undoManager?.undo(); check(table() == edited, "resize undo")
surface.undoManager?.redo(); check(table() == enlarged, "resize redo")
click("canvasMoreTools", board); menu("Настроить таблицу…")
try configure(4, 4)
let expanded = table()
check(expanded.table?.rows == 4 && expanded.table?.columns == 4 && expanded.table?.cells[1] == "Пример", "selected table configuration expands")
click("canvasMoreTools", board); menu("Настроить таблицу…")
try configure(2, 3)
check(table().table?.rows == 2 && table().table?.columns == 3 && table().table?.cells[1] == "Пример", "empty shrinking preserves contents")
surface.undoManager?.undo(); check(table() == expanded, "shrink undo restores dimensions and content")
surface.undoManager?.redo(); check(table().table?.rows == 2, "shrink redo")
let beforeDestructive = table()
func actOnShrinkAlert(_ response: NSApplication.ModalResponse) {
  let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
    if NSApp.modalWindow != nil { NSApp.stopModal(withCode: response); timer.invalidate() }
  }
  RunLoop.current.add(timer, forMode: .modalPanel)
}
click("canvasMoreTools", board); menu("Настроить таблицу…")
actOnShrinkAlert(.alertFirstButtonReturn)
try configure(2, 1)
check(table() == beforeDestructive, "cancel destructive shrink preserves every cell")
click("canvasMoreTools", board); menu("Настроить таблицу…")
actOnShrinkAlert(.alertSecondButtonReturn)
try configure(2, 1)
check(table().table?.columns == 1 && !table().table!.cells.contains("Пример"), "destructive shrink only after explicit confirmation")
surface.undoManager?.undo()
check(table() == beforeDestructive, "destructive shrink undo recovers removed content")
select(CGPoint(x: beforeDestructive.frame.midX, y: beforeDestructive.frame.midY))
let clipboard = NSPasteboard(name: .init("canvas-table-synthetic-" + UUID().uuidString))
check(board.copySelection(to: clipboard), "native table clipboard")
check(clipboard.string(forType: .string)?.contains("Пример") == true, "external clipboard text available")
check(board.pasteContents(from: clipboard), "paste table")
let copied = board.documentSnapshot.objects.filter { $0.kind == .table }
check(copied.count == 2 && copied[0].id != copied[1].id && copied[0].table == copied[1].table, "clipboard duplicates data independently")
surface.undoManager?.undo(); check(board.documentSnapshot.objects.filter { $0.kind == .table }.count == 1, "paste undo")
let beforeMove = table()
click("select", board)
select(CGPoint(x: beforeMove.frame.midX, y: beforeMove.frame.midY))
let center = screen(CGPoint(x: beforeMove.frame.midX, y: beforeMove.frame.midY))
mouse(.leftMouseDown, center); mouse(.leftMouseDragged, CGPoint(x: center.x + 26.3, y: center.y + 52.6))
mouse(.leftMouseUp, CGPoint(x: center.x + 26.3, y: center.y + 52.6))
check(abs(table().frame.minX - beforeMove.frame.minX - 10) < 0.1 &&
      abs(table().frame.minY - beforeMove.frame.minY - 20) < 0.1, "table moves as an object")
surface.undoManager?.undo()
check(table() == beforeMove, "move undo")
click("canvasMoreTools", board); menu("Замок")
select(CGPoint(x: beforeMove.frame.midX, y: beforeMove.frame.midY))
check(board.applyLockSelection() && table().isLocked, "table locks through existing native tool")
click("select", board)
mouse(.leftMouseDown, center, clicks: 2); mouse(.leftMouseUp, center, clicks: 2)
check(surface.subviews.compactMap { $0 as? NSTextView }.isEmpty, "locked table cannot be edited")
surface.undoManager?.undo(); check(table() == beforeMove, "lock undo")
click("lasso", board)
let corners = [CGPoint(x: center.x - 12, y: center.y - 12), CGPoint(x: center.x + 12, y: center.y - 12),
               CGPoint(x: center.x + 12, y: center.y + 12), CGPoint(x: center.x - 12, y: center.y + 12)]
mouse(.leftMouseDown, corners[0])
for point in corners.dropFirst() { mouse(.leftMouseDragged, point) }
mouse(.leftMouseUp, corners[0])
check(board.copySelection(to: clipboard), "lasso selects table as an object")
click("eraser", board)
mouse(.leftMouseDown, center); mouse(.leftMouseDragged, CGPoint(x: center.x + 12, y: center.y)); mouse(.leftMouseUp, center)
check(table() == beforeMove, "point eraser never destroys table cells")
click("select", board)
select(CGPoint(x: beforeMove.frame.midX, y: beforeMove.frame.midY))
click("canvasMoreTools", board); menu("Настроить таблицу…")
try configure(30, 30)
check(table().frame.width >= 30 * FreeCanvasTable.minimumCellWidth &&
      table().frame.height >= 30 * FreeCanvasTable.minimumCellHeight, "large grid retains usable world-space cell size")
surface.undoManager?.undo(); check(table() == beforeMove, "large dimension edit undo")
select(CGPoint(x: beforeMove.frame.midX, y: beforeMove.frame.midY))
click("canvasPenOptions", board)
let blue = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views).compactMap { $0 as? NSButton }
  .filter { $0.accessibilityLabel() == "Синий" }
check(blue.count == 1, "actual palette swatch for selected table")
blue[0].performClick(nil); spin()
let colored = table()
check(colored.rgba != beforeMove.rgba && colored.rgba == FreeCanvasInk.remembered(defaults), "selected table grid and remembered color updated")
// Add a new table after clearing the selection; the color must follow the last choice.
let blank = CGPoint(x: surface.bounds.maxX - 20, y: 20)
mouse(.leftMouseDown, blank); mouse(.leftMouseUp, blank)
click("canvasMoreTools", board); menu("Таблица…")
try configure(2, 2)
let colorTables = board.documentSnapshot.objects.filter { $0.kind == .table }
check(colorTables.count == 2 && colorTables.last?.rgba == colored.rgba, "new table uses remembered grid color")
surface.undoManager?.undo(); check(table() == colored, "new table color and insertion undo safely")
let storeFolder = FileManager.default.temporaryDirectory.appendingPathComponent("table-store-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at: storeFolder) }
let store = FreeCanvasStore(root: storeFolder)
let storedID = UUID()
try store.save(board.documentSnapshot, id: storedID)
check(try! store.load(storedID, requirePersisted: true) == board.documentSnapshot, "version 3 persisted and reopened")
defaults.set("light", forKey: "freeCanvas.background")
NotificationCenter.default.post(name: FreeCanvasAppearance.notification, object: nil)
spin()
try snapshot(board, "table-light.png")
select(CGPoint(x: colored.frame.midX, y: colored.frame.midY))
click("canvasMoreTools", board)
try snapshot(NSApp.windows.first { $0.identifier?.rawValue == "modernDropdownPanel" && $0.isVisible }!.contentView!, "table-menu-light.png")
menu("Настроить таблицу…")
try snapshot(popover(), "table-config-light.png")
board.prepareForNavigation(); window.orderOut(nil)
// Actual isolated canvas with the same persisted table, without the unrelated
// shape used in the regression fixture obscuring the visual comparison.
defaults.set("dark", forKey: "freeCanvas.background")
let cleanWindow = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 900, height: 650), styleMask: [.titled, .closable], backing: .buffered, defer: false)
cleanWindow.isReleasedWhenClosed = false
cleanWindow.appearance = NSAppearance(named: .darkAqua)
let clean = FreeCanvasView(document: FreeCanvasDocument(version: 3, objects: [colored]), viewport: viewport,
  defaults: defaults, onChange: { _ in }, onViewport: { _ in })
clean.allowsReturnToNote = false; cleanWindow.contentView = clean; cleanWindow.orderFront(nil); spin()
clean.layoutSubtreeIfNeeded()
let cleanSurface = clean.subviews.first!
let centerPoint = screen(CGPoint(x: colored.frame.midX, y: colored.frame.midY))
for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
  let event = NSEvent.mouseEvent(with: type, location: cleanSurface.convert(centerPoint, to: nil), modifierFlags: [],
    timestamp: 0, windowNumber: cleanWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  if type == .leftMouseDown { cleanSurface.mouseDown(with: event) } else { cleanSurface.mouseUp(with: event) }
}
try snapshot(clean, "table-clean-dark.png")
defaults.set("light", forKey: "freeCanvas.background")
NotificationCenter.default.post(name: FreeCanvasAppearance.notification, object: nil); spin()
try snapshot(clean, "table-clean-light.png")
clean.prepareForNavigation(); cleanWindow.orderOut(nil)
print("PASS CanvasTableRevision: \(checks) assertions")
