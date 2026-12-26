import Cocoa
import Darwin
import ImageIO
import UniformTypeIdentifiers

struct FreeCanvasDocument: Codable, Equatable {
  var version = 1
  var objects: [FreeCanvasObject] = []
}

struct FreeCanvasObject: Codable, Equatable {
  enum Kind: String, Codable { case stroke, text, shape, image, table }
  var id = UUID()
  var kind: Kind
  var points: [CGPoint] = []
  var frame: CGRect = .zero
  var text = ""
  var rgba: [Double] = [0.55, 0.43, 0.87, 1]
  var width: Double = 3
  var shape: FreeCanvasShape? = nil
  var filled: Bool? = nil
  var imageID: UUID? = nil
  var locked: Bool? = nil
  var cutContour: [CanvasPathCommand]? = nil
  /// Absent on old files: system font, theme-adaptive text color.
  var textStyle: FreeCanvasTextStyle? = nil
  var table: FreeCanvasTable? = nil
  var isLocked: Bool { locked == true }

  func inkArea() -> CGPath? {
    guard kind == .stroke || kind == .shape, let first = points.first else { return nil }
    if let cutContour { return CanvasPathCommand.path(cutContour) }
    if points.count == 1 {
      return CGPath(ellipseIn: CGRect(x: first.x - width / 2, y: first.y - width / 2,
                                     width: width, height: width), transform: nil)
    }
    let centerline: CGPath
    if kind == .shape, let shape, points.count == 2 {
      centerline = shape.path(from: first, to: points[1])
    } else {
      let line = CGMutablePath()
      line.addLines(between: points)
      centerline = line
    }
    let outline = centerline.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round,
                                  miterLimit: 10, transform: .identity)
    return kind == .shape && filled == true ? centerline.union(outline) : outline
  }

  mutating func transformContour(_ transform: (CGPoint) -> CGPoint) {
    guard let cutContour else { return }
    self.cutContour = cutContour.map { command in
      CanvasPathCommand(verb: command.verb, points: command.points.map(transform))
    }
  }
}

/// A finite editable grid on the infinite board. Stored independently of Markdown.
struct FreeCanvasTable: Codable, Equatable {
  static let maximum = 30
  static let minimumCellWidth: CGFloat = 32
  static let minimumCellHeight: CGFloat = 22
  private(set) var rows: Int
  private(set) var columns: Int
  private(set) var cells: [String]

  init(rows: Int, columns: Int) {
    self.rows = min(Self.maximum, max(1, rows))
    self.columns = min(Self.maximum, max(1, columns))
    cells = Array(repeating: "", count: self.rows * self.columns)
  }

  private enum CodingKeys: String, CodingKey { case rows, columns, cells }

  init(from decoder: Decoder) throws {
    let source = try decoder.container(keyedBy: CodingKeys.self)
    rows = try source.decode(Int.self, forKey: .rows)
    columns = try source.decode(Int.self, forKey: .columns)
    guard (1...Self.maximum).contains(rows), (1...Self.maximum).contains(columns) else {
      throw DecodingError.dataCorruptedError(forKey: .rows, in: source, debugDescription: "Invalid canvas table dimensions")
    }
    cells = try source.decode([String].self, forKey: .cells)
    guard cells.count == rows * columns else {
      throw DecodingError.dataCorruptedError(forKey: .cells, in: source, debugDescription: "Invalid canvas table cells")
    }
  }

  mutating func setText(_ text: String, at index: Int) {
    guard cells.indices.contains(index) else { return }
    cells[index] = text
  }

  func resizing(rows: Int, columns: Int) -> Self {
    var result = Self(rows: rows, columns: columns)
    for r in 0..<min(self.rows, result.rows) {
      for c in 0..<min(self.columns, result.columns) {
        result.cells[r * result.columns + c] = cells[r * self.columns + c]
      }
    }
    return result
  }

  func wouldDiscard(rows: Int, columns: Int) -> Bool {
    cells.enumerated().contains { index, text in
      !text.isEmpty && (index / self.columns >= rows || index % self.columns >= columns)
    }
  }

  func cellFrame(_ index: Int, in frame: CGRect) -> CGRect {
    let w = frame.width / CGFloat(columns), h = frame.height / CGFloat(rows)
    return CGRect(x: frame.minX + CGFloat(index % columns) * w,
                  y: frame.minY + CGFloat(index / columns) * h, width: w, height: h)
  }

  func cell(at point: CGPoint, in frame: CGRect) -> Int? {
    guard frame.contains(point), frame.width > 0, frame.height > 0 else { return nil }
    let c = min(columns - 1, Int((point.x - frame.minX) / frame.width * CGFloat(columns)))
    let r = min(rows - 1, Int((point.y - frame.minY) / frame.height * CGFloat(rows)))
    return r * columns + c
  }

