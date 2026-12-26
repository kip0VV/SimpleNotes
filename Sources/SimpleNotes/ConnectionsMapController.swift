import Cocoa
import Darwin

struct ConnectionsMapExportResult {
  let destination: URL
  let copiedNotes: Int
  let missingNotes: [UUID]
  let warnings: [String]
}

/// A package is a new library folder, not the existing Markdown-only export.
/// UUIDs and actual source files remain intact; unavailable targets are kept in
/// the composition and listed in a small report, never replaced by guessed files.
enum ConnectionsMapExport {
  static func write(record: ConnectionsMapRecord, root: URL, destination: URL,
                    resolve: (UUID) -> URL?) throws -> ConnectionsMapExportResult {
    let fm = FileManager.default
    let logicalRoot = root.standardizedFileURL
    let root = logicalRoot.resolvingSymlinksInPath()
    let requested = destination.standardizedFileURL
    let parent = requested.deletingLastPathComponent().resolvingSymlinksInPath()
    let destination = parent.appendingPathComponent(requested.lastPathComponent, isDirectory: true)
    guard !destination.path.hasPrefix(root.path + "/"), destination.path != root.path,
      !fm.fileExists(atPath: destination.path) else { throw ConnectionsMapError.inaccessible }
    let stage = parent.appendingPathComponent(".simplenotes-map-export-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    var missing: [UUID] = [], warnings: [String] = [], copied = 0
    var seen = Set<UUID>()
    var queue = record.document.cards.map(\.noteID)
    var relations: [NoteAttachment] = []
    do {
      let relationIndex = Dictionary(grouping: try AttachmentStore(root: root).all().filter { $0.source.kind == .note },
        by: { $0.source.id })
      var cursor = 0
      while cursor < queue.count {
        let id = queue[cursor]; cursor += 1
        guard seen.insert(id).inserted else { continue }
        let adjacent = relationIndex[id] ?? []
        relations.append(contentsOf: adjacent)
        queue.append(contentsOf: adjacent.map(\.target))
      }
    } catch { throw error }
    seen.removeAll()
    for id in queue where seen.insert(id).inserted {
      guard let url = resolve(id), NoteLinkIdentity.containedRegularNote(url, root: logicalRoot) else {
        missing.append(id); continue
      }
      let source = url.standardizedFileURL.resolvingSymlinksInPath()
      guard source.path.hasPrefix(root.path + "/"),
        let raw = try? String(contentsOf: source, encoding: .utf8),
        (try? NoteLinkIdentity.read(from: raw)) == id else {
        missing.append(id); continue
      }
      let boardOnly = NoteLinkIdentity.documentKind(from: raw) == .board
      // Snapshot the sketch identity before copying the real note. If it
      // changes during export, report instead of attaching unrelated assets.
      let originalCanvasID: UUID?
      do { originalCanvasID = try FreeCanvasStore.id(for: source) }
      catch { originalCanvasID = nil; warnings.append("Не удалось прочитать идентификатор наброска «" + source.lastPathComponent + "».") }
      // Separated source notes retain a local recovery xattr and drawing,
      // not a hybrid user-facing document. Export the text alone; only a
      // separately selected Board exports that drawing. Pending migration
      // keeps the legacy backup so the recipient can recover it safely.
      let recoveryOnly: Bool
      if !boardOnly, originalCanvasID != nil {
        recoveryOnly = try LegacyCanvasSeparation.isCompleted(source: source, root: root)
      } else { recoveryOnly = false }
      let relative = String(source.path.dropFirst(root.path.count + 1))
      let target = stage.appendingPathComponent(relative)
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try fm.copyItem(at: source, to: target)
      guard try String(contentsOf: target, encoding: .utf8) == raw else { throw ConnectionsMapError.conflict }
      copied += 1
      if recoveryOnly {
        guard try FreeCanvasStore.id(for: source) == originalCanvasID else { throw ConnectionsMapError.conflict }
        if removexattr(target.path, FreeCanvasStore.attribute, XATTR_NOFOLLOW) != 0, errno != ENOATTR {
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: target.path])
        }
        continue
      }
      do {
        guard try FreeCanvasStore.id(for: source) == originalCanvasID else { throw ConnectionsMapError.conflict }
        if let canvasID = originalCanvasID {
          let copiedID = try FreeCanvasStore.id(for: target)
          guard copiedID == nil || copiedID == canvasID else { throw ConnectionsMapError.conflict }
          if copiedID == nil { try FreeCanvasStore.setID(canvasID, on: target) }
          let original = FreeCanvasStore(root: root), exported = FreeCanvasStore(root: stage)
          let canvas = try original.load(canvasID, requirePersisted: true)
          try exported.save(canvas, id: canvasID)
          let folder = stage.appendingPathComponent(".simplenotes-canvases/images", isDirectory: true)
          var imageIDs = Set<UUID>()
          for object in canvas.objects {
            guard let imageID = object.imageID, imageIDs.insert(imageID).inserted else { continue }
            if let bytes = original.loadImageData(imageID) {
              try fm.createDirectory(at: folder, withIntermediateDirectories: true)
              let asset = folder.appendingPathComponent(imageID.uuidString + ".png")
              if !fm.fileExists(atPath: asset.path) { try bytes.write(to: asset, options: .withoutOverwriting) }
            } else { warnings.append("Нет изображения \(imageID.uuidString), заметка «\(source.lastPathComponent)».") }
          }
        } else if boardOnly {
          warnings.append("Не найден рисунок доски «" + source.lastPathComponent + "». Файл доски сохранён, полотно недоступно.")
        }
      } catch {
        warnings.append("Не удалось полностью экспортировать набросок «\(source.lastPathComponent)»: \(error.localizedDescription)")
      }
    }
    // Preserve exactly the reachable note→note attachment metadata. An
    // unavailable target remains a broken relation in the exported library;
    // task/date-card relations belong to other planning tools and are omitted.
    let attachments = AttachmentStore(root: stage)
    for relation in relations {
      try attachments.add(source: relation.source, target: relation.target,
        sourceTitle: relation.sourceTitle, targetTitle: relation.targetTitle)
    }
    // Markdown links are separate from attachments and never implicitly expand
    // an export. Report real unresolved destinations using the existing parser.
    if let url = Bundle.main.url(forResource: "markdown-it.min", withExtension: "js") {
      do {
        let script = try String(contentsOf: url, encoding: .utf8)
        let plugins = try ["markdown-math", "note-colors"].compactMap { name in
          try Bundle.main.url(forResource: name, withExtension: "js").map { try String(contentsOf: $0, encoding: .utf8) }
        }
        var scanner = NoteIndexScanner(root: stage, order: [:], cache: [:])
        let graph = try NoteLinkGraph(root: stage, nodes: scanner.scan(), markdownScript: script, pluginScripts: plugins)
        for source in graph.nodes {
          for unavailable in graph.unresolvedDetails(from: source) {
            warnings.append("Markdown-ссылка из «" + source.lastPathComponent + "» недоступна: " +
              (unavailable.label ?? unavailable.id.uuidString) + " (UUID " + unavailable.id.uuidString + ").")
          }
        }
      } catch { warnings.append("Не удалось проверить Markdown-ссылки: " + error.localizedDescription) }
    } else { warnings.append("Markdown-ссылки не проверены: недоступен встроенный анализатор.") }
    let store = ConnectionsMapStore(root: stage)
    try store.save(ConnectionsMapCatalog(maps: [record]), expected: nil)
    var report = ["Карта: " + record.name, "Заметок: \(copied)"]
    if !missing.isEmpty { report += ["Недоступные заметки (UUID):"] + missing.map(\.uuidString) }
    report += warnings
    try Data(report.joined(separator: "\n").utf8).write(
      to: store.folder.appendingPathComponent("export-summary.txt"), options: .withoutOverwriting)
    guard renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: destination.path])
    }
    return ConnectionsMapExportResult(destination: destination, copiedNotes: copied, missingNotes: missing, warnings: warnings)
  }
}

