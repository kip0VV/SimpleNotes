import Cocoa
setbuf(stdout, nil)
let _ = NSApplication.shared
let suite = "CanvasTextRevision-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defaults.set("dark", forKey: "freeCanvas.background")
defer { defaults.removePersistentDomain(forName: suite) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
  guard value() else { fatalError("FAIL \(line): \(message)") }
  checks += 1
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
  guard let directory = ProcessInfo.processInfo.environment["CANVAS_TEXT_SNAPSHOTS"] else { return }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
  view.cacheDisplay(in: view.bounds, to: bitmap)
  try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(filename))
}

// Decode a real old-style (no optional textStyle) model without rewriting it.
let legacy = FreeCanvasObject(kind: .text, frame: CGRect(x: 70, y: 54, width: 240, height: 34), text: "Идея", width: 16)
let data = try JSONEncoder().encode(legacy)
let decoded = try JSONDecoder().decode(FreeCanvasObject.self, from: data)
check(decoded == legacy && decoded.textStyle == nil, "older JSON remains readable")
check(FreeCanvasTextLayout.bounds(legacy).width < 60 && FreeCanvasTextLayout.bounds(legacy).height < 40,
      "short text no longer carries a fixed 240pt rectangle")
check(FreeCanvasTextLayout.color(legacy, defaults: defaults) == .white, "older text remains theme-adaptive")
var long = legacy; long.text = "Идея\nДлинный заголовок второй строки"
check(FreeCanvasTextLayout.bounds(long).height > FreeCanvasTextLayout.bounds(legacy).height &&
      FreeCanvasTextLayout.bounds(long).width > FreeCanvasTextLayout.bounds(legacy).width, "explicit line breaks and longer text grow bounds")

let shape = FreeCanvasObject(kind: .shape, points: [CGPoint(x: 30, y: 110), CGPoint(x: 95, y: 145)], shape: .rectangle)
let locked = FreeCanvasObject(kind: .text, frame: CGRect(x: 160, y: 120, width: 240, height: 34), text: "Замок", width: 16, locked: true)
let initial = FreeCanvasDocument(objects: [legacy, shape, locked])
let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 900, height: 650), styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.appearance = NSAppearance(named: .darkAqua)
window.title = "Synthetic CanvasTextRevision"
var changes: [FreeCanvasDocument] = []
var viewport = FreeCanvasViewport(offset: CGPoint(x: 30, y: 24), zoom: 2.63)
let board = FreeCanvasView(document: initial, viewport: viewport, defaults: defaults,
  onChange: { changes.append($0) }, onViewport: { viewport = $0 })