  /// A cell has a stable world-space base size; wrapping and clipping retain all content.
  func fontSize(in frame: CGRect) -> CGFloat {
    let w = frame.width / CGFloat(columns), h = frame.height / CGFloat(rows)
    return max(3, min(160, min(w / 6, h * 0.42)))
  }
}

/// Optional style fields keep older canvas JSON and clipboard documents readable.
struct FreeCanvasTextStyle: Codable, Equatable {
  enum Alignment: String, Codable, CaseIterable {
    case leading, center, trailing
    var title: String {
      switch self {
      case .leading: return "По левому краю"
      case .center: return "По центру"
      case .trailing: return "По правому краю"
      }
    }
  }
  var family: String? = nil
  var bold: Bool? = nil
  var italic: Bool? = nil
  var alignment: Alignment? = nil
  var usesObjectInk: Bool? = nil
}

/// Resolve semantic/system colors to portable RGBA once, when a user chooses one.
/// Never put a dynamic AppKit color or a document-local selection into preferences.
enum FreeCanvasInk {
  static let lastKey = "freeCanvas.lastInkRGBA"
  static let themeTextKey = "freeCanvas.textUsesTheme"
  static let initial = [0.55, 0.43, 0.87, 1.0]

  static func rgba(_ color: NSColor) -> [Double]? {
    guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
    return [Double(rgb.redComponent), Double(rgb.greenComponent),
            Double(rgb.blueComponent), Double(rgb.alphaComponent)].map { min(1, max(0, $0)) }
  }

  static func color(_ rgba: [Double]) -> NSColor? {
    guard rgba.count == 4, rgba.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
    return NSColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
  }

  static func remembered(_ defaults: UserDefaults) -> [Double]? {
    guard let values = defaults.array(forKey: lastKey) as? [Double], color(values) != nil else { return nil }
    return values
  }

  static func textUsesTheme(_ defaults: UserDefaults) -> Bool {
    defaults.object(forKey: themeTextKey) as? Bool ?? (remembered(defaults) == nil)
  }
}

struct CanvasPathCommand: Codable, Equatable {
  enum Verb: String, Codable { case move, line, quad, cubic, close }
  var verb: Verb
  var points: [CGPoint]

  static func extract(_ path: CGPath) -> [Self] {
    var commands: [Self] = []
    path.applyWithBlock { pointer in
      let element = pointer.pointee
      let verb: Verb
      let count: Int
      switch element.type {
      case .moveToPoint: (verb, count) = (.move, 1)
      case .addLineToPoint: (verb, count) = (.line, 1)
      case .addQuadCurveToPoint: (verb, count) = (.quad, 2)
      case .addCurveToPoint: (verb, count) = (.cubic, 3)
      case .closeSubpath: (verb, count) = (.close, 0)
      @unknown default: return
      }
      commands.append(Self(verb: verb, points: (0..<count).map { element.points[$0] }))
    }
    return commands
  }

  static func path(_ commands: [Self]) -> CGPath {
    let path = CGMutablePath()
    for command in commands {
      let p = command.points
      switch (command.verb, p.count) {
      case (.move, 1): path.move(to: p[0])
      case (.line, 1): path.addLine(to: p[0])
      case (.quad, 2): path.addQuadCurve(to: p[1], control: p[0])
      case (.cubic, 3): path.addCurve(to: p[2], control1: p[0], control2: p[1])
      case (.close, 0): path.closeSubpath()
      default: continue
      }
    }
    return path
  }
}

enum FreeCanvasShape: String, Codable, CaseIterable {
  case rectangle, square, ellipse, circle, line, arrow

  var title: String {
    switch self {
    case .rectangle: return "Прямоугольник"
    case .square: return "Квадрат"
    case .ellipse: return "Овал"
    case .circle: return "Круг"
    case .line: return "Линия"
    case .arrow: return "Стрелка"
    }
  }

  var symbol: String {
    switch self {
    case .rectangle: return "rectangle"
    case .square: return "square"
    case .ellipse: return "oval"
    case .circle: return "circle"
    case .line: return "line.diagonal"
    case .arrow: return "arrow.up.right"
    }
  }

  var supportsFill: Bool { self != .line && self != .arrow }

  /// Only creation constrains square/circle; their stored endpoints can be resized later.
  func end(from start: CGPoint, to end: CGPoint) -> CGPoint {
    guard self == .square || self == .circle else { return end }
    let dx = end.x - start.x, dy = end.y - start.y
    let size = max(abs(dx), abs(dy))
    return CGPoint(x: start.x + (dx < 0 ? -size : size),
                   y: start.y + (dy < 0 ? -size : size))
  }