struct ConnectionsMapCardPresentation {
  let title: String
  let available: Bool
  var kind: NoteDocumentKind = .note
  var kindLabel: String { kind == .board ? "Доска" : "Заметка" }
}

final class ConnectionsMapCanvas: NSView {
  private enum Gesture {
    case move(UUID, start: CGPoint, original: CGPoint)
    case connect(UUID)
    case pan(start: CGPoint, original: CGPoint)
  }
  private let cardSize = CGSize(width: 188, height: 64)
  private var gesture: Gesture?
  private var draggedPosition: CGPoint?
  private var pointer = CGPoint.zero
  private var viewportWork: DispatchWorkItem?
  private var presentation: [UUID: ConnectionsMapCardPresentation] = [:]
  private(set) var document = ConnectionsMapDocument()
  private var cardsByID: [UUID: ConnectionsMapCard] = [:]
  private(set) var viewport = ConnectionsMapViewport()
  private(set) var selectedCard: UUID?
  private(set) var selectedEdge: UUID?
  private(set) var connectionSource: UUID?
  var onMove: ((UUID, CGPoint) -> Bool)?
  var onConnect: ((UUID, UUID) -> Bool)?
  var onViewport: ((ConnectionsMapViewport) -> Bool)?
  var onOpen: ((UUID) -> Void)?
  var onDelete: (() -> Void)?
  var onSelection: (() -> Void)?
  override var isFlipped: Bool { true }
  override var wantsDefaultClipping: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = NSUserInterfaceItemIdentifier("connectionsMapCanvas")
    wantsLayer = true; layer?.masksToBounds = true
    setAccessibilityIdentifier("connectionsMapCanvas")
    setAccessibilityLabel("Карта заметок")
    setAccessibilityHelp("Tab выбирает карточку, Return открывает её, Delete убирает с карты. Соединения можно создавать за круглую ручку справа.")
  }
  required init?(coder: NSCoder) { nil }
  deinit { viewportWork?.cancel() }

  func install(document: ConnectionsMapDocument, presentation: [UUID: ConnectionsMapCardPresentation], resetViewport: Bool = false) {
    self.document = document; self.presentation = presentation
    cardsByID = Dictionary(document.cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    if resetViewport || viewportWork == nil { viewport = document.viewport }
    if selectedCard.map({ id in !document.cards.contains { $0.id == id } }) == true { selectedCard = nil }
    if selectedEdge.map({ id in !document.edges.contains { $0.id == id } }) == true { selectedEdge = nil }
    if connectionSource.map({ id in !document.cards.contains { $0.id == id } }) == true { connectionSource = nil }
    updateSelection()
    needsDisplay = true
  }
  func selectCard(_ id: UUID?) { selectedCard = id; selectedEdge = nil; updateSelection() }
  func selectEdge(_ id: UUID?) { selectedEdge = id; selectedCard = nil; updateSelection() }
  private func updateSelection() {
    setAccessibilityValue(selectedCard.flatMap { card in document.cards.first { $0.id == card } }
      .flatMap { card in presentation[card.noteID].map { $0.title + " · " + $0.kindLabel } }
      ?? (selectedEdge != nil ? "Соединение" : "Нет выделения"))
    onSelection?(); needsDisplay = true
  }
  func worldPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: (point.x - viewport.offset.x) / viewport.zoom,
      y: (point.y - viewport.offset.y) / viewport.zoom)
  }
  /// Keep newly added documents nearby and readable, without moving any
  /// existing cards. Prefer a completely visible free slot at the current
  /// zoom, then a nearby free slot if this viewport is already full.
  func suggestedPosition() -> CGPoint {
    let center = worldPoint(CGPoint(x: bounds.midX, y: bounds.midY))
    let origin = CGPoint(x: center.x-cardSize.width/2, y: center.y-cardSize.height/2)
    let visible = CGRect(origin: worldPoint(bounds.origin),
      size: CGSize(width: bounds.width/viewport.zoom, height: bounds.height/viewport.zoom))
    let occupied = document.cards.map { CGRect(origin: $0.position, size: cardSize).insetBy(dx: -16, dy: -16) }
    let step = CGSize(width: cardSize.width + 32, height: cardSize.height + 32)
    func slot(_ dx: Int, _ dy: Int) -> CGRect {
      CGRect(origin: CGPoint(x: origin.x+CGFloat(dx)*step.width, y: origin.y+CGFloat(dy)*step.height), size: cardSize)
    }
    var candidates = [slot(0,0)]
    for ring in 1...8 {
      candidates += [slot(ring,0),slot(-ring,0),slot(0,ring),slot(0,-ring)]
      for dy in -ring...ring {
        for dx in -ring...ring where dx != 0 && dy != 0 && max(abs(dx),abs(dy)) == ring {
          candidates.append(slot(dx,dy))
        }
      }
    }
    func free(_ candidate: CGRect) -> Bool { !occupied.contains { $0.intersects(candidate) } }
    if let candidate = candidates.first(where: { visible.contains($0) && free($0) }) { return candidate.origin }
    if let candidate = candidates.first(where: free) { return candidate.origin }
    // Bounded search: a point beyond the rightmost card's padded extent is
    // guaranteed empty, even on an unusually densely populated map.
    let right = occupied.map(\.maxX).max() ?? origin.x
    return CGPoint(x: right+16, y: origin.y)
  }
  private func viewPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x * viewport.zoom + viewport.offset.x,
      y: point.y * viewport.zoom + viewport.offset.y)
  }
  func cardRect(id: UUID) -> CGRect? {
    guard let card = cardsByID[id] else { return nil }
    let position: CGPoint
    if case .move(let dragged, _, _) = gesture, dragged == id, let draggedPosition { position = draggedPosition }
    else { position = card.position }
    return CGRect(origin: viewPoint(position),
      size: CGSize(width: cardSize.width * viewport.zoom, height: cardSize.height * viewport.zoom))
  }
  func outHandle(id: UUID) -> CGPoint? { cardRect(id: id).map { CGPoint(x: $0.maxX, y: $0.midY) } }
  func inHandle(id: UUID) -> CGPoint? { cardRect(id: id).map { CGPoint(x: $0.minX, y: $0.midY) } }
  private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
  private func card(at point: CGPoint) -> UUID? {
    document.cards.reversed().first { cardRect(id: $0.id)?.contains(point) == true }?.id
  }
  private func handle(at point: CGPoint, output: Bool) -> UUID? {
    document.cards.reversed().first { card in
      guard let p = output ? outHandle(id: card.id) : inHandle(id: card.id) else { return false }
      return hypot(p.x - point.x, p.y - point.y) <= 11
    }?.id
  }
  private func edge(at point: CGPoint) -> UUID? {
    document.edges.reversed().first { edge in
      guard let a = outHandle(id: edge.source), let b = inHandle(id: edge.target) else { return false }
      let dx = b.x-a.x, dy = b.y-a.y, length = dx*dx+dy*dy
      guard length > 0 else { return false }
      let t = min(1, max(0, ((point.x-a.x)*dx+(point.y-a.y)*dy)/length))
      return hypot(point.x-(a.x+t*dx), point.y-(a.y+t*dy)) <= 7
    }?.id
  }
  private func connect(_ source: UUID, _ target: UUID) {
    guard source != target else { return }
    _ = onConnect?(source, target)
    connectionSource = nil; needsDisplay = true
  }
  func beginConnection() {
    guard let selectedCard else { return }
    connectionSource = selectedCard; needsDisplay = true; updateSelection()
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    let p = point(event); pointer = p
    if let source = connectionSource, let target = card(at: p), source != target {
      connect(source, target); return
    }
    if let id = handle(at: p, output: true) {
      selectCard(id); gesture = .connect(id); needsDisplay = true; return
    }
    if let id = card(at: p) {
      selectCard(id)
      if event.clickCount >= 2 { onOpen?(id); return }
      if let original = document.cards.first(where: { $0.id == id })?.position {
        gesture = .move(id, start: p, original: original)
      }
    } else if let id = edge(at: p) {
      selectEdge(id)
    } else {
      connectionSource = nil; selectCard(nil)
      gesture = .pan(start: p, original: viewport.offset)
    }
  }
  override func mouseDragged(with event: NSEvent) {
    let p = point(event); pointer = p
    switch gesture {
    case .move(_, let start, let original):
      draggedPosition = CGPoint(x: original.x + (p.x-start.x)/viewport.zoom, y: original.y + (p.y-start.y)/viewport.zoom)
    case .pan(let start, let original):
      viewport.offset = CGPoint(x: original.x+p.x-start.x, y: original.y+p.y-start.y)
    case .connect, .none: break
    }
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    let p = point(event)
    let finished = gesture; gesture = nil
    switch finished {
    case .move(let id, _, _):
      if let position = draggedPosition { _ = onMove?(id, position) }
    case .connect(let id):
      if let target = handle(at: p, output: false) ?? card(at: p), target != id { connect(id, target) }
    case .pan: _ = flushViewport()
    case .none: break
    }
    draggedPosition = nil; needsDisplay = true
  }
  private func scheduleViewport() {
    viewportWork?.cancel()
    let work = DispatchWorkItem { [weak self] in _ = self?.flushViewport() }
    viewportWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
  }
  @discardableResult func flushViewport() -> Bool {
    viewportWork?.cancel(); viewportWork = nil
    guard viewport != document.viewport else { return true }
    let success = onViewport?(viewport) ?? false
    if !success { viewport = document.viewport; needsDisplay = true }
    return success
  }
  func zoom(by multiplier: CGFloat, around pivot: CGPoint? = nil, persist: Bool = true) {
    let pivot = pivot ?? CGPoint(x: bounds.midX, y: bounds.midY)
    let fixed = worldPoint(pivot)
    viewport.zoom = min(4, max(0.2, viewport.zoom * multiplier))
    viewport.offset = CGPoint(x: pivot.x-fixed.x*viewport.zoom, y: pivot.y-fixed.y*viewport.zoom)
    needsDisplay = true
    if persist { _ = flushViewport() } else { scheduleViewport() }
  }
  func fit() {
    guard !document.cards.isEmpty else { viewport = ConnectionsMapViewport(); _ = flushViewport(); needsDisplay = true; return }
    let extent = document.cards.reduce(CGRect.null) { $0.union(CGRect(origin: $1.position, size: cardSize)) }
    let z = max(0.2, min(1.5, (bounds.width - 80)/max(1, extent.width), (bounds.height - 80)/max(1, extent.height)))
    viewport.zoom = z; viewport.offset = CGPoint(x: bounds.midX-extent.midX*z, y: bounds.midY-extent.midY*z)
    _ = flushViewport(); needsDisplay = true
  }
  override func scrollWheel(with event: NSEvent) {
    if event.modifierFlags.contains(.command) {
      zoom(by: exp(-event.scrollingDeltaY * 0.012), around: point(event), persist: false)
    } else {
      viewport.offset.x += event.scrollingDeltaX
      viewport.offset.y += event.scrollingDeltaY
      needsDisplay = true; scheduleViewport()
    }
  }
  override func magnify(with event: NSEvent) {
    zoom(by: max(0.1, 1 + event.magnification), around: point(event), persist: false)
  }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 48: // Tab cycles real cards.
      let ids = document.cards.map(\.id)
      guard !ids.isEmpty else { return }
      let current = selectedCard.flatMap { ids.firstIndex(of: $0) } ?? -1
      let next = event.modifierFlags.contains(.shift) ? (current-1+max(2,ids.count)*2)%ids.count : (current+1)%ids.count
      selectCard(ids[next])
    case 36, 76:
      if let source = connectionSource, let target = selectedCard, source != target { connect(source, target) }
      else if let selectedCard { onOpen?(selectedCard) }
    case 51, 117: onDelete?()
    case 53: connectionSource = nil; gesture = nil; draggedPosition = nil; needsDisplay = true; updateSelection()
    default: super.keyDown(with: event)
    }
  }

  private func path(_ from: CGPoint, _ to: CGPoint, color: NSColor, dashed: Bool = false) {
    color.setStroke(); color.setFill()
    let line = NSBezierPath(); line.move(to: from); line.line(to: to); line.lineWidth = 1.8
    if dashed { line.setLineDash([5,4], count: 2, phase: 0) }
    line.stroke()
    let angle = atan2(to.y-from.y,to.x-from.x), size: CGFloat = 9
    let arrow = NSBezierPath()
    arrow.move(to: to)
    arrow.line(to: CGPoint(x: to.x-size*cos(angle-0.44), y: to.y-size*sin(angle-0.44)))
    arrow.line(to: CGPoint(x: to.x-size*cos(angle+0.44), y: to.y-size*sin(angle+0.44)))
    arrow.close(); arrow.fill()
  }
  override func draw(_ dirtyRect: NSRect) {
    ModernPalette.workspaceBackground.setFill(); dirtyRect.fill()
    let grid = max(18, 30 * viewport.zoom)
    let dx = viewport.offset.x.truncatingRemainder(dividingBy: grid)
    let dy = viewport.offset.y.truncatingRemainder(dividingBy: grid)
    ModernPalette.muted.withAlphaComponent(0.25).setFill()
    for x in stride(from: dx + floor((dirtyRect.minX-dx)/grid)*grid, through: dirtyRect.maxX, by: grid) {
      for y in stride(from: dy + floor((dirtyRect.minY-dy)/grid)*grid, through: dirtyRect.maxY, by: grid) {
        NSBezierPath(ovalIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)).fill()
      }
    }
    for edge in document.edges {
      guard let from = outHandle(id: edge.source), let to = inHandle(id: edge.target) else { continue }
      path(from, to, color: selectedEdge == edge.id ? ModernPalette.accent : ModernPalette.muted)
    }
    if case .connect(let source) = gesture, let from = outHandle(id: source) {
      path(from, pointer, color: ModernPalette.accent, dashed: true)
    }
    for card in document.cards {
      guard let rect = cardRect(id: card.id), rect.insetBy(dx: -10, dy: -10).intersects(dirtyRect) else { continue }
      let info = presentation[card.noteID] ?? ConnectionsMapCardPresentation(title: "Недоступная заметка", available: false)
      let selected = selectedCard == card.id || connectionSource == card.id
      let target = { if case .connect(let source) = gesture { return source != card.id && rect.insetBy(dx: -8, dy: -8).contains(pointer) }; return false }()
      let box = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
      ModernPalette.cardSurface.setFill(); box.fill()
      (selected || target ? ModernPalette.accent : info.available ? ModernPalette.line : NSColor.systemOrange).setStroke()
      box.lineWidth = selected || target ? 2 : 1; box.stroke()
      let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
      let titleFont = NSFont.systemFont(ofSize: max(7, min(22, 14*viewport.zoom)), weight: .medium)
      let detailsFont = NSFont.systemFont(ofSize: max(6, min(15, 11*viewport.zoom)))
      let padding = min(16, 12*viewport.zoom)
      let titleRect = CGRect(x: rect.minX+padding, y: rect.minY+max(2, 12*viewport.zoom),
        width: max(1, rect.width-2*padding), height: max(1, 20*viewport.zoom))
      (info.title as NSString).draw(in: titleRect, withAttributes: [.font: titleFont, .foregroundColor: ModernPalette.text, .paragraphStyle: paragraph])
      let detail = info.available ? info.kindLabel : "Не найдена · …" + String(card.noteID.uuidString.suffix(8))
      (detail as NSString).draw(in: CGRect(x: titleRect.minX, y: titleRect.maxY+2, width: titleRect.width,
        height: max(1, 15*viewport.zoom)), withAttributes: [.font: detailsFont,
        .foregroundColor: info.available ? ModernPalette.muted : NSColor.systemOrange, .paragraphStyle: paragraph])
      for center in [inHandle(id: card.id), outHandle(id: card.id)].compactMap({ $0 }) {
        let handle = NSBezierPath(ovalIn: CGRect(x: center.x-5,y: center.y-5,width:10,height:10))
        ModernPalette.cardSurface.setFill(); handle.fill()
        (selected || target ? ModernPalette.accent : ModernPalette.muted).setStroke(); handle.lineWidth = 1.5; handle.stroke()
      }
    }
  }
}

