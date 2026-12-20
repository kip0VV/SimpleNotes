import Cocoa

func runFreeCanvasChecks() throws {
  let configName = "FreeCanvasAppearanceTests-" + UUID().uuidString
  let config = UserDefaults(suiteName: configName)!
  defer { config.removePersistentDomain(forName: configName) }
  precondition(FreeCanvasAppearance.dotSpacing(config, zoom: 1) == 24)
  config.set("dense", forKey: "freeCanvas.grid")
  precondition(FreeCanvasAppearance.dotSpacing(config, zoom: 1) == 14)
  config.set("none", forKey: "freeCanvas.grid")
  precondition(FreeCanvasAppearance.dotSpacing(config, zoom: 1) == nil)
  config.set("squareRegular", forKey: "freeCanvas.grid")
  precondition(FreeCanvasAppearance.dotSpacing(config, zoom: 1) == nil)
  precondition(FreeCanvasAppearance.squareSpacing(config, zoom: 1) == 24)
  precondition(FreeCanvasAppearance.squareSpacing(config, zoom: 2) == 48)
  config.set("squareDense", forKey: "freeCanvas.grid")
  precondition(FreeCanvasAppearance.squareSpacing(config, zoom: 1) == 14)
  config.set("squareSparse", forKey: "freeCanvas.grid")
  precondition(FreeCanvasAppearance.squareSpacing(config, zoom: 1) == 40)
  config.set("custom", forKey: "freeCanvas.background")
  config.set("#FFFFFF", forKey: "freeCanvas.backgroundHex")
  precondition(FreeCanvasAppearance.foreground(config) == .black)
  config.set("#17171A", forKey: "freeCanvas.backgroundHex")
  precondition(FreeCanvasAppearance.foreground(config) == .white)
  func checkPopover(canvas: String, backgroundHex: String? = nil,
                    windowAppearance: NSAppearance.Name, expected: NSAppearance.Name) {
    config.set(canvas, forKey: "freeCanvas.background")
    config.set(backgroundHex, forKey: "freeCanvas.backgroundHex")
    let style = CanvasPopoverStyle(defaults: config, windowAppearance: NSAppearance(named: windowAppearance)!)
    let (popover, backing) = style.makePanel(width: 154, height: 128)
    precondition(popover.appearance?.name == expected)
    precondition(backing.appearance?.name == expected)
    precondition(popover.contentViewController?.view === backing)
    precondition(backing.layer?.backgroundColor == style.panelBackground.cgColor)
    precondition(backing.layer?.backgroundColor?.alpha == 1, "The canvas must not bleed through")
    let panelLevel = style.panelBackground.usingColorSpace(.sRGB)!.redComponent
    let labelLevel = style.titleInk.usingColorSpace(.sRGB)!.redComponent
    precondition(abs(panelLevel - labelLevel) > 0.65)
  }
  checkPopover(canvas: "light", windowAppearance: .darkAqua, expected: .aqua)
  checkPopover(canvas: "dark", windowAppearance: .aqua, expected: .darkAqua)
  checkPopover(canvas: "custom", backgroundHex: "#FFFFFF", windowAppearance: .darkAqua, expected: .aqua)
  checkPopover(canvas: "custom", backgroundHex: "#17171A", windowAppearance: .aqua, expected: .darkAqua)
  checkPopover(canvas: "theme", windowAppearance: .darkAqua, expected: .darkAqua)
  checkPopover(canvas: "theme", windowAppearance: .aqua, expected: .aqua)
  let swatches = CanvasPopoverStyle.suggestedInks
  precondition(swatches.filter { $0.title == "Белый" }.count == 1
               && swatches.filter { $0.title == "Чёрный" }.count == 1
               && !swatches.contains { $0.title == "Цвет текста" })
  precondition(swatches.count == 9, "Removing automatic ink leaves nine explicit colors")
  let white = swatches.first { $0.title == "Белый" }?.color
  let black = swatches.first { $0.title == "Чёрный" }?.color
  precondition(white == .white && black == .black)
  precondition(CanvasPopoverStyle.swatchOutline(.white).whiteComponent < 0.75)
  precondition(CanvasPopoverStyle.swatchOutline(.black).whiteComponent > 0.35)
  // All six shape tools use visible ink, not their bounding boxes.
  func region(_ rect: CGRect) -> CGPath { CGPath(rect: rect, transform: nil) }
  for shape in FreeCanvasShape.allCases {
    var row = FreeCanvasObject(kind: .shape)
    row.points = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)]
    row.shape = shape
    let gap = region(CGRect(x: 24, y: 40, width: 8, height: 8))
    precondition(row.inkArea()!.intersection(gap).isEmpty, "Unpainted region: " + shape.rawValue)
    let visiblePoint: CGPoint
    switch shape {
    case .rectangle, .square, .ellipse, .circle: visiblePoint = CGPoint(x: 50, y: 0)
    case .line, .arrow: visiblePoint = CGPoint(x: 50, y: 50)
    }
    let touching = region(CGRect(x: visiblePoint.x - 3, y: visiblePoint.y - 3, width: 6, height: 6))
    precondition(!row.inkArea()!.intersection(touching).isEmpty, "Painted region: " + shape.rawValue)
    if shape.supportsFill {
      row.filled = true
      precondition(!row.inkArea()!.intersection(gap).isEmpty, "Filled region: " + shape.rawValue)
    }
  }
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("canvas-test-" + UUID().uuidString)
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let original = root.appendingPathComponent("note.md")
  try Data("markdown".utf8).write(to: original)
  let store = FreeCanvasStore(root: root)
  let id = try store.ensureID(for: original)
  let again = try store.ensureID(for: original)
  precondition(id == again)
  let empty = try store.load(id)
  precondition(empty.objects.isEmpty)
  let stroke = FreeCanvasObject(kind: .stroke, points: [CGPoint(x: 10, y: 20), CGPoint(x: 85, y: 37)])
  let text = FreeCanvasObject(kind: .text, frame: CGRect(x: 22, y: 33, width: 201, height: 80), text: "Граф и определение")
  let start = CGPoint(x: 10, y: 30)
  let squareEnd = FreeCanvasShape.square.end(from: start, to: CGPoint(x: -10, y: 70))
  let squareBounds = FreeCanvasShape.square.path(from: start, to: squareEnd).boundingBoxOfPath
  precondition(squareEnd == CGPoint(x: -30, y: 70) && squareBounds.size == CGSize(width: 40, height: 40))
  let tip = CGPoint(x: 160, y: 30)
  let arrowBounds = FreeCanvasShape.arrow.path(from: start, to: tip).boundingBoxOfPath
  precondition(arrowBounds.maxX == tip.x && arrowBounds.height > 0)
  let figure = FreeCanvasObject(kind: .shape, points: [start, squareEnd], shape: .square, filled: true)
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 4, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  for y in 0..<4 { for x in 0..<8 { rep.setColor(NSColor(deviceRed: 0.1, green: 0.3, blue: 0.8, alpha: 1), atX: x, y: y) } }
  let imageBytes = rep.representation(using: .png, properties: [:])!
  let asset = try store.importImage(imageBytes)
  precondition(asset.size == CGSize(width: 8, height: 4) && store.loadImage(asset.id) != nil)
  let picture = FreeCanvasObject(kind: .image, frame: CGRect(x: 200, y: 120, width: 80, height: 40), imageID: asset.id, locked: true)
  let document = FreeCanvasDocument(objects: [stroke, text, figure, picture])
  try store.save(document, id: id)
  let renamed = root.appendingPathComponent("renamed.md")
  try fm.moveItem(at: original, to: renamed)
  try SafeNoteWrite.replace(renamed, expected: "markdown", content: "markdown updated", root: root)
  let renamedID = try FreeCanvasStore.id(for: renamed)
  let reloaded = try store.load(id)
  precondition(renamedID == id && reloaded == document)
  let copy = root.appendingPathComponent("copy.md")
  try fm.copyItem(at: renamed, to: copy)
  try store.cloneTree(from: renamed, to: copy)
  let copyID = try FreeCanvasStore.id(for: copy)!
  let copied = try store.load(copyID)
  precondition(copyID != id && copied == document)
  try store.save(FreeCanvasDocument(objects: [text]), id: copyID)
  let originalAfterEdit = try store.load(id)
  precondition(originalAfterEdit.objects.count == 4)
  let exported = try store.exportNote(renamed, id: id, to: root)
  let exportedAgain = try store.exportNote(renamed, id: id, to: root)
  let exportedNote = try String(contentsOf: exported.appendingPathComponent("Заметка.md"), encoding: .utf8)
  let exportedCanvas = try JSONDecoder().decode(FreeCanvasDocument.self, from: Data(contentsOf: exported.appendingPathComponent("Полотно.json")))
  precondition(exported != exportedAgain && exportedNote == "markdown updated" && exportedCanvas == document)
  precondition(fm.fileExists(atPath: exported.appendingPathComponent("images/" + asset.id.uuidString + ".png").path))
  let unknown = FreeCanvasDocument(version: 100, objects: [text])
  try store.save(unknown, id: copyID)
  do { _ = try store.load(copyID); preconditionFailure("An unknown schema must not open for editing") }
  catch { precondition((error as NSError).domain == "SimpleNotes.Canvas") }
  print("Free canvas: stroke/text round trip, rename, Markdown save, independent duplicate, and future schema passed")
}