  func path(from start: CGPoint, to end: CGPoint) -> CGPath {
    let path = CGMutablePath()
    let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y))
    switch self {
    case .rectangle, .square: path.addRect(rect)
    case .ellipse, .circle: path.addEllipse(in: rect)
    case .line, .arrow:
      path.move(to: start)
      path.addLine(to: end)
      let length = hypot(end.x - start.x, end.y - start.y)
      if self == .arrow && length > 0.001 {
        let ux = (end.x - start.x) / length, uy = (end.y - start.y) / length
        let head = min(24, length * 0.32), halfWidth = head * 0.5
        let base = CGPoint(x: end.x - head * ux, y: end.y - head * uy)
        path.move(to: CGPoint(x: base.x - halfWidth * uy, y: base.y + halfWidth * ux))
        path.addLine(to: end)
        path.addLine(to: CGPoint(x: base.x + halfWidth * uy, y: base.y - halfWidth * ux))
      }
    }
    return path
  }
}

struct FreeCanvasViewport: Codable, Equatable {
  var offset: CGPoint = .zero
  var zoom: Double = 1
}

enum FreeCanvasAppearance {
  static let notification = Notification.Name("SimpleNotesFreeCanvasAppearanceChanged")
  static func background(_ defaults: UserDefaults) -> NSColor {
    switch defaults.string(forKey: "freeCanvas.background") {
    case "light": return NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
    case "dark": return NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)
    case "custom":
      return EditorStyle.color(defaults.string(forKey: "freeCanvas.backgroundHex") ?? "#242428")
        ?? NSColor.windowBackgroundColor
    default: return .windowBackgroundColor
    }
  }

  static func foreground(_ defaults: UserDefaults) -> NSColor {
    if [nil, "theme"].contains(defaults.string(forKey: "freeCanvas.background")) { return .labelColor }
    guard let rgb = background(defaults).usingColorSpace(.sRGB) else { return .labelColor }
    func linear(_ value: CGFloat) -> CGFloat {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
      + 0.0722 * linear(rgb.blueComponent)
    return luminance > 0.179 ? .black : .white
  }

  static func squareSpacing(_ defaults: UserDefaults, zoom: CGFloat) -> CGFloat? {
    let base: CGFloat
    switch defaults.string(forKey: "freeCanvas.grid") {
    case "squareSparse": base = 40
    case "squareRegular": base = 24
    case "squareDense": base = 14
    default: return nil
    }
    guard zoom.isFinite, zoom > 0 else { return nil }
    var pitch = base * zoom
    while pitch < 7 { pitch *= 5 }
    return pitch
  }

  static func dotSpacing(_ defaults: UserDefaults, zoom: CGFloat) -> CGFloat? {
    switch defaults.string(forKey: "freeCanvas.grid") {
    case "none", "squareSparse", "squareRegular", "squareDense": return nil
    case "sparse": return max(16, 40 * zoom)
    case "dense": return max(8, 14 * zoom)
    default: return max(12, 24 * zoom)
    }
  }
}

enum FreeCanvasShortcutMode: String, CaseIterable {
  case toggle, hold
  static let key = "freeCanvas.shortcutMode"

  static func current(_ defaults: UserDefaults) -> Self {
    defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .toggle
  }
}

enum FreeCanvasShortcut: String, CaseIterable {
  case select, pen, text, eraser, lasso, hand, shape, lock
  var key: String { "freeCanvas.shortcut." + rawValue }
  var title: String {
    switch self {
    case .select: return "Выделение"
    case .pen: return "Перо"
    case .text: return "Текст"
    case .eraser: return "Ластик"
    case .lasso: return "Лассо"
    case .hand: return "Ладонь"
    case .shape: return "Фигуры"
    case .lock: return "Замок"
    }
  }
  var standard: String {
    switch self {
    case .select: return "v"
    case .pen: return "p"
    case .text: return "t"
    case .eraser: return "e"
    case .lasso: return "l"
    case .hand: return "h"
    case .shape: return "s"
    case .lock: return "k"
    }
  }
  func binding(_ defaults: UserDefaults) -> String { defaults.string(forKey: key) ?? standard }

  static func mouseBinding(for event: NSEvent) -> String? {
    guard event.type == .otherMouseDown, event.buttonNumber >= 3,
      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    else { return nil }
    return "mouse:\(event.buttonNumber)"
  }

  static func mouseButton(in binding: String) -> Int? {
    guard binding.hasPrefix("mouse:"), let button = Int(binding.dropFirst(6)),
      (3..<Int.max).contains(button) else { return nil }
    return button
  }

  static func bindingLabel(_ binding: String) -> String {
    if let button = mouseButton(in: binding) { return "Мышь \(button + 1)" }
    return binding.isEmpty ? "Отключена" : binding.uppercased()
  }
}