/// One controller owns one editable map session at a time. Additional windows
/// have independent session revisions; stale edits never overwrite live maps.
final class ConnectionsMapController: NSWindowController, NSWindowDelegate {
  let root: URL
  private let candidates: () -> [URL]
  private let ensureID: (URL) throws -> UUID
  private let resolve: (UUID) -> URL?
  private let openNote: (UUID) -> Bool
  private let exportResolver: (() throws -> (UUID) -> URL?)?
  private let prepareExport: (() throws -> Void)?
  private let store: ConnectionsMapStore
  private(set) var session: ConnectionsMapSession?
  private(set) var maps: [ConnectionsMapRecord] = []
  let canvas = ConnectionsMapCanvas()
  let content = NSView()
  private(set) var isHostedInWorkspace = false
  var canMountInWorkspace: Bool { window?.attachedSheet == nil && picker == nil }
  private var picker: NativeNoteLinkPicker?
  private var children: [ConnectionsMapController] = []
  private var onClosed: (() -> Void)?
  private let mapPicker = ModernPopUpButton(frame: .zero, pullsDown: false)
  private let status = NSTextField(labelWithString: "")
  private let zoomLabel = NSTextField(labelWithString: "100%")
  private var controls: [String: ModernButton] = [:]
  private var compactToolbar: Bool?
  private var stale = false
  private var messageIsError = false
  private var loadFailed = false
  private var selectedMapID: UUID?
  private var presentationCache: [UUID: ConnectionsMapCardPresentation] = [:]
  var currentMapID: UUID? { session?.record.id }