board.allowsReturnToNote = false
window.contentView = board
window.orderFront(nil); board.layoutSubtreeIfNeeded(); spin()
let surface = board.subviews.first!
func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * viewport.zoom + viewport.offset.x, y: p.y * viewport.zoom + viewport.offset.y) }
func mouse(_ type: NSEvent.EventType, _ p: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
  let event = NSEvent.mouseEvent(with: type, location: surface.convert(p, to: nil), modifierFlags: flags,
    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
  if type == .leftMouseDown { surface.mouseDown(with: event) }
  else if type == .leftMouseDragged { surface.mouseDragged(with: event) }
  else { surface.mouseUp(with: event) }
}
func select(_ row: FreeCanvasObject, at point: CGPoint? = nil, flags: NSEvent.ModifierFlags = []) {
  let bounds = row.kind == .text ? FreeCanvasTextLayout.bounds(row) : CGRect(x: 30, y: 110, width: 65, height: 35)
  let position = screen(point ?? CGPoint(x: bounds.midX, y: bounds.midY))
  mouse(.leftMouseDown, position, flags: flags); mouse(.leftMouseUp, position, flags: flags)
}
func selectedText() -> FreeCanvasObject { board.documentSnapshot.objects.first { $0.id == legacy.id }! }
select(legacy)
try snapshot(board, "canvas-text-fit.png")
let bounds = FreeCanvasTextLayout.bounds(legacy)
let handle = CGPoint(x: screen(CGPoint(x: bounds.maxX, y: bounds.maxY)).x + 4,
                     y: screen(CGPoint(x: bounds.maxX, y: bounds.maxY)).y + 4)
let grown = CGPoint(x: handle.x + bounds.width * viewport.zoom,
                    y: handle.y + bounds.height * viewport.zoom)
mouse(.leftMouseDown, handle); mouse(.leftMouseDragged, grown); mouse(.leftMouseUp, grown)
let resized = selectedText()
check(abs(resized.width - 32) < 0.1 && resized.frame.origin == legacy.frame.origin,
      "one corner doubles font size at 263 percent without Shift")
check(resized.frame.width > bounds.width * 1.8 && resized.frame.width < bounds.width * 2.2, "bounds scale with glyphs")
try snapshot(board, "canvas-text-scaled.png")
surface.undoManager?.undo()
check(board.documentSnapshot == initial, "resize undoes as one action")
surface.undoManager?.redo()
check(selectedText() == resized, "resize redo restores text and fitted geometry")

// Actual Aa button opens a native animated menu; select nested font/size and styles.
click("text", board)
try snapshot(NSApp.windows.first { $0.identifier?.rawValue == "modernDropdownPanel" && $0.isVisible }!.contentView!, "canvas-text-menu.png")
menu("Размер", prefix: true); menu("48 pt")
check(selectedText().width == 48, "size command edits selected text")
click("text", board); menu("Шрифт", prefix: true); menu("Menlo")
check(selectedText().textStyle?.family == "Menlo" && FreeCanvasTextLayout.font(selectedText()).familyName == "Menlo", "family selected and used")
click("text", board); menu("Полужирный")
check(selectedText().textStyle?.bold == true, "bold stored")
click("text", board); menu("Курсив")
check(selectedText().textStyle?.italic == true, "italic stored")
click("text", board); menu("Выравнивание"); menu("По центру")
check(selectedText().textStyle?.alignment == .center, "alignment stored")
let formatted = selectedText()
click("text", board); menu("Цвет текста"); menu("Синий")
let colored = selectedText()
check(colored.textStyle?.usesObjectInk == true && colored.rgba == FreeCanvasInk.remembered(defaults), "explicit text ink and defaults")
check(FreeCanvasInk.rgba(FreeCanvasTextLayout.color(colored, defaults: defaults)) == colored.rgba, "drawing reads explicit text ink")
surface.undoManager?.undo(); check(selectedText() == formatted, "color undo is one action")
surface.undoManager?.redo(); check(selectedText() == colored, "color redo restores selected color")
try snapshot(board, "canvas-text-formatted.png")

let changed = try JSONEncoder().encode(board.documentSnapshot)
let roundtrip = try JSONDecoder().decode(FreeCanvasDocument.self, from: changed)
check(roundtrip == board.documentSnapshot, "text formatting round-trips with legacy and locked objects")
let newBoard = FreeCanvasView(document: FreeCanvasDocument(), viewport: FreeCanvasViewport(), defaults: defaults,
  onChange: { _ in }, onViewport: { _ in })
let nextWindow = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
nextWindow.isReleasedWhenClosed = false; nextWindow.contentView = newBoard; nextWindow.orderFront(nil)
newBoard.layoutSubtreeIfNeeded(); spin()
let nextSurface = newBoard.subviews.first!
func key(_ key: String) {
  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
    windowNumber: nextWindow.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
    isARepeat: false, keyCode: 0)!
  nextSurface.keyDown(with: event)
}
func newMouse(_ type: NSEvent.EventType, _ point: CGPoint) {
  let event = NSEvent.mouseEvent(with: type, location: nextSurface.convert(point, to: nil), modifierFlags: [],
    timestamp: 0, windowNumber: nextWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  if type == .leftMouseDown { nextSurface.mouseDown(with: event) }
  else { nextSurface.mouseUp(with: event) }
}
key("t"); newMouse(.leftMouseDown, CGPoint(x: 150, y: 90))
let editor = nextSurface.subviews.compactMap { $0 as? NSTextView }.first!
let emptyWidth = editor.frame.width
editor.insertText("Идея", replacementRange: editor.selectedRange()); spin()
let smallWidth = editor.frame.width
editor.insertText(" с длинной подписью", replacementRange: editor.selectedRange()); spin()
check(editor.frame.width > smallWidth && editor.frame.width > emptyWidth, "live text editor grows with actual typing")
editor.insertText("\nВторая строка", replacementRange: editor.selectedRange()); spin()
check(editor.frame.height > 35, "multiline native editor grows vertically")
newBoard.finishEditing()
let newText = newBoard.documentSnapshot.objects.first!
check(newText.rgba == colored.rgba && newText.textStyle?.usesObjectInk == true, "new board restores last chosen color")
check(newText.frame.size == FreeCanvasTextLayout.bounds(newText).size, "saved inline edit has fitted geometry")
check(newText.text.hasSuffix("Вторая строка"), "real native text typing persists")
nextWindow.orderOut(nil)

// Check palette application to a selected non-text object via the actual swatch
// and keep a locked text byte-for-byte unchanged.
window.orderFront(nil); click("select", board)
select(shape, at: CGPoint(x: 30, y: 130))
click("canvasPenOptions", board)
let reds = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views).compactMap { $0 as? NSButton }
  .filter { $0.accessibilityLabel() == "Красный" }
check(reds.count == 1, "native palette red swatch")
reds[0].performClick(nil); spin()
let recoloredShape = board.documentSnapshot.objects.first { $0.id == shape.id }!
check(recoloredShape.rgba == FreeCanvasInk.remembered(defaults) && recoloredShape.rgba != shape.rgba,
      "normal swatch recolors selected shape and remembers choice")
check(board.documentSnapshot.objects.first { $0.id == locked.id } == locked, "locked object unchanged")
surface.undoManager?.undo()
check(board.documentSnapshot.objects.first { $0.id == shape.id } == shape, "shape color undo")
board.prepareForNavigation(); window.orderOut(nil)
print("PASS CanvasTextRevision: \(checks) assertions including real menu/resize/edit and color selection")