struct FreeCanvasStore {
  let root: URL
  static let attribute = "io.github.kip0vv.SimpleNotes.canvas-id"

  private static func fileError(_ note: URL, _ code: Int32) -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: note.path])
  }
  static func id(for note: URL) throws -> UUID? {
    var bytes = [UInt8](repeating: 0, count: 36)
    let size = bytes.withUnsafeMutableBytes { getxattr(note.path, attribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
    if size < 0 {
      let code = errno
      if code == ENOATTR || code == ENOTSUP { return nil }
      throw fileError(note, code)
    }
    guard size == 36, let id = UUID(uuidString: String(decoding: bytes, as: UTF8.self)) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return id
  }
  static func setID(_ id: UUID, on note: URL, create: Bool = false) throws {
    let bytes = Array(id.uuidString.utf8)
    let options = XATTR_NOFOLLOW | (create ? XATTR_CREATE : 0)
    guard bytes.withUnsafeBytes({ setxattr(note.path, attribute, $0.baseAddress, $0.count, 0, options) }) == 0 else {
      throw fileError(note, errno)
    }
  }
  private func file(_ id: UUID) -> URL {
    root.appendingPathComponent(".simplenotes-canvases", isDirectory: true)
      .appendingPathComponent(id.uuidString + ".json")
  }
  func ensureID(for note: URL) throws -> UUID {
    if let id = try Self.id(for: note) { return id }
    let id = UUID()
    do { try Self.setID(id, on: note, create: true) }
    catch {
      if let existing = try Self.id(for: note) { return existing }
      throw error
    }
    return id
  }
  func load(_ id: UUID, requirePersisted: Bool = false) throws -> FreeCanvasDocument {
    let bytes: Data
    do { bytes = try Data(contentsOf: file(id)) }
    catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
      if requirePersisted {
        throw NSError(domain: "SimpleNotes.Canvas", code: 3, userInfo: [NSLocalizedDescriptionKey: "Файл рисунка доски не найден. Исходная заметка не изменена."])
      }
      return FreeCanvasDocument()
    }
    let document = try JSONDecoder().decode(FreeCanvasDocument.self, from: bytes)
    guard (1...3).contains(document.version) else {
      throw NSError(domain: "SimpleNotes.Canvas", code: 1, userInfo: [NSLocalizedDescriptionKey: "Эта доска сохранена в другой версии knota. Исходный файл не изменён."])
    }
    guard document.objects.allSatisfy({ row in
      row.kind != .table || (document.version >= 3 && row.table != nil
        && [row.frame.minX, row.frame.minY, row.frame.width, row.frame.height].allSatisfy(\.isFinite)
        && row.frame.width > 0 && row.frame.height > 0)
    }) else {
      throw NSError(domain: "SimpleNotes.Canvas", code: 4, userInfo: [NSLocalizedDescriptionKey: "Некорректная таблица на доске. Исходный файл не изменён."])
    }
    return document
  }
  func save(_ document: FreeCanvasDocument, id: UUID) throws {
    let destination = file(id)
    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(document).write(to: destination, options: .atomic)
  }
  private func imageFile(_ id: UUID) -> URL {
    root.appendingPathComponent(".simplenotes-canvases/images", isDirectory: true)
      .appendingPathComponent(id.uuidString + ".png")
  }

  /// Copy imported bytes into the library; external file paths are never retained.
  func importImage(_ data: Data) throws -> (id: UUID, size: CGSize) {
    guard !data.isEmpty, data.count <= 64 * 1024 * 1024,
      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 4096,
      ] as CFDictionary) else {
      throw NSError(domain: "SimpleNotes.Canvas", code: 2, userInfo: [
        NSLocalizedDescriptionKey: "Не удалось открыть изображение. Проверь формат и размер файла (до 64 МБ)."])
    }
    let bytes = NSMutableData()
    guard let writer = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
      throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    let id = UUID()
    let destination = imageFile(id)
    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (bytes as Data).write(to: destination, options: .atomic)
    return (id, CGSize(width: image.width, height: image.height))
  }

  func loadImage(_ id: UUID) -> NSImage? { NSImage(contentsOf: imageFile(id)) }
  func loadImageData(_ id: UUID) -> Data? { try? Data(contentsOf: imageFile(id), options: [.mappedIfSafe]) }

  func exportNote(_ note: URL, id: UUID, to directory: URL) throws -> URL {
    let raw = try Data(contentsOf: note)
    let boardOnly = String(data: raw, encoding: .utf8).map(NoteLinkIdentity.documentKind(from:)) == .board
    let document = try load(id, requirePersisted: boardOnly)
    let manager = FileManager.default
    let staged = directory.appendingPathComponent(".simplenotes-export-" + UUID().uuidString)
    try manager.createDirectory(at: staged, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: staged) }
    try raw.write(to: staged.appendingPathComponent((boardOnly ? "Доска." : "Заметка.") + note.pathExtension))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(document).write(to: staged.appendingPathComponent("Полотно.json"))
    let assets = Set(document.objects.compactMap(\.imageID))
    if !assets.isEmpty {
      let images = staged.appendingPathComponent("images", isDirectory: true)
      try manager.createDirectory(at: images, withIntermediateDirectories: false)
      for imageID in assets {
        let source = imageFile(imageID)
        try manager.copyItem(at: source, to: images.appendingPathComponent(source.lastPathComponent))
      }
    }
    let name = note.deletingPathExtension().lastPathComponent
    var number = 1
    while true {
      let suffix = number == 1 ? "" : " (\(number))"
      let destination = directory.appendingPathComponent(name + (boardOnly ? " — доска" : " — заметка и полотно") + suffix)
      do {
        try SafeNoteWrite.moveExclusively(staged, to: destination)
        return destination
      } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
        number += 1
      }
    }
  }

  func cloneIDIfPresent(from source: URL, to copy: URL) throws {
    guard let id = try Self.id(for: source) else { return }
    if try LegacyCanvasSeparation.isCompleted(source: source, root: root) {
      // FileManager copies xattrs along with the note. Remove only the staged
      // duplicate's recovery reference; the original note and its backup are
      // immutable here and the independent Board remains available.
      if try Self.id(for: copy) != nil,
        removexattr(copy.path, Self.attribute, XATTR_NOFOLLOW) != 0, errno != ENOATTR {
        throw Self.fileError(copy, errno)
      }
      return
    }
    let new = UUID()
    let destination = file(new)
    if FileManager.default.fileExists(atPath: file(id).path) { try save(load(id), id: new) }
    do { try Self.setID(new, on: copy) }
    catch { try? FileManager.default.removeItem(at: destination); throw error }
  }
  func cloneTree(from source: URL, to copy: URL) throws {
    guard try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
      if ["md", "txt", "markdown"].contains(source.pathExtension.lowercased()) { try cloneIDIfPresent(from: source, to: copy) }
      return
    }
    for child in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
      guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
      try cloneTree(from: child, to: copy.appendingPathComponent(child.lastPathComponent))
    }
  }
}