  init(root: URL, candidates: @escaping () -> [URL], ensureID: @escaping (URL) throws -> UUID,
       resolve: @escaping (UUID) -> URL?, openNote: @escaping (UUID) -> Bool,
       exportResolver: (() throws -> (UUID) -> URL?)? = nil,
       prepareExport: (() throws -> Void)? = nil) {
    self.root = root.standardizedFileURL
    self.candidates = candidates; self.ensureID = ensureID; self.resolve = resolve; self.openNote = openNote
    self.exportResolver = exportResolver; self.prepareExport = prepareExport
    store = ConnectionsMapStore(root: root)
    let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1020,height: 660),
      styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
    super.init(window: window)
    window.identifier = NSUserInterfaceItemIdentifier("connectionsMapWindow")
    window.title = "Граф связей · SimpleNotes"
    window.minSize = CGSize(width: 720,height: 430)
    window.isReleasedWhenClosed = false; window.delegate = self
    window.center()
    setup(window)
    canvas.onMove = { [weak self] id, position in self?.change { try $0.move(id, to: position) } ?? false }
    canvas.onConnect = { [weak self] a,b in self?.change { _ = try $0.connect(from:a,to:b) } ?? false }
    canvas.onViewport = { [weak self] viewport in self?.change { try $0.setViewport(viewport) } ?? false }
    canvas.onOpen = { [weak self] id in self?.openCard(id) }
    canvas.onDelete = { [weak self] in self?.removeSelected() }
    canvas.onSelection = { [weak self] in self?.refreshControls() }
  }
  required init?(coder: NSCoder) { nil }
  private func button(_ title: String, id: String, symbol: String? = nil, action: Selector,
                      role: ModernButton.Role = .plain) -> ModernButton {
    let button = ModernButton(title: title, target: self, action: action)
    button.identifier = NSUserInterfaceItemIdentifier(id); button.setAccessibilityIdentifier(id)
    button.setAccessibilityLabel(title); button.role = role; button.controlSize = .small
    if let symbol { button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading }
    controls[id] = button
    return button
  }
  private func setup(_ window: NSWindow) {
    let host = content
    host.identifier = NSUserInterfaceItemIdentifier("connectionsMapContent")
    host.wantsLayer = true; host.layer?.backgroundColor = ModernPalette.surface.cgColor
    window.contentView = host
    mapPicker.identifier = NSUserInterfaceItemIdentifier("connectionsMapPicker")
    mapPicker.setAccessibilityLabel("Выбрать карту"); mapPicker.target = self; mapPicker.action = #selector(selectFromPicker)
    mapPicker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let new = button("Новая карта", id: "connectionsMapNew", symbol:"plus",action:#selector(promptNewMap))
    let rename = button("Переименовать", id:"connectionsMapRename",action:#selector(promptRename))
    let other = button("Новое окно",id:"connectionsMapNewWindow",action:#selector(openAnotherWindow))
    let reload = button("Перечитать",id:"connectionsMapReload",symbol:"arrow.clockwise",action:#selector(reloadMap))
    let export = button("Экспорт",id:"connectionsMapExport",symbol:"square.and.arrow.up",action:#selector(promptExport))
    let removeMap = button("Удалить карту",id:"connectionsMapRemoveMap",action:#selector(promptRemoveMap),role:.danger)
    let top = NSStackView(views:[mapPicker,new,rename,other,reload,export,removeMap])
    top.orientation = .horizontal; top.spacing = ModernSpacing.controlGap; top.alignment = .centerY
    top.identifier = NSUserInterfaceItemIdentifier("connectionsMapTopBar")
    top.setAccessibilityElement(false)
    let add = button("Добавить на карту",id:"connectionsMapAdd",symbol:"plus",action:#selector(pickNote),role:.primary)
    let connect = button("Соединить",id:"connectionsMapConnect",symbol:"point.topleft.down.to.point.bottomright.curvepath",action:#selector(beginConnection))
    let open = button("Открыть",id:"connectionsMapOpen",action:#selector(openSelected))
    let delete = button("Убрать карточку",id:"connectionsMapDelete",action:#selector(removeSelected))
    let undo = button("",id:"connectionsMapUndo",symbol:"arrow.uturn.backward",action:#selector(undoMap))
    undo.setAccessibilityLabel("Отменить действие"); undo.keyEquivalent="z"; undo.keyEquivalentModifierMask=[.command]
    let redo = button("",id:"connectionsMapRedo",symbol:"arrow.uturn.forward",action:#selector(redoMap))
    redo.setAccessibilityLabel("Повторить действие"); redo.keyEquivalent="z"; redo.keyEquivalentModifierMask=[.command,.shift]
    let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
    let minus = button("−",id:"connectionsMapZoomOut",action:#selector(zoomOut))
    let plus = button("+",id:"connectionsMapZoomIn",action:#selector(zoomIn))
    let fit = button("Вместить",id:"connectionsMapFit",action:#selector(fitMap))
    zoomLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
    let bar = NSStackView(views:[add,connect,open,delete,undo,redo,spacer,minus,zoomLabel,plus,fit])
    bar.orientation = .horizontal; bar.spacing = ModernSpacing.controlGap; bar.alignment = .centerY
    bar.identifier = NSUserInterfaceItemIdentifier("connectionsMapToolsBar")
    bar.setAccessibilityElement(false)
    status.font = .systemFont(ofSize:12); status.textColor = ModernPalette.muted
    status.identifier = NSUserInterfaceItemIdentifier("connectionsMapStatus")
    status.lineBreakMode = .byTruncatingTail
    for view in [top,bar,canvas,status] {
      view.translatesAutoresizingMaskIntoConstraints = false; host.addSubview(view)
    }
    // NSLayoutAnchor top/bottom are logical directions even in an unflipped
    // AppKit host. Positive top/gaps, negative bottom inset: verified against
    // real window frames; explicit heights prevent stack collapse.
    NSLayoutConstraint.activate([
      top.topAnchor.constraint(equalTo:host.topAnchor,constant:ModernSpacing.md),
      top.leadingAnchor.constraint(equalTo:host.leadingAnchor,constant:ModernSpacing.md),
      top.trailingAnchor.constraint(equalTo:host.trailingAnchor,constant:-ModernSpacing.md),
      top.heightAnchor.constraint(equalToConstant:32),
      mapPicker.widthAnchor.constraint(greaterThanOrEqualToConstant:110),
      mapPicker.heightAnchor.constraint(equalToConstant:28),
      bar.topAnchor.constraint(equalTo:top.bottomAnchor,constant:ModernSpacing.sm),
      bar.leadingAnchor.constraint(equalTo:top.leadingAnchor),bar.trailingAnchor.constraint(equalTo:top.trailingAnchor),
      bar.heightAnchor.constraint(equalToConstant:32),
      zoomLabel.widthAnchor.constraint(equalToConstant:42),
      canvas.topAnchor.constraint(equalTo:bar.bottomAnchor,constant:ModernSpacing.sm),
      canvas.leadingAnchor.constraint(equalTo:host.leadingAnchor),canvas.trailingAnchor.constraint(equalTo:host.trailingAnchor),
      canvas.bottomAnchor.constraint(equalTo:status.topAnchor,constant:-ModernSpacing.sm),
      status.leadingAnchor.constraint(equalTo:top.leadingAnchor),status.trailingAnchor.constraint(equalTo:top.trailingAnchor),
      status.bottomAnchor.constraint(equalTo:host.bottomAnchor,constant:-8), status.heightAnchor.constraint(equalToConstant:18),
    ])
    for control in controls.values {
      control.setContentCompressionResistancePriority(.required, for: .horizontal)
      control.setContentHuggingPriority(.defaultHigh, for: .horizontal)
      control.heightAnchor.constraint(equalToConstant: 28).isActive = true
    }
    adaptToolbar(width: host.bounds.width)
  }

  /// Keep the common actions labeled at normal sizes. Narrow windows use
  /// existing, accessible icon controls for secondary actions, never hidden
  /// commands or zero-width arranged subviews.
  private func adaptToolbar(width: CGFloat) {
    let compact = width < 870
    guard compactToolbar != compact else { return }
    compactToolbar = compact
    let secondary: [(String, String, String?)] = [
      ("connectionsMapRename", "pencil", nil),
      ("connectionsMapNewWindow", "macwindow.badge.plus", nil),
      ("connectionsMapReload", "arrow.clockwise", "arrow.clockwise"),
      ("connectionsMapExport", "square.and.arrow.up", "square.and.arrow.up"),
      ("connectionsMapRemoveMap", "trash", nil),
      ("connectionsMapOpen", "arrow.up.right.square", nil),
      ("connectionsMapDelete", "xmark.circle", nil),
      ("connectionsMapFit", "arrow.up.left.and.arrow.down.right", nil),
    ]
    for (id, symbol, normalSymbol) in secondary {
      guard let button = controls[id] else { continue }
      let display = compact ? symbol : normalSymbol
      button.image = display.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
      button.imagePosition = compact ? .imageOnly : display == nil ? .noImage : .imageLeading
      button.toolTip = nil
      button.invalidateIntrinsicContentSize()
    }
  }

  func windowDidResize(_ notification: Notification) {
    if !isHostedInWorkspace { refreshHostedLayout() }
  }
  func refreshHostedLayout() {
    content.effectiveAppearance.performAsCurrentDrawingAppearance {
      content.layer?.backgroundColor = ModernPalette.surface.cgColor
      status.textColor = messageIsError ? .systemRed : ModernPalette.muted
    }
    adaptToolbar(width: content.bounds.width)
    canvas.needsDisplay = true
  }
  func applyTheme(owner: NSWindow) {
    window?.appearance = owner.effectiveAppearance
    refreshHostedLayout()
    children.forEach { $0.applyTheme(owner: owner) }
  }
  private func preparePresentation(owner: NSWindow?, mapID: UUID? = nil) {
    if let owner { window?.appearance = owner.effectiveAppearance }
    refreshCatalog()
    // Selecting the already-active map again would replace its session and
    // erase undo/redo history. Moving between surfaces retains this session.
    if let id = mapID ?? selectedMapID ?? maps.first?.id, session?.record.id != id { _ = selectMap(id) }
    else { refreshResolvedNotes() }
    if session == nil && maps.isEmpty && !loadFailed { message("Создай именованную карту, чтобы добавить заметки.") }
  }
  /// One live map content tree is reparented between the main workspace and
  /// its own window. Never steal the owner of an in-progress picker sheet.
  @discardableResult func mountInWorkspace(owner: NSWindow, target: NSView) -> Bool {
    guard let window, window.attachedSheet == nil, owner.attachedSheet == nil, picker == nil else { return false }
    if !isHostedInWorkspace {
      _ = canvas.flushViewport()
      preparePresentation(owner: owner)
      window.orderOut(nil)
      if window.contentView === content { window.contentView = NSView() }
      isHostedInWorkspace = true
    }
    if content.superview !== target { content.removeFromSuperview(); target.addSubview(content) }
    content.translatesAutoresizingMaskIntoConstraints = true
    content.autoresizingMask = [.width, .height]; content.frame = target.bounds
    refreshHostedLayout()
    return true
  }
  /// Return the same content to its window without opening either window.
  /// Caller decides whether an explicit detach should show it.
  func restoreStandalone(cancelPicker: Bool = false) -> Bool {
    guard let window else { return false }
    if !isHostedInWorkspace { return true }
    if cancelPicker { picker?.cancel(); picker = nil }
    guard picker == nil else { return false }
    _ = canvas.flushViewport()
    content.removeFromSuperview()
    content.translatesAutoresizingMaskIntoConstraints = true
    content.autoresizingMask = [.width, .height]
    window.contentView = content
    isHostedInWorkspace = false
    refreshHostedLayout()
    return true
  }
  func present(owner: NSWindow?, mapID: UUID? = nil) {
    guard restoreStandalone() else { return }
    preparePresentation(owner: owner, mapID: mapID)
    showWindow(nil)
    refreshHostedLayout()
    content.layoutSubtreeIfNeeded()
    window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(canvas)
  }
  private func message(_ text: String, error: Bool = false) {
    messageIsError = error
    status.stringValue = text; status.textColor = error ? .systemRed : ModernPalette.muted
    status.toolTip = text
  }
  private func refreshCatalog() {
    do {
      maps = try store.load().catalog.maps; loadFailed = false
      if let session, maps.first(where: { $0.id == session.record.id })?.revision != session.record.revision {
        stale = true; message("Карта изменена в другом окне. Перечитай её перед редактированием.",error:true)
      }
    } catch { loadFailed = true; message(error.localizedDescription,error:true) }
    rebuildPicker()
    refreshControls()
  }
  private func rebuildPicker() {
    mapPicker.removeAllItems()
    if maps.isEmpty { mapPicker.addItem(withTitle:"Нет карт") }
    for map in maps {
      mapPicker.addItem(withTitle:map.name)
      mapPicker.lastItem?.representedObject = map.id
    }
    if let id = selectedMapID, let item = mapPicker.itemArray.first(where:{ ($0.representedObject as? UUID) == id }) { mapPicker.select(item) }
  }
  @discardableResult func createMap(named name: String) -> Bool {
    guard !loadFailed, canvas.flushViewport() else { return false }
    do {
      let record = try store.create(name:name); refreshCatalog()
      return selectMap(record.id)
    } catch { message(error.localizedDescription,error:true); return false }
  }
  @discardableResult func selectMap(_ id: UUID) -> Bool {
    guard canvas.flushViewport() else { return false }
    do {
      session = try ConnectionsMapSession(root:root,mapID:id)
      selectedMapID=id; stale=false; loadFailed=false
      canvas.selectCard(nil); refreshCatalog(); refreshResolvedNotes(resetViewport:true)
      message("Карта «" + (session?.record.name ?? "") + "»")
      window?.title=(session?.record.name ?? "Карта заметок")+" · SimpleNotes"
      return true
    } catch { message(error.localizedDescription,error:true); return false }
  }
  @objc private func selectFromPicker() {
    if let id = mapPicker.selectedItem?.representedObject as? UUID, id != selectedMapID {
      if !selectMap(id) { rebuildPicker() }
    }
  }
  func askNewMapName() -> String? { askName(title: "Новая карта") }
  private func askName(title: String, value: String = "") -> String? {
    let alert=NSAlert(); alert.messageText=title
    let field=NSTextField(frame:NSRect(x:0,y:0,width:260,height:24)); field.stringValue=value; field.placeholderString="Название карты"
    alert.accessoryView=field; alert.addButton(withTitle:"Сохранить"); alert.addButton(withTitle:"Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return field.stringValue
  }
  @objc private func promptNewMap() { if let name=askName(title:"Новая карта") { _ = createMap(named:name) } }
  @objc private func promptRename() {
    guard let session, let name=askName(title:"Переименовать карту",value:session.record.name) else { return }
    _ = change { try $0.rename(name) }
    window?.title=(self.session?.record.name ?? "Карта заметок")+" · SimpleNotes"
  }
  @objc private func promptRemoveMap() {
    guard let session, canvas.flushViewport() else { return }
    let alert=NSAlert(); alert.messageText="Удалить карту «\(session.record.name)»?"
    alert.informativeText="Заметки и их Markdown-ссылки останутся без изменений."
    alert.addButton(withTitle:"Удалить карту"); alert.addButton(withTitle:"Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
      try store.remove(session.record); self.session=nil; selectedMapID=nil
      stale=false; refreshCatalog()
      if let id=maps.first?.id { _ = selectMap(id) } else { refreshResolvedNotes(resetViewport:true); message("Карта удалена. Заметки сохранены.") }
    } catch { mutationFailed(error) }
  }
  @objc private func openAnotherWindow() {
    guard let id=currentMapID else { return }
    let other=ConnectionsMapController(root:root,candidates:candidates,ensureID:ensureID,resolve:resolve,openNote:openNote,exportResolver:exportResolver,prepareExport:prepareExport)
    children.append(other)
    other.onClosed={ [weak self,weak other] in self?.children.removeAll { $0 === other } }
    other.present(owner:content.window ?? window,mapID:id)
  }
  @objc func reloadMap() {
    do {
      if let session { try session.reload() }
      stale=false; loadFailed=false; refreshCatalog()
      if session == nil, let id=maps.first?.id { _ = selectMap(id) }
      refreshResolvedNotes(resetViewport:true); message("Карта перечитана")
    } catch {
      session=nil; selectedMapID=nil; refreshCatalog()
      refreshResolvedNotes(resetViewport:true); message(error.localizedDescription,error:true)
    }
  }
  func refreshResolvedNotes() {
    refreshResolvedNotes(resetViewport:false)
    children.forEach { $0.refreshResolvedNotes() }
  }
  /// Called before switching library roots so no descendant keeps an old root
  /// presentation alive. Each window flushes its own pending viewport.
  func closeAll() {
    picker?.cancel(); picker = nil
    let descendants = children
    descendants.forEach { $0.closeAll() }
    children.removeAll()
    _ = canvas.flushViewport()
    _ = restoreStandalone(cancelPicker: true)
    window?.close()
  }
  private func refreshResolvedNotes(resetViewport:Bool, reResolve:Bool = true) {
    let ids = Set(session?.document.cards.map(\.noteID) ?? [])
    var info = reResolve ? [:] : presentationCache.filter { ids.contains($0.key) }
    for card in session?.document.cards ?? [] where info[card.noteID] == nil {
      if let url=resolve(card.noteID), NoteLinkIdentity.containedRegularNote(url,root:root),
        let raw = try? String(contentsOf: url, encoding: .utf8),
        (try? NoteLinkIdentity.read(from: raw)) == card.noteID {
        info[card.noteID]=ConnectionsMapCardPresentation(title:url.deletingPathExtension().lastPathComponent,
          available:true,kind:NoteLinkIdentity.documentKind(from:raw))
      } else {
        info[card.noteID]=ConnectionsMapCardPresentation(title:"Недоступная заметка",available:false)
      }
    }
    presentationCache = info
    canvas.install(document:session?.document ?? ConnectionsMapDocument(),presentation:info,resetViewport:resetViewport)
    refreshControls()
  }
  private func refreshControls() {
    let ready=session != nil && !stale && !loadFailed
    mapPicker.isEnabled = !maps.isEmpty && !loadFailed
    let ids=["connectionsMapAdd","connectionsMapRename","connectionsMapRemoveMap","connectionsMapConnect","connectionsMapDelete","connectionsMapUndo","connectionsMapRedo","connectionsMapFit","connectionsMapZoomIn","connectionsMapZoomOut"]
    for id in ids { controls[id]?.isEnabled=ready }
    controls["connectionsMapNew"]?.isEnabled = !loadFailed
    controls["connectionsMapNewWindow"]?.isEnabled = session != nil && !loadFailed
    controls["connectionsMapExport"]?.isEnabled = ready
    controls["connectionsMapUndo"]?.isEnabled=ready && session?.canUndo == true
    controls["connectionsMapRedo"]?.isEnabled=ready && session?.canRedo == true
    controls["connectionsMapConnect"]?.isEnabled=ready && canvas.selectedCard != nil
    controls["connectionsMapDelete"]?.isEnabled=ready && (canvas.selectedCard != nil || canvas.selectedEdge != nil)
    controls["connectionsMapDelete"]?.title=canvas.selectedEdge == nil ? "Убрать карточку" : "Убрать соединение"
    controls["connectionsMapDelete"]?.setAccessibilityLabel(controls["connectionsMapDelete"]?.title ?? "")
    controls["connectionsMapOpen"]?.isEnabled=canvas.selectedCard != nil
    zoomLabel.stringValue="\(Int((canvas.viewport.zoom*100).rounded()))%"
  }
  private func mutationFailed(_ error: Error) {
    if let mapError=error as? ConnectionsMapError, case .conflict = mapError { stale=true }
    message(error.localizedDescription,error:true)
    refreshResolvedNotes(resetViewport:true)
  }
  @discardableResult private func change(_ operation:(ConnectionsMapSession)throws->Void) -> Bool {
    guard let session,!stale,!loadFailed else { return false }
    do {
      try operation(session); refreshCatalog(); refreshResolvedNotes(resetViewport:false,reResolve:false)
      if !stale { message("Сохранено") }
      return true
    }
    catch { mutationFailed(error); return false }
  }
  @objc private func pickNote() {
    guard session != nil,!stale, let window=content.window,picker==nil else { return }
    let picker=NativeNoteLinkPicker(owner:window,candidates:candidates(),current:nil,root:root,title:"Добавить документ на карту",confirmTitle:"Добавить",emptyTitle:"В библиотеке пока нет документов") { [weak self] url in
      guard let self else{return}; self.picker=nil
      if let url { _=self.addNote(url) }
    }
    self.picker=picker; picker.present()
  }
  /// Explicit library intent selects the named map. Reuse its current undo
  /// session when it is still fresh, but reload a stale window explicitly
  /// before adding to avoid replacing somebody else's intervening edits.
  @discardableResult func addVerifiedDocument(_ noteID: UUID, toMap id: UUID) -> Bool {
    refreshCatalog()
    guard !loadFailed else { return false }
    if session?.record.id != id || stale { guard selectMap(id) else { return false } }
    guard canvas.flushViewport() else { return false }
    return insertNoteIdentity(noteID)
  }
  @discardableResult func addVerifiedDocument(_ noteID: UUID, toNewMapNamed name: String) -> Bool {
    guard createMap(named: name) else { return false }
    return insertNoteIdentity(noteID)
  }
  @discardableResult func addNote(_ url: URL, at position: CGPoint? = nil) -> Bool {
    guard session != nil,!stale,!loadFailed,NoteLinkIdentity.containedRegularNote(url,root:root),canvas.flushViewport() else { return false }
    do { return insertNoteIdentity(try ensureID(url), at: position) }
    catch { mutationFailed(error); return false }
  }
  private func insertNoteIdentity(_ id: UUID, at position: CGPoint? = nil) -> Bool {
    if let existing = session?.document.cards.first(where: { $0.noteID == id }) {
      canvas.selectCard(existing.id)
      message("Документ уже на этой карте")
      return true
    }
    let p=position ?? canvas.suggestedPosition()
    var added:UUID?
    let success=change{ added=try $0.add(noteID:id,at:p) }
    if success { canvas.selectCard(added) }
    return success
  }
  private func openCard(_ card:UUID) {
    guard let note=session?.document.cards.first(where:{$0.id==card})?.noteID else{return}
    guard canvas.flushViewport() else{return}
    let wasHosted = isHostedInWorkspace
    if openNote(note) { if !wasHosted { window?.close() } }
    else { message("Заметка недоступна или её открытие отменено.",error:true) }
  }
  @objc private func openSelected(){if let id=canvas.selectedCard {openCard(id)}}
  @objc private func beginConnection(){canvas.beginConnection();message("Выбери другую карточку или перетащи круглую ручку справа.")}
  @objc func removeSelected(){
    if let id=canvas.selectedEdge {_=change{try $0.remove(edge:id)}}
    else if let id=canvas.selectedCard {_=change{try $0.remove(card:id)}}
  }
  @objc func undoMap(){_=change{try $0.undo()}}
  @objc func redoMap(){_=change{try $0.redo()}}
  @objc private func zoomIn(){canvas.zoom(by:1.2)}
  @objc private func zoomOut(){canvas.zoom(by:1/1.2)}
  @objc private func fitMap(){canvas.fit()}
  @objc private func promptExport(){
    guard let record=session?.record,!stale,canvas.flushViewport() else{return}
    let panel=NSSavePanel(); panel.title="Экспорт карты и заметок"
    panel.nameFieldStringValue=record.name.replacingOccurrences(of:"/",with:"-")
    panel.message="Будет создана новая папка. Существующие файлы не перезаписываются."
    guard panel.runModal() == .OK,let destination=panel.url else{return}
    do {
      let result=try exportMap(to:destination)
      message("Экспортировано заметок: \(result.copiedNotes) · Недоступно: \(result.missingNotes.count)"+(result.warnings.isEmpty ? "" : " · Есть предупреждения"),error:!result.missingNotes.isEmpty || !result.warnings.isEmpty)
    } catch {message(error.localizedDescription,error:true)}
  }
  @discardableResult func exportMap(to destination:URL)throws->ConnectionsMapExportResult{
    guard !stale, canvas.flushViewport(), let record = session?.record,
      try store.load().catalog.maps.first(where: { $0.id == record.id })?.revision == record.revision
    else { throw ConnectionsMapError.conflict }
    try prepareExport?()
    let snapshotResolver = try exportResolver?() ?? resolve
    return try ConnectionsMapExport.write(record:record,root:root,destination:destination,resolve:snapshotResolver)
  }
  func windowShouldClose(_ sender:NSWindow)->Bool { picker?.cancel(); _=canvas.flushViewport();return true }
  func windowWillClose(_ notification:Notification){ picker?.cancel(); picker=nil; onClosed?() }
}