/// Retain at most the just-hidden board of the same note, never boards of the
/// whole library. The live surface carries ephemeral undo/selection/viewport.
struct SuspendedNoteCanvas {
  let root: URL
  let id: UUID
  let board: FreeCanvasView
}

extension FloatingWorkspace {
  private func canvasPreference(_ id: UUID, _ suffix: String) -> String {
    "freeCanvas." + id.uuidString + "." + suffix
  }

  func showSavedCanvasMode(for note: URL?) {
    // A queued nil selection must not uncover a writable editor behind an
    // explicit empty-document state; explicit creation clears it separately.
    if note == nil && isEmptyDocumentScopeVisible { updateEditorChrome(); return }
    if !app.quickMode, app.currentDocumentKind == .board, let note, note == app.currentURL {
      do {
        guard let id = try FreeCanvasStore.id(for: note) else {
          showBoardUnavailable("Не найден идентификатор рисунка доски. Данные не изменены.")
          return
        }
        if canvasBoard != nil, canvasBoardID == id { updateEditorChrome(); return }
        openCanvas(id)
      } catch {
        showBoardUnavailable(error.localizedDescription)
      }
      return
    }
    // Ordinary notes are text-only. Legacy sketch data is kept as recovery
    // by the separation migration, but its saved visibility flag must never
    // open that old canvas over the Markdown editor.
    let wasCanvas = canvasBoard != nil
    closeCanvas()
    if wasCanvas, app.mode.selectedSegment == 0 { app.window.makeFirstResponder(app.editor) }
  }

  @objc func showFreeCanvas() { showFreeCanvas(allowCreatingBoard: false) }

  /// Only the explicit New Board route may initialize a pure board. An
  /// existing board with missing files must never be replaced by an empty one.
  func createCanvasForBoard() {
    guard app.currentDocumentKind == .board else { return }
    showFreeCanvas(allowCreatingBoard: true)
  }

  private func showFreeCanvas(allowCreatingBoard: Bool) {
    guard app.currentDocumentKind == .board, !app.quickMode,
          !isEmptyBoardScopeVisible || allowCreatingBoard else { return }
    guard !app.saveInProgress else { app.status.stringValue = "Дождись завершения сохранения…"; return }
    app.leaveReadingFocus()
    guard let note = app.currentURL else { return }
    if !allowCreatingBoard {
      showSavedCanvasMode(for: note)
      setVisible("editor", true)
      return
    }
    do {
      let store = FreeCanvasStore(root: app.root)
      let existing = try FreeCanvasStore.id(for: note)
      let id = try store.ensureID(for: note)
      // Only a genuinely new board may initialize its JSON. Never replace
      // a corrupt board or silently manufacture a missing existing drawing.
      if existing == nil { try store.save(FreeCanvasDocument(), id: id) }
      else {
        do { _ = try store.load(id, requirePersisted: true) }
        catch let error as NSError where error.domain == "SimpleNotes.Canvas" && error.code == 3 {
          try store.save(FreeCanvasDocument(), id: id)
        }
      }
      if let node = app.findNode(note, in: app.allNotes) { node.sketchID = id }
      setVisible("editor", true)
      openCanvas(id)
    } catch { showBoardUnavailable(error.localizedDescription) }
  }

  var isEmptyBoardScopeVisible: Bool {
    boardUnavailableView?.identifier?.rawValue == "emptyBoardScope"
  }

  var isEmptyNoteScopeVisible: Bool {
    boardUnavailableView?.identifier?.rawValue == "emptyNoteScope"
  }

  var isEmptyDocumentScopeVisible: Bool {
    isEmptyBoardScopeVisible || isEmptyNoteScopeVisible
  }

  /// Deleting the final text document is browsing an empty list, not a new
  /// editable draft. Reuse the established native empty-board surface and
  /// create a document only through the user's explicit action.
  func showEmptyNoteScope(filtered: Bool) {
    closeCanvas()
    let create = ModernButton(title: "Создать заметку", target: app, action: #selector(NotesApp.newNote))
    create.role = .primary
    create.identifier = NSUserInterfaceItemIdentifier("emptyNoteCreate")
    create.setAccessibilityIdentifier("emptyNoteCreate")
    installBoardPlaceholder(identifier: "emptyNoteScope", iconName: "doc.text",
      titleText: filtered ? "Нет заметок в текущем списке" : "Пока нет заметок",
      detail: "Создай заметку или выбери другую область библиотеки.",
      actions: [create], warning: false)
    app.window.makeFirstResponder(create)
  }

  /// Browsing the empty Board section is not creation. Retain the old
  /// document and its suspended canvas undo/viewport until the user chooses
  /// another note or explicitly creates a board.
  func showEmptyBoardScope(filtered: Bool = false) {
    closeCanvas(preserveCurrentNote: true)
    let create = ModernButton(title: "Создать доску", target: self, action: #selector(createFromEmptyBoardScope))
    create.role = .primary
    create.identifier = NSUserInterfaceItemIdentifier("emptyBoardCreate")
    create.setAccessibilityIdentifier("emptyBoardCreate")
    installBoardPlaceholder(identifier: "emptyBoardScope", iconName: "square.on.square",
      titleText: filtered ? "Нет досок в текущем списке" : "Пока нет досок",
      detail: "Создай чистое полотно для рисунков, схем и заметок от руки.",
      actions: [create], warning: false)
    app.window.makeFirstResponder(create)
  }

  func hideEmptyDocumentScope() {
    guard isEmptyDocumentScopeVisible else { return }
    boardUnavailableView?.removeFromSuperview()
    boardUnavailableView = nil
    updateEditorChrome()
  }

  /// Filtering while the no-document surface is visible never creates a
  /// draft or steals search focus. When a list gains documents, describe the
  /// actual next action rather than incorrectly claiming the list is empty.
  func updateEmptyDocumentScope(filtered: Bool, hasVisibleDocuments: Bool) {
    guard app.currentURL == nil, isEmptyDocumentScopeVisible,
      let placeholder = boardUnavailableView else { return }
    let board = isEmptyBoardScopeVisible
    func find(_ view: NSView) -> NSTextField? {
      if let field = view as? NSTextField, field.identifier?.rawValue == "emptyScopeTitle" { return field }
      return view.subviews.lazy.compactMap(find).first
    }
    let title = hasVisibleDocuments ? (board ? "Выбери доску" : "Выбери заметку")
      : filtered ? (board ? "Нет досок в текущем списке" : "Нет заметок в текущем списке")
      : (board ? "Пока нет досок" : "Пока нет заметок")
    find(placeholder)?.stringValue = title
  }

  @objc private func createFromEmptyBoardScope() { _ = app.createBoardNote() }

  private func showBoardUnavailable(_ detail: String) {
    closeCanvas()
    let retry = ModernButton(title: "Повторить", target: self, action: #selector(retryUnavailableBoard))
    retry.identifier = NSUserInterfaceItemIdentifier("pureBoardRetry")
    let reveal = ModernButton(title: "Показать файл", target: self, action: #selector(revealUnavailableBoard))
    installBoardPlaceholder(identifier: "pureBoardUnavailable", iconName: "exclamationmark.triangle",
      titleText: "Доска недоступна", detail: detail, actions: [retry, reveal], warning: true)
    app.window.makeFirstResponder(retry)
  }

  private func installBoardPlaceholder(identifier: String, iconName: String, titleText: String,
                                       detail: String, actions buttons: [ModernButton], warning: Bool) {
    let placeholder = NSView()
    placeholder.wantsLayer = true
    placeholder.layer?.backgroundColor = ModernPalette.canvas.cgColor
    placeholder.identifier = NSUserInterfaceItemIdentifier(identifier)
    let icon = NSImageView(image: NSImage(systemSymbolName: iconName, accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = warning ? .systemOrange : ModernPalette.accent
    let title = NSTextField(labelWithString: titleText)
    title.font = .systemFont(ofSize: 17, weight: .semibold)
    title.identifier = NSUserInterfaceItemIdentifier("emptyScopeTitle")
    title.alignment = .center
    let message = NSTextField(wrappingLabelWithString: detail)
    message.font = .systemFont(ofSize: 12)
    message.textColor = .secondaryLabelColor
    message.alignment = .center
    let actions = NSStackView(views: buttons); actions.orientation = .horizontal; actions.spacing = 8
    let stack = NSStackView(views: [icon, title, message, actions])
    stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    placeholder.addSubview(stack)
    placeholder.translatesAutoresizingMaskIntoConstraints = false
    main.addSubview(placeholder, positioned: .above, relativeTo: main.body)
    NSLayoutConstraint.activate([
      placeholder.topAnchor.constraint(equalTo: main.body.topAnchor),
      placeholder.bottomAnchor.constraint(equalTo: main.body.bottomAnchor),
      placeholder.leadingAnchor.constraint(equalTo: main.body.leadingAnchor),
      placeholder.trailingAnchor.constraint(equalTo: main.body.trailingAnchor),
      stack.centerXAnchor.constraint(equalTo: placeholder.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: placeholder.centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: placeholder.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: placeholder.trailingAnchor, constant: -22),
      message.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
      icon.widthAnchor.constraint(equalToConstant: 28),
      icon.heightAnchor.constraint(equalToConstant: 28),
    ])
    boardUnavailableView = placeholder
    updateEditorChrome()
  }

  @objc private func retryUnavailableBoard() { showSavedCanvasMode(for: app.currentURL) }
  @objc private func revealUnavailableBoard() {
    if let note = app.currentURL { NSWorkspace.shared.activateFileViewerSelecting([note]) }
  }

  @objc func exportFreeCanvasNote() {
    guard !app.saveInProgress else { app.status.stringValue = "Дождись завершения сохранения…"; return }
    guard !app.quickMode, app.currentDocumentKind == .board, let note = app.currentURL, let id = try? FreeCanvasStore.id(for: note) else {
      app.showError("Сначала открой доску.")
      return
    }
    canvasBoard?.finishEditing()
    guard flushPendingCanvases() else { return }
    if app.dirty {
      guard app.saveCurrent(preservingExistingFile: true) else { return }
    }
    let panel = NSOpenPanel()
    panel.title = "Куда сохранить доску?"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.canDownloadUbiquitousContents = false
    panel.prompt = "Экспортировать"
    guard panel.runModal() == .OK, let directory = panel.url else { return }
    do {
      let result = try FreeCanvasStore(root: app.root).exportNote(note, id: id, to: directory)
      NSWorkspace.shared.activateFileViewerSelecting([result])
    } catch { app.showError("Не удалось экспортировать доску: " + error.localizedDescription) }
  }

  @objc func showRegularNote() {
    guard app.currentDocumentKind != .board, !isEmptyBoardScopeVisible else {
      canvasBoard?.focusCanvas()
      return
    }
    if isStandardPlanningVisible { recordActiveNote() }
    let id = canvasBoardID
    if let id { app.defaults.set(false, forKey: canvasPreference(id, "visible")) }
    closeCanvas(preserveCurrentNote: true)
    // Finishing inline text may fail to write the board. The pending copy is
    // retained by the existing root/ID queue; the text view must not imply it
    // is already safe on disk just because the canvas is no longer visible.
    if let id, unsavedCanvasDocuments[app.root]?[id] != nil {
      app.status.stringValue = "Доска не сохранена"
    }
    if app.mode.selectedSegment == 0 { app.window.makeFirstResponder(app.editor) }
  }

  private func openCanvas(_ id: UUID) {
    if canvasBoard != nil, canvasBoardID == id { return }
    let saved = suspendedCanvas
    closeCanvas()
    let store = FreeCanvasStore(root: app.root)
    do {
      let document: FreeCanvasDocument
      if let pending = unsavedCanvasDocuments[store.root]?[id] { document = pending }
      else { document = try store.load(id, requirePersisted: app.currentDocumentKind == .board) }
      // Do not replay an old view over a canvas that has changed on disk.
      // When it is unchanged, reuse the exact surface, not a loaded copy.
      if let saved, saved.root == store.root, saved.id == id,
         saved.board.documentSnapshot == document {
        let pending = unsavedCanvasDocuments[store.root]?[id] != nil
        saved.board.showSaveStatus(pending || app.dirty ? "Изменено · не сохранено" : "")
        installCanvas(saved.board, id: id)
        return
      }
      let viewport = app.defaults.data(forKey: canvasPreference(id, "viewport"))
        .flatMap { try? JSONDecoder().decode(FreeCanvasViewport.self, from: $0) } ?? FreeCanvasViewport()
      let board = FreeCanvasView(document: document, viewport: viewport, defaults: app.defaults,
        onChange: { [weak self] value in
          guard let self else { return }
          do {
            try store.save(value, id: id)
            self.unsavedCanvasDocuments[store.root]?[id] = nil
            self.canvasBoard?.showSaveStatus(self.app.dirty ? "Изменено · не сохранено" : "")
          } catch {
            self.unsavedCanvasDocuments[store.root, default: [:]][id] = value
            self.canvasBoard?.showSaveStatus("Изменено · не сохранено")
            self.app.showError("Доска не записалась на диск. Не закрывай приложение, пока не устранишь ошибку: " + error.localizedDescription)
          }
        }, onViewport: { [weak self] state in
          guard let self else { return }
          self.app.defaults.set(try? JSONEncoder().encode(state), forKey: self.canvasPreference(id, "viewport"))
        }, importImage: store.importImage, loadImage: store.loadImage, loadImageData: store.loadImageData)
      board.onUnchangedDraftFinished = { [weak self, weak board] in
        guard let self, let board else { return }
        if board.saveStatusText == "Изменено · не сохранено",
           !self.app.dirty, self.unsavedCanvasDocuments[store.root]?[id] == nil {
          board.showSaveStatus("")
        }
      }
      board.onSaveNote = { [weak self] in self?.app.saveNote() }
      board.allowsReturnToNote = false
      board.onBlankDoubleClick = { [weak self] in self?.maximize("editor") }
      installCanvas(board, id: id)
    } catch {
      showBoardUnavailable(error.localizedDescription)
    }
  }

  private func installCanvas(_ board: FreeCanvasView, id: UUID) {
    board.allowsReturnToNote = false
    board.translatesAutoresizingMaskIntoConstraints = false
    let body = main.body
    // The note editor must be a hidden sibling, not a live view behind the canvas.
    // Otherwise its tracking areas can still supply an I-beam over the board.
    main.addSubview(board, positioned: .above, relativeTo: body)
    NSLayoutConstraint.activate([
      board.topAnchor.constraint(equalTo: body.topAnchor),
      board.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      board.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      board.trailingAnchor.constraint(equalTo: body.trailingAnchor),
    ])
    app.cancelSidebarHover()
    canvasBoard = board
    canvasBoardID = id
    updateEditorChrome()
    activatePanel(containing: board)
    board.focusCanvas()
  }

  func flushPendingCanvases() -> Bool {
    for (root, documents) in unsavedCanvasDocuments {
      var pending = documents
      for (id, document) in documents {
        do {
          try FreeCanvasStore(root: root).save(document, id: id)
          pending[id] = nil
        } catch {
          unsavedCanvasDocuments[root] = pending
          app.showError("Не удалось сохранить доску. Приложение пока не закрыто: " + error.localizedDescription)
          return false
        }
      }
      unsavedCanvasDocuments[root] = nil
    }
    return true
  }

  func closeCanvas(preserveCurrentNote: Bool = false) {
    boardUnavailableView?.removeFromSuperview()
    boardUnavailableView = nil
    if !preserveCurrentNote { suspendedCanvas = nil }
    guard let exiting = canvasBoard else {
      canvasBoardID = nil
      updateEditorChrome()
      return
    }
    exiting.prepareForNavigation()
    if preserveCurrentNote, let id = canvasBoardID {
      suspendedCanvas = SuspendedNoteCanvas(root: app.root, id: id, board: exiting)
    }
    // Lay out the destination under the canvas before uncovering it.
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      context.allowsImplicitAnimation = false
      canvasBoard = nil
      canvasBoardID = nil
      updateEditorChrome()
      main.layoutSubtreeIfNeeded()
      exiting.removeFromSuperview()
    }
  }
}
