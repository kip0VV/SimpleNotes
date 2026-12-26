import Cocoa
import CoreText
import ImageIO

enum NativeHomeAction {
  case capture(String), search(String), settings, notes, plan, taskBoard, openMap, sketchFilter, openBoardScope
  case continueNote(URL), resume, openSketch(URL), createSketch, insertLink(URL?)
}

struct NativeHomePlanPreview {
  let day: String
  let time: String
  let text: String
  var readableDay: String {
    guard let date = DayPlanCalendar.date(for: day) else { return "Дата уточняется" }
    let calendar = DayPlanCalendar.calendar
    if calendar.isDateInToday(date) { return "Сегодня" }
    if calendar.isDateInTomorrow(date) { return "Завтра" }
    return DayPlanCalendar.label(date, template: "d MMM")
  }
}

private struct HomeNotePreview {
  let url: URL
  let snippet: String
  let modified: Date
  var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Read-only snapshot. Canvas identity is never allocated by home navigation.
private struct HomeSketchEntry {
  let url: URL
  let id: UUID
  var name: String { url.deletingPathExtension().lastPathComponent }
}

private struct HomeSketchResult {
  var entries: [HomeSketchEntry] = []
  var thumbnail: CGImage?
  var thumbnailName: String?
  var thumbnailObjectCount: Int?
  var errors = 0
}

private enum HomeThumbnail {
  // A bounded representative thumbnail, not another live canvas/editor.
  static func make(document: FreeCanvasDocument, store: FreeCanvasStore, background: CGColor,
                   foreground: CGColor) -> CGImage? {
    guard !document.objects.isEmpty else { return nil }
    let width = 560, height = 152
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    struct Ink {
      var object: FreeCanvasObject
      var path: CGPath?
      var bounds: CGRect
    }
    // Sample bounded object/point counts, preserving first and last points.
    let objects = document.objects
    let step = max(1, Int(ceil(Double(objects.count) / 256)))
    let items: [Ink] = stride(from: 0, to: objects.count, by: step).compactMap { i in
      var row = objects[i]
      guard row.width.isFinite, row.width > 0 else { return nil }
      if row.points.count > 384 {
        let interval = max(1, Int(ceil(Double(row.points.count) / 384)))
        let allPoints = row.points
        row.points = stride(from: 0, to: allPoints.count, by: interval).map { allPoints[$0] }
        if let last = allPoints.last, row.points.last != last { row.points.append(last) }
      }
      guard row.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
      if let contour = row.cutContour,
         contour.count > 4096 || !contour.allSatisfy({ $0.points.allSatisfy { $0.x.isFinite && $0.y.isFinite } }) {
        return nil
      }
      let path = row.inkArea()
      let bounds = path?.boundingBoxOfPath ?? row.frame
      guard !bounds.isNull, !bounds.isInfinite, bounds.width.isFinite, bounds.height.isFinite,
        bounds.minX.isFinite, bounds.minY.isFinite, bounds.width >= 0, bounds.height >= 0 else { return nil }
      return Ink(object: row, path: path, bounds: bounds)
    }
    guard !items.isEmpty else { return nil }
    let bounds = items.reduce(CGRect.null) { $0.union($1.bounds) }
    guard !bounds.isInfinite, bounds.width.isFinite, bounds.height.isFinite else { return nil }
    let scale = min(CGFloat(width - 28) / max(1, bounds.width), CGFloat(height - 24) / max(1, bounds.height))
    guard scale.isFinite, scale > 0 else { return nil }
    // Never recolor or invent strokes to fill a card. If the true scale and
    // colors cannot communicate anything at thumbnail size, use real name
    // and object count instead. A dark-on-dark sketch remains intact on disk.
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    func rgba(_ color: CGColor) -> [CGFloat] {
      color.converted(to: srgb, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
    }
    func luminance(_ components: [CGFloat]) -> CGFloat {
      func linear(_ value: CGFloat) -> CGFloat {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(components[0]) + 0.7152 * linear(components[1]) + 0.0722 * linear(components[2])
    }
    let bg = rgba(background)
    func visible(_ color: CGColor) -> Bool {
      let ink = rgba(color), opacity = min(1, max(0, ink[3]))
      let mixed = (0..<3).map { ink[$0] * opacity + bg[$0] * (1 - opacity) }
      let a = luminance(mixed), b = luminance(bg)
      return (max(a, b) + 0.05) / (min(a, b) + 0.05) >= 1.7
    }
    func inkColor(_ row: FreeCanvasObject) -> CGColor {
      let c = row.rgba
      return c.count == 4 && c.allSatisfy(\.isFinite)
        ? CGColor(red: min(1, max(0, c[0])), green: min(1, max(0, c[1])),
          blue: min(1, max(0, c[2])), alpha: min(1, max(0, c[3]))) : foreground
    }
    func meaningful(_ item: Ink) -> Bool {
      let row = item.object
      if row.kind == .image {
        return row.imageID != nil && min(item.bounds.width, item.bounds.height) * scale >= 18
      }
      if row.kind == .table, let table = row.table {
        return visible(inkColor(row)) && min(item.bounds.width / CGFloat(table.columns),
          item.bounds.height / CGFloat(table.rows)) * scale >= 3
      }
      if row.kind == .text {
        return !row.text.isEmpty && row.width * scale >= 9 && visible(foreground)
      }
      return item.path != nil && visible(inkColor(row)) &&
        ((row.filled == true && min(item.bounds.width, item.bounds.height) * scale >= 8) || row.width * scale >= 0.9)
    }
    guard items.contains(where: meaningful) else { return nil }
    var meaningfulDrawn = false
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: -bounds.midX, y: -bounds.midY)
    for item in items {
      let row = item.object
      if let path = item.path {
        let color = inkColor(row)
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        meaningfulDrawn = meaningfulDrawn || meaningful(item)
      } else if row.kind == .image, let id = row.imageID,
                let data = store.loadImageData(id),
                let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary) {
        context.saveGState()
        context.translateBy(x: item.bounds.minX, y: item.bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: item.bounds.size))
        context.restoreGState()
        meaningfulDrawn = meaningfulDrawn || meaningful(item)
      } else if row.kind == .table, let table = row.table {
        context.saveGState()
        context.setFillColor(background)
        context.fill(item.bounds)
        context.setStrokeColor(inkColor(row))
        context.setLineWidth(max(1, 0.6 / scale))
        context.stroke(item.bounds)
        for c in 1..<table.columns {
          let x = item.bounds.minX + item.bounds.width * CGFloat(c) / CGFloat(table.columns)
          context.move(to: CGPoint(x: x, y: item.bounds.minY))
          context.addLine(to: CGPoint(x: x, y: item.bounds.maxY))
        }
        for r in 1..<table.rows {
          let y = item.bounds.minY + item.bounds.height * CGFloat(r) / CGFloat(table.rows)
          context.move(to: CGPoint(x: item.bounds.minX, y: y))
          context.addLine(to: CGPoint(x: item.bounds.maxX, y: y))
        }
        context.strokePath()
        context.restoreGState()
        meaningfulDrawn = meaningfulDrawn || meaningful(item)
      } else if row.kind == .text, !row.text.isEmpty {
        let font = CTFontCreateWithName("Helvetica" as CFString, min(750, max(1, row.width)), nil)
        let attrs: [NSAttributedString.Key: Any] = [
          NSAttributedString.Key(kCTFontAttributeName as String): font,
          NSAttributedString.Key(kCTForegroundColorAttributeName as String): foreground,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(row.text.prefix(120)), attributes: attrs) as CFAttributedString)
        context.saveGState()
        context.clip(to: item.bounds)
        context.translateBy(x: item.bounds.minX + 6, y: item.bounds.minY + row.width + 5)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
        meaningfulDrawn = meaningfulDrawn || meaningful(item)
      }
    }
    return meaningfulDrawn ? context.makeImage() : nil
  }
}

/// One entire accessible native button per direction, with real read-only
/// previews. No separate child action competes with the card's action.
private final class HomeDirectionButton: NSButton {
  let heading: String
  let symbol: String
  var lines: [String] = [] { didSet { updateAccessibility(); needsDisplay = true } }
  var thumbnail: NSImage? { didSet { needsDisplay = true } }
  private var hovering = false
  override var isFlipped: Bool { true }
  override class var defaultFocusRingType: NSFocusRingType { .default }
  override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }

  init(heading: String, symbol: String, identifier id: String) {
    self.heading = heading; self.symbol = symbol
    super.init(frame: .zero)
    title = heading
    identifier = NSUserInterfaceItemIdentifier(id)
    isBordered = false
    focusRingType = .default
    setButtonType(.momentaryChange)
    updateAccessibility()
  }
  required init?(coder: NSCoder) { nil }
  private func updateAccessibility() {
    setAccessibilityLabel(heading)
    setAccessibilityValue(lines.joined(separator: ". "))
  }
  override func drawFocusRingMask() {
    NSColor.black.setFill()
    NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 13, yRadius: 13).fill()
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func highlight(_ flag: Bool) { super.highlight(flag); needsDisplay = true }
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hovering = false; needsDisplay = true }

  private func text(_ value: String, rect: NSRect, font: NSFont, color: NSColor) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    (value as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
  }
  private func icon(_ name: String, rect: NSRect, color: NSColor) {
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
    let configured = image.withSymbolConfiguration(.init(pointSize: 16, weight: .medium)) ?? image
    let tinted = NSImage(size: configured.size, flipped: false) { drawing in
      configured.draw(in: drawing)
      color.set()
      drawing.fill(using: .sourceAtop)
      return true
    }
    tinted.draw(in: NSRect(x: rect.midX - tinted.size.width / 2, y: rect.midY - tinted.size.height / 2,
      width: tinted.size.width, height: tinted.size.height), from: .zero,
      operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
  override func draw(_ dirtyRect: NSRect) {
    let palette = ModernPalette.cardSurface
    let active = window?.isKeyWindow == true && NSApp.isActive
    let pointerInside = window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
    let hover = isEnabled && active && hovering && pointerInside
    let pressed = isEnabled && active && isHighlighted
    let background = pressed ? ModernPalette.opaqueTint(ModernPalette.pressed, over: palette)
      : hover ? ModernPalette.opaqueTint(ModernPalette.hover, over: palette) : palette
    let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: ModernPalette.panelRadius, yRadius: ModernPalette.panelRadius)
    background.setFill(); card.fill()
    (hover || pressed ? ModernPalette.accent : ModernPalette.line).setStroke()
    card.lineWidth = 1; card.stroke()
    let mark = NSRect(x: ModernSpacing.panelInset, y: ModernSpacing.panelInset, width: ModernSpacing.control, height: ModernSpacing.control)
    let markPath = NSBezierPath(roundedRect: mark, xRadius: 9, yRadius: 9)
    ModernPalette.opaqueTint(ModernPalette.selection, over: palette).setFill(); markPath.fill()
    icon(symbol, rect: mark, color: isEnabled ? ModernPalette.accent : ModernPalette.muted)
    text(heading, rect: NSRect(x: mark.maxX + ModernSpacing.iconGap, y: mark.midY - 12, width: max(1, bounds.width - 96), height: 24),
      font: .systemFont(ofSize: 19, weight: .semibold), color: ModernPalette.text)
    if isEnabled { icon("arrow.right", rect: NSRect(x: bounds.width - 38, y: 16, width: 25, height: 32), color: ModernPalette.muted) }
    let left = ModernSpacing.panelInset, right = ModernSpacing.panelInset
    if let thumbnail {
      let imageRect = NSRect(x: left, y: 54, width: max(1, bounds.width - left - right), height: max(1, bounds.height - 82))
      let scale = min(imageRect.width / max(1, thumbnail.size.width), imageRect.height / max(1, thumbnail.size.height))
      let w = thumbnail.size.width * scale, h = thumbnail.size.height * scale
      let fitted = NSRect(x: imageRect.midX - w / 2, y: imageRect.midY - h / 2, width: w, height: h)
      thumbnail.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      if let first = lines.first {
        text(first, rect: NSRect(x: left, y: bounds.height - 22, width: imageRect.width, height: 17),
          font: .systemFont(ofSize: 11), color: ModernPalette.muted)
      }
    } else {
      for (i, line) in lines.prefix(3).enumerated() {
        let y = mark.maxY + ModernSpacing.md + CGFloat(i) * ModernSpacing.xxl
        guard y + 18 < bounds.height else { break }
        text(line, rect: NSRect(x: left, y: y, width: max(1, bounds.width - left - right), height: 20),
          font: .systemFont(ofSize: 13.5, weight: .regular),
          color: isEnabled ? ModernPalette.text.withAlphaComponent(0.9) : ModernPalette.muted)
      }
    }
  }
}

private final class HomeDocumentView: NSView { override var isFlipped: Bool { true } }
private final class HomeCaptureSurface: NSView {
  var onClick: (() -> Void)?
  override func mouseDown(with event: NSEvent) { onClick?() }
}

private final class HomeSketchTable: NSTableView {
  var onReturn: (() -> Void)?
  override func keyDown(with event: NSEvent) {
    if [36, 76].contains(event.keyCode), selectedRow >= 0 { onReturn?(); return }
    super.keyDown(with: event)
  }
}

/// A referenced UUID with no unique note is still a real authored outgoing
/// reference, but it is never offered as a navigation target.
private final class HomeUnavailableLinkRow: NSView {
  private let icon = NSImageView()
  private let name = NSTextField(labelWithString: "")
  private let status = NSTextField(labelWithString: "")
  override var isFlipped: Bool { true }
  init() {
    super.init(frame: .zero)
    identifier = NSUserInterfaceItemIdentifier("nativeHomeUnavailableConnection")
    setAccessibilityIdentifier("nativeHomeUnavailableConnection")
    setAccessibilityElement(true); setAccessibilityRole(.staticText)
    icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
    icon.contentTintColor = .systemOrange
    name.font = .systemFont(ofSize: 12, weight: .medium)
    status.font = .systemFont(ofSize: 10)
    name.lineBreakMode = .byTruncatingTail; status.lineBreakMode = .byTruncatingTail
    for view in [icon, name, status] { view.setAccessibilityElement(false); addSubview(view) }
  }
  required init?(coder: NSCoder) { nil }
  static func label(_ link: NoteLinkGraph.UnresolvedLink) -> String {
    link.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Ссылка …" + String(link.id.uuidString.suffix(8))
  }
  static func reason(_ link: NoteLinkGraph.UnresolvedLink) -> String {
    link.ambiguous ? "Конфликт идентификаторов" : "Заметка не найдена"
  }
  func apply(_ link: NoteLinkGraph.UnresolvedLink) {
    name.stringValue = Self.label(link)
    status.stringValue = Self.reason(link)
    name.textColor = ModernPalette.text; status.textColor = ModernPalette.muted
    setAccessibilityLabel(name.stringValue + " · " + status.stringValue + " · " + link.id.uuidString)
    needsDisplay = true
  }
  override func layout() {
    super.layout()
    icon.frame = NSRect(x: 8, y: 13, width: 16, height: 16)
    name.frame = NSRect(x: 30, y: 5, width: max(1, bounds.width - 36), height: 17)
    status.frame = NSRect(x: 30, y: 23, width: max(1, bounds.width - 36), height: 15)
  }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 7, yRadius: 7)
    ModernPalette.opaqueTint(NSColor.systemOrange.withAlphaComponent(0.09), over: ModernPalette.workspaceBackground).setFill()
    path.fill()
    NSColor.systemOrange.withAlphaComponent(0.55).setStroke(); path.lineWidth = 0.75
    path.stroke()
  }
}

/// A local directed map, with the same reusable native row controls serving
/// as incoming/outgoing lists. Every visible edge has a real source and target.
private final class HomeConnectionsMap: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private let incomingTitle = NSTextField(labelWithString: "Входящие")
  private let outgoingTitle = NSTextField(labelWithString: "Исходящие")
  private let incomingEmpty = NSTextField(labelWithString: "Нет входящих")
  private let outgoingEmpty = NSTextField(labelWithString: "Нет исходящих")
  private let center = ModernButton(title: "", target: nil, action: nil)
  private let incomingScroll = OverlayThumbScrollView()
  private let outgoingScroll = OverlayThumbScrollView()
  private let incomingTable = HomeSketchTable()
  private let outgoingTable = HomeSketchTable()
  private var source: URL?
  private var incoming: [URL] = []
  private var outgoing: [URL] = []
  private var unavailable: [NoteLinkGraph.UnresolvedLink] = []
  private(set) var renderedEdgeCount = 0
  private(set) var renderedWarningEdgeCount = 0
  private(set) var maximumRenderedEdgeRise: CGFloat = 0
  var open: ((URL) -> Void)?
  var showsEdges = true { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  init() {
    super.init(frame: .zero)
    identifier = NSUserInterfaceItemIdentifier("nativeHomeConnectionMap")
    for title in [incomingTitle, outgoingTitle, incomingEmpty, outgoingEmpty] {
      title.font = .systemFont(ofSize: 12, weight: .medium)
      title.alignment = .center
      addSubview(title)
    }
    center.identifier = NSUserInterfaceItemIdentifier("nativeHomeConnectionCenter")
    center.role = .secondary
    center.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)
    center.imagePosition = .imageLeading
    center.target = self; center.action = #selector(openCurrentSource)
    addSubview(center)
    for (table, scroll, label, id) in [
      (incomingTable, incomingScroll, "Входящие связи", "nativeHomeIncomingLinks"),
      (outgoingTable, outgoingScroll, "Исходящие связи", "nativeHomeOutgoingLinks"),
    ] {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      column.resizingMask = .autoresizingMask; table.addTableColumn(column)
      table.headerView = nil; table.rowHeight = 38; table.backgroundColor = .clear
      table.identifier = NSUserInterfaceItemIdentifier(id); table.setAccessibilityLabel(label)
      table.dataSource = self; table.delegate = self
      table.target = self; table.doubleAction = #selector(openSelected(_:))
      table.onReturn = { [weak self, weak table] in guard let table else { return }; self?.openSelected(table) }
      scroll.drawsBackground = false; scroll.borderType = .noBorder
      scroll.documentView = table; scroll.installOverlayThumb()
      scroll.contentView.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(self, selector: #selector(scrollChanged),
        name: NSView.boundsDidChangeNotification, object: scroll.contentView)
      addSubview(scroll)
    }
  }
  required init?(coder: NSCoder) { nil }
  deinit { NotificationCenter.default.removeObserver(self) }
  @objc private func scrollChanged() { needsDisplay = true }
  func set(source: URL?, incoming: [URL], outgoing: [URL], unavailable: [NoteLinkGraph.UnresolvedLink]) {
    self.source = source; self.incoming = incoming; self.outgoing = outgoing; self.unavailable = unavailable
    center.title = source?.deletingPathExtension().lastPathComponent ?? ""
    center.setAccessibilityLabel(source.map { "Открыть исходную заметку «\($0.deletingPathExtension().lastPathComponent)»" } ?? "")
    center.isHidden = source == nil
    incomingScroll.isHidden = source == nil || incoming.isEmpty
    outgoingScroll.isHidden = source == nil || (outgoing.isEmpty && unavailable.isEmpty)
    incomingEmpty.isHidden = source == nil || !incoming.isEmpty
    outgoingEmpty.isHidden = source == nil || !outgoing.isEmpty || !unavailable.isEmpty
    incomingTitle.isHidden = source == nil; outgoingTitle.isHidden = source == nil
    incomingTitle.stringValue = "Входящие · \(incoming.count)"
    outgoingTitle.stringValue = "Исходящие · \(outgoing.count + unavailable.count)"
    incomingTable.reloadData(); outgoingTable.reloadData()
    needsLayout = true; needsDisplay = true
  }
  // The graph is a compact cluster below the section controls, not a
  // full-window canvas. Side lists independently scroll when they are long.
  override func layout() {
    super.layout()
    let clusterWidth = min(800, bounds.width)
    let originX = (bounds.width - clusterWidth) / 2
    let centerWidth = min(210, max(120, clusterWidth * 0.26))
    let gap: CGFloat = clusterWidth < 650 ? 28 : 40
    let side = max(80, (clusterWidth - centerWidth - 2 * gap) / 2)
    let outgoingX = originX + clusterWidth - side
    incomingTitle.frame = NSRect(x: originX, y: 0, width: side, height: 24)
    outgoingTitle.frame = NSRect(x: outgoingX, y: 0, width: side, height: 24)
    incomingTable.tableColumns.first?.width = max(1, side - 12)
    outgoingTable.tableColumns.first?.width = max(1, side - 12)
    let top: CGFloat = 34
    let maximumHeight = min(280, max(52, bounds.height - top - 8))
    func listHeight(_ table: NSTableView) -> CGFloat {
      guard table.numberOfRows > 0 else { return 0 }
      // Use AppKit's actual row geometry (including 44pt warning rows). The
      // extra margin accommodates its table style's top/bottom inset.
      let end = table.rect(ofRow: table.numberOfRows - 1).maxY
      return min(maximumHeight, max(52, end + 16))
    }
    let incomingHeight = listHeight(incomingTable)
    let outgoingHeight = listHeight(outgoingTable)
    let clusterHeight = max(52, incomingHeight, outgoingHeight)
    let midpoint = top + clusterHeight / 2
    incomingScroll.frame = NSRect(x: originX, y: midpoint - incomingHeight / 2,
      width: side, height: incomingHeight)
    outgoingScroll.frame = NSRect(x: outgoingX, y: midpoint - outgoingHeight / 2,
      width: side, height: outgoingHeight)
    incomingScroll.layoutSubtreeIfNeeded()
    outgoingScroll.layoutSubtreeIfNeeded()
    // A single real neighbor must align horizontally, even when AppKit adds
    // an internal table-row inset. For larger sets use the visible midpoint.
    func visibleMidpoint(_ table: NSTableView) -> CGFloat? {
      let visible = table.rows(in: table.visibleRect)
      guard visible.location != NSNotFound, visible.length > 0 else { return nil }
      let last = min(table.numberOfRows - 1, visible.location + visible.length - 1)
      guard table.numberOfRows > 0, last >= visible.location else { return nil }
      let firstFrame = renderedNodeRect(in: table, row: visible.location)
      let lastFrame = renderedNodeRect(in: table, row: last)
      return (firstFrame.midY + lastFrame.midY) / 2
    }
    let mids = [visibleMidpoint(incomingTable), visibleMidpoint(outgoingTable)].compactMap { $0 }
    let refined = mids.isEmpty ? midpoint : mids.reduce(0, +) / CGFloat(mids.count)
    let centerY = max(top + 23, min(top + clusterHeight - 23, refined))
    center.frame = NSRect(x: (bounds.width - centerWidth) / 2, y: centerY - 23,
      width: centerWidth, height: 46)
    incomingEmpty.frame = NSRect(x: originX, y: centerY - 12, width: side, height: 24)
    outgoingEmpty.frame = NSRect(x: outgoingX, y: centerY - 12, width: side, height: 24)
    needsDisplay = true
  }
  private func renderedNodeRect(in table: NSTableView, row: Int) -> NSRect {
    if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) {
      return cell.convert(cell.bounds, to: self)
    }
    return table.convert(table.frameOfCell(atColumn: 0, row: row), to: self)
  }
  override func draw(_ dirtyRect: NSRect) {
    renderedEdgeCount = 0; renderedWarningEdgeCount = 0; maximumRenderedEdgeRise = 0
    guard showsEdges, source != nil else { return }
    for (table, inbound) in [(incomingTable, true), (outgoingTable, false)] {
      guard table.numberOfRows > 0 else { continue }
      let visible = table.rows(in: table.visibleRect)
      guard visible.location != NSNotFound else { continue }
      for row in visible.location..<min(table.numberOfRows, visible.location + visible.length) {
        let rect = renderedNodeRect(in: table, row: row)
        let from = inbound ? NSPoint(x: rect.maxX - 1, y: rect.midY) : NSPoint(x: center.frame.maxX - 1, y: center.frame.midY)
        let to = inbound ? NSPoint(x: center.frame.minX + 1, y: center.frame.midY) : NSPoint(x: rect.minX + 1, y: rect.midY)
        maximumRenderedEdgeRise = max(maximumRenderedEdgeRise, abs(to.y - from.y))
        let warning = !inbound && row >= outgoing.count
        let path = NSBezierPath(); path.move(to: from); path.line(to: to)
        if warning {
          NSColor.systemOrange.setStroke()
          path.setLineDash([4, 3], count: 2, phase: 0)
          renderedWarningEdgeCount += 1
        } else { ModernPalette.muted.setStroke() }
        renderedEdgeCount += 1
        path.lineWidth = 1; path.stroke()
        let angle = atan2(to.y - from.y, to.x - from.x), size: CGFloat = 5
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: to.x - cos(angle - 0.55) * size, y: to.y - sin(angle - 0.55) * size))
        arrow.line(to: to)
        arrow.line(to: NSPoint(x: to.x - cos(angle + 0.55) * size, y: to.y - sin(angle + 0.55) * size))
        arrow.lineWidth = 1; arrow.stroke()
      }
    }
  }
  private func urls(_ table: NSTableView) -> [URL] { table === incomingTable ? incoming : outgoing }
  func numberOfRows(in tableView: NSTableView) -> Int {
    urls(tableView).count + (tableView === outgoingTable ? unavailable.count : 0)
  }
  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    tableView === outgoingTable && row >= outgoing.count ? 44 : 38
  }
  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    urls(tableView).indices.contains(row)
  }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    if tableView === outgoingTable, row >= outgoing.count {
      let warningIndex = row - outgoing.count
      guard unavailable.indices.contains(warningIndex) else { return nil }
      let id = NSUserInterfaceItemIdentifier("nativeHomeUnavailableConnection")
      let warning = tableView.makeView(withIdentifier: id, owner: self) as? HomeUnavailableLinkRow
        ?? HomeUnavailableLinkRow()
      warning.apply(unavailable[warningIndex])
      return warning
    }
    guard urls(tableView).indices.contains(row) else { return nil }
    let id = NSUserInterfaceItemIdentifier(tableView === incomingTable ? "nativeHomeIncomingNode" : "nativeHomeOutgoingNode")
    let button = tableView.makeView(withIdentifier: id, owner: self) as? ModernButton
      ?? ModernButton(title: "", target: self, action: #selector(openRow(_:)))
    let url = urls(tableView)[row]
    button.title = url.deletingPathExtension().lastPathComponent
    button.identifier = id; button.role = .secondary; button.alignment = .left
    button.target = self; button.action = #selector(openRow(_:))
    button.tag = row
    button.setAccessibilityLabel("Открыть связанную заметку «\(button.title)»")
    return button
  }
  @objc private func openCurrentSource() { if let source { open?(source) } }
  @objc private func openRow(_ sender: NSButton) {
    let table = sender.identifier?.rawValue == "nativeHomeIncomingNode" ? incomingTable : outgoingTable
    let list = urls(table)
    guard list.indices.contains(sender.tag) else { return }
    open?(list[sender.tag])
  }
  @objc private func openSelected(_ table: NSTableView) {
    let list = urls(table)
    guard list.indices.contains(table.selectedRow) else { return }
    open?(list[table.selectedRow])
  }
}

final class NativeHomeView: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private let onAction: (NativeHomeAction) -> Bool
  private let scroll = OverlayThumbScrollView()
  private let document = HomeDocumentView()
  private let search = NSSearchField()
  private let appTitle = NSTextField(labelWithString: "Главная")
  private let settings = ModernButton()
  private let capture = NSTextField()
  private let captureSurface = HomeCaptureSurface()
  private let captureButton = ModernButton()
  private let resume = ModernButton(title: "", target: nil, action: nil)
  private let notesCard = HomeDirectionButton(heading: "Заметки", symbol: "note.text", identifier: "nativeHomeNotes")
  private let boardsCard = HomeDirectionButton(heading: "Доска", symbol: "pencil.and.outline", identifier: "nativeHomeBoards")
  private let taskBoardCard = HomeDirectionButton(heading: "Полотно дат", symbol: "rectangle.3.group", identifier: "nativeHomeTaskBoard")
  private let planCard = HomeDirectionButton(heading: "План на день", symbol: "calendar", identifier: "nativeHomePlan")
  private let connectionsCard = HomeDirectionButton(heading: "Граф связей", symbol: "point.3.connected.trianglepath.dotted", identifier: "nativeHomeConnections")
  private let back = ModernButton(title: "Главная", target: nil, action: nil)
  private let sketchTitle = NSTextField(labelWithString: "Доски")
  private let sketchCreate = ModernButton(title: "Новая доска", target: nil, action: nil)
  private let sketchState = NSTextField(labelWithString: "")
  private let sketchScroll = OverlayThumbScrollView()
  private let sketchTable = HomeSketchTable()
  private let connectionTitle = NSTextField(labelWithString: "Текстовые ссылки")
  private let connectionPicker = ModernButton(title: "Выбрать заметку", target: nil, action: nil)
  private var connectionSourcePicker: NativeNoteLinkPicker?
  private let connectionInsert = ModernButton(title: "Вставить ссылку", target: nil, action: nil)
  private let connectionState = NSTextField(labelWithString: "")
  private let connectionMap = HomeConnectionsMap()
  private let queue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "SimpleNotes.homeSketchPreview"
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .userInitiated
    return queue
  }()
  private var activeRoot: URL?
  private var captureDrafts: [URL: String] = [:]
  private var previewGeneration = 0
  private var scanKey: [URL] = []
  private var scanInProgress = false
  private var sketchResult = HomeSketchResult()
  private var resumeURL: URL?
  private var resumeCurrent = false
  private(set) var isShowingSketches = false
  private(set) var isShowingConnections = false
  private var connectionGraph: NoteLinkGraph?
  private var connectionCurrentURL: URL?
  private(set) var connectionSourceURL: URL?
  var connectionIncomingURLs: [URL] {
    guard let source = connectionSourceURL else { return [] }
    return connectionGraph?.incoming(to: source) ?? []
  }
  var connectionOutgoingURLs: [URL] {
    guard let source = connectionSourceURL else { return [] }
    return connectionGraph?.outgoing(from: source) ?? []
  }
  var connectionUnavailableLinks: [NoteLinkGraph.UnresolvedLink] {
    guard let source = connectionSourceURL else { return [] }
    return connectionGraph?.unresolvedDetails(from: source) ?? []
  }
  var connectionRenderedEdgeCount: Int { connectionMap.renderedEdgeCount }
  var connectionRenderedWarningEdgeCount: Int { connectionMap.renderedWarningEdgeCount }
  var connectionMaximumRenderedEdgeRise: CGFloat { connectionMap.maximumRenderedEdgeRise }
  private var connectionSummaryLines: [String] = []
  var connectionPreviewLines: [String] { connectionSummaryLines }
  var sketchURLs: [URL] { sketchResult.entries.map(\.url) }
  var notePreviewLines: [String] { notesCard.lines }
  var planPreviewLines: [String] { planCard.lines }
  var sketchPreviewSource: String? { sketchResult.thumbnailName }
  override var isFlipped: Bool { true }

  init(onAction: @escaping (NativeHomeAction) -> Bool) {
    self.onAction = onAction
    super.init(frame: .zero)
    identifier = NSUserInterfaceItemIdentifier("nativeHomeView")
    wantsLayer = true
    scroll.drawsBackground = false; scroll.borderType = .noBorder
    scroll.documentView = document
    scroll.installOverlayThumb()
    addSubview(scroll)
    appTitle.font = .systemFont(ofSize: 17, weight: .semibold)
    search.identifier = NSUserInterfaceItemIdentifier("nativeHomeSearch")
    search.placeholderString = "Поиск заметок"
    search.setAccessibilityLabel("Поиск по библиотеке")
    search.sendsSearchStringImmediately = false; search.sendsWholeSearchString = true
    search.target = self; search.action = #selector(submitSearch)
    settings.identifier = NSUserInterfaceItemIdentifier("nativeHomeSettings")
    settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
    settings.imagePosition = .imageOnly; settings.setAccessibilityLabel("Настройки")
    settings.target = self; settings.action = #selector(openSettings)
    captureSurface.identifier = NSUserInterfaceItemIdentifier("nativeHomeCaptureSurface")
    captureSurface.wantsLayer = true
    captureSurface.setAccessibilityElement(false)
    captureSurface.onClick = { [weak self] in self?.focusCapture() }
    captureSurface.layer?.cornerRadius = 8
    captureSurface.layer?.borderWidth = 1
    capture.isBordered = false; capture.isBezeled = false; capture.drawsBackground = false
    capture.identifier = NSUserInterfaceItemIdentifier("nativeHomeCapture")
    capture.placeholderString = "Записать мысль…"
    capture.setAccessibilityLabel("Записать мысль")
    // This field sits inside an explicit rounded capture surface. Keep its
    // real AppKit text editor and draw the focus cue on the whole surface,
    // rather than adding a second thick system-colored ring to the inner text.
    capture.focusRingType = .none; capture.font = .systemFont(ofSize: 16)
    NotificationCenter.default.addObserver(self, selector: #selector(captureEditingChanged(_:)),
      name: NSControl.textDidBeginEditingNotification, object: capture)
    NotificationCenter.default.addObserver(self, selector: #selector(captureEditingChanged(_:)),
      name: NSControl.textDidEndEditingNotification, object: capture)
    capture.target = self; capture.action = #selector(submitCapture)
    captureButton.identifier = NSUserInterfaceItemIdentifier("nativeHomeCaptureButton")
    captureButton.role = .primary
    captureButton.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
    captureButton.imagePosition = .imageOnly
    captureButton.setAccessibilityLabel("Продолжить запись")
    captureButton.target = self; captureButton.action = #selector(submitCapture)
    resume.identifier = NSUserInterfaceItemIdentifier("nativeHomeContinue")
    resume.target = self; resume.action = #selector(continueNote)
    resume.alignment = .left; resume.isHidden = true
    notesCard.target = self; notesCard.action = #selector(openNotes)
    boardsCard.target = self; boardsCard.action = #selector(openBoards)
    boardsCard.lines = ["Открыть доски"]
    taskBoardCard.target = self; taskBoardCard.action = #selector(openTaskBoard)
    taskBoardCard.lines = ["Открыть полотно дат"]
    planCard.target = self; planCard.action = #selector(openPlan)
    connectionsCard.target = self; connectionsCard.action = #selector(openMap)
    connectionsCard.lines = ["Открыть карты и связи материалов"]
    back.identifier = NSUserInterfaceItemIdentifier("nativeHomeBack")
    back.title = "К заметкам"
    back.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
    back.imagePosition = .imageLeading; back.target = self; back.action = #selector(backToLanding)
    sketchTitle.font = .systemFont(ofSize: 25, weight: .semibold)
    sketchCreate.identifier = NSUserInterfaceItemIdentifier("nativeHomeSketchCreate")
    sketchCreate.role = .primary; sketchCreate.target = self; sketchCreate.action = #selector(createSketch)
    sketchState.font = .systemFont(ofSize: 12); sketchState.lineBreakMode = .byTruncatingTail
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sketch"))
    column.resizingMask = .autoresizingMask; sketchTable.addTableColumn(column)
    sketchTable.headerView = nil; sketchTable.rowHeight = 38
    sketchTable.backgroundColor = .clear
    sketchTable.selectionHighlightStyle = .regular
    sketchTable.dataSource = self; sketchTable.delegate = self
    sketchTable.identifier = NSUserInterfaceItemIdentifier("nativeHomeSketchList")
    sketchTable.setAccessibilityLabel("Доски")
    sketchTable.target = self; sketchTable.doubleAction = #selector(openSelectedSketch)
    sketchTable.onReturn = { [weak self] in self?.openSelectedSketch() }
    sketchScroll.drawsBackground = false
    sketchScroll.documentView = sketchTable
    sketchScroll.installOverlayThumb()
    connectionTitle.font = .systemFont(ofSize: 25, weight: .semibold)
    connectionPicker.identifier = NSUserInterfaceItemIdentifier("nativeHomeConnectionSource")
    connectionPicker.setAccessibilityLabel("Выбрать исходную заметку карты")
    connectionPicker.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
    connectionPicker.imagePosition = .imageTrailing; connectionPicker.alignment = .left
    connectionPicker.role = .secondary
    connectionPicker.target = self; connectionPicker.action = #selector(selectConnectionSource)
    connectionInsert.identifier = NSUserInterfaceItemIdentifier("nativeHomeInsertLink")
    connectionInsert.setAccessibilityLabel("Вставить ссылку на заметку")
    connectionInsert.role = .secondary; connectionInsert.target = self; connectionInsert.action = #selector(insertConnection)
    connectionState.font = .systemFont(ofSize: 12); connectionState.lineBreakMode = .byTruncatingTail
    connectionMap.open = { [weak self] url in _ = self?.onAction(.continueNote(url)) }
    for view in landingViews + sketchViews + connectionViews where view.superview == nil { document.addSubview(view) }
    showLanding()
    refreshAppearance()
  }
  required init?(coder: NSCoder) { nil }
  private var landingViews: [NSView] { [appTitle, search, settings, captureSurface, capture, captureButton, resume, notesCard, boardsCard, planCard, taskBoardCard, connectionsCard] }
  private var sketchViews: [NSView] { [back, sketchTitle, sketchCreate, sketchState, sketchScroll] }
  private var connectionViews: [NSView] { [back, connectionTitle, connectionPicker, connectionInsert, connectionState, connectionMap] }

  deinit { NotificationCenter.default.removeObserver(self) }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    super.viewWillMove(toWindow: newWindow)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window {
      NotificationCenter.default.addObserver(self, selector: #selector(captureWindowChanged(_:)),
        name: NSWindow.didBecomeKeyNotification, object: window)
      NotificationCenter.default.addObserver(self, selector: #selector(captureWindowChanged(_:)),
        name: NSWindow.didResignKeyNotification, object: window)
    }
    updateCaptureFocus()
  }
  @objc private func captureEditingChanged(_ notification: Notification) {
    updateCaptureFocus()
    // End editing may notify before AppKit switches the shared field editor.
    DispatchQueue.main.async { [weak self] in self?.updateCaptureFocus() }
  }
  @objc private func captureWindowChanged(_ notification: Notification) { updateCaptureFocus() }
  private func updateCaptureFocus() {
    let responder = window?.firstResponder
    let fieldEditor = capture.currentEditor()
    let focused = window?.isKeyWindow == true && !capture.isHidden &&
      (responder === capture || (fieldEditor != nil && responder === fieldEditor))
    captureSurface.layer?.borderWidth = focused ? (NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2 : 1.5) : 1
    let focusColor = ModernPalette.dark ? ModernPalette.accent
      : ModernPalette.accent.blended(withFraction: 0.22, of: ModernPalette.text) ?? ModernPalette.accent
    captureSurface.layer?.borderColor = (focused ? focusColor : ModernPalette.line).cgColor
  }
  func focusCapture() { window?.makeFirstResponder(capture); updateCaptureFocus() }

  func showLanding() {
    isShowingSketches = false; isShowingConnections = false
    for view in landingViews { view.isHidden = false }
    resume.isHidden = !resumeCurrent && resumeURL == nil
    updateCaptureFocus()
    sketchViews.forEach { $0.isHidden = true }
    connectionViews.forEach { $0.isHidden = true }
    needsLayout = true
  }
  @objc private func backToLanding() {
    if isShowingConnections || isShowingSketches { _ = onAction(.notes); return }
    showLanding(); window?.makeFirstResponder(notesCard)
  }
  private var lastSectionWasConnections = false
  func refreshAppearance() {
    layer?.backgroundColor = ModernPalette.workspaceBackground.cgColor
    appTitle.textColor = ModernPalette.text; sketchTitle.textColor = ModernPalette.text
    capture.textColor = ModernPalette.text
    captureSurface.layer?.backgroundColor = ModernPalette.canvas.cgColor
    updateCaptureFocus()
    sketchState.textColor = ModernPalette.muted
    connectionTitle.textColor = ModernPalette.text; connectionState.textColor = ModernPalette.muted
    for view in landingViews + sketchViews + connectionViews { view.needsDisplay = true }
  }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }

  override func layout() {
    super.layout()
    scroll.frame = bounds
    let width = max(1, scroll.contentView.bounds.width)
    let viewport = max(1, scroll.contentView.bounds.height)
    let margin = width < 720 ? ModernSpacing.lg : ModernSpacing.xxxl
    let contentWidth = max(1, min(1000, width - 2 * margin))
    let x = (width - contentWidth) / 2
    if isShowingConnections {
      document.frame = NSRect(x: 0, y: 0, width: width, height: max(viewport, 390))
      back.frame = NSRect(x: x, y: 14, width: 100, height: 32)
      connectionTitle.frame = NSRect(x: x, y: 61, width: contentWidth, height: 32)
      connectionPicker.frame = NSRect(x: x, y: 104, width: max(1, contentWidth - 174), height: 32)
      connectionInsert.frame = NSRect(x: x + contentWidth - 164, y: 104, width: 164, height: 32)
      connectionState.frame = NSRect(x: x, y: 145, width: contentWidth, height: 21)
      connectionMap.frame = NSRect(x: x, y: 180, width: contentWidth, height: max(190, viewport - 198))
    } else if isShowingSketches {
      document.frame = NSRect(x: 0, y: 0, width: width, height: max(viewport, 290))
      back.frame = NSRect(x: x, y: 14, width: 100, height: 32)
      sketchTitle.frame = NSRect(x: x, y: 61, width: max(1, contentWidth - 180), height: 32)
      sketchCreate.frame = NSRect(x: x + contentWidth - 164, y: 60, width: 164, height: 34)
      sketchState.frame = NSRect(x: x, y: 102, width: contentWidth, height: 21)
      sketchScroll.frame = NSRect(x: x, y: 132, width: contentWidth, height: max(150, viewport - 148))
      sketchTable.tableColumns.first?.width = max(1, contentWidth - 16)
    } else {
      let gap = ModernPalette.panelGap
      let stacked = contentWidth < 620
      let compactHeader = contentWidth < 440
      let firstCaptureY: CGFloat = compactHeader ? 80 : 56
      let resumeY = firstCaptureY + 40 + ModernSpacing.sm
      let firstCardY = resumeY + (resume.isHidden ? ModernSpacing.sm : ModernSpacing.control + ModernSpacing.sm)
      let graphHeight: CGFloat = 112
      let cardWidth = stacked ? contentWidth : floor((contentWidth - gap) / 2)
      let columnRows: CGFloat = stacked ? 4 : 2
      let cardHeight = min(178, max(142, floor((viewport - firstCardY - graphHeight - gap * columnRows - 20) / columnRows)))
      let graphY = firstCardY + columnRows * (cardHeight + gap)
      let contentHeight = graphY + graphHeight + 20
      document.frame = NSRect(x: 0, y: 0, width: width, height: max(viewport, contentHeight))
      // Every outside border uses the same content edges; the title, capture
      // text, continuation and card icons use the matching 16pt inner guide.
      let inset = ModernSpacing.panelInset
      appTitle.frame = NSRect(x: x + inset - 2, y: 17, width: max(1, contentWidth - (compactHeader ? 64 : 280)), height: 26)
      settings.frame = NSRect(x: x + contentWidth - 32, y: 10, width: 32, height: 32)
      search.frame = compactHeader
        ? NSRect(x: x, y: 46, width: contentWidth, height: 26)
        : NSRect(x: x + contentWidth - 272, y: 12, width: 228, height: 28)
      captureSurface.frame = NSRect(x: x, y: firstCaptureY, width: max(1, contentWidth - 52), height: 40)
      capture.frame = NSRect(x: x + inset - 2, y: firstCaptureY + 9, width: max(1, contentWidth - 52 - 2 * inset + 2), height: 24)
      captureButton.frame = NSRect(x: x + contentWidth - 44, y: firstCaptureY, width: 44, height: 40)
      resume.frame = NSRect(x: x + inset - 12, y: resumeY, width: max(1, contentWidth - inset + 12), height: ModernSpacing.control)
      for (index, card) in [notesCard, boardsCard, planCard, taskBoardCard].enumerated() {
        let row = stacked ? index : index / 2
        let column = stacked ? 0 : index % 2
        card.frame = NSRect(x: x + CGFloat(column) * (cardWidth + gap),
          y: firstCardY + CGFloat(row) * (cardHeight + gap),
          width: column == 0 ? cardWidth : contentWidth - cardWidth - gap, height: cardHeight)
      }
      connectionsCard.frame = NSRect(x: x, y: graphY, width: contentWidth, height: graphHeight)
    }
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  /// Called with the already indexed tree, never with a second filesystem scan
  /// for text. Canvas IDs/documents are read off the main thread.
  func refresh(root: URL, notes: [NoteNode], recent: [String], currentURL: URL?,
               plan: [NativeHomePlanPreview], indexLoading: Bool = false,
               indexError: String? = nil, forceSketchRefresh: Bool = false, hasDraft: Bool = false,
               planError: String? = nil, planLoading: Bool = false, dateBoard: [DateBoardCard]? = nil) {
    let changedRoot = activeRoot != root
    if changedRoot {
      connectionGraph = nil; connectionCurrentURL = nil; connectionSourceURL = nil
      refreshConnections(graph: nil, currentURL: nil, loading: true)
      queue.cancelAllOperations()
      previewGeneration += 1; scanKey = []; scanInProgress = false
      if let previous = activeRoot {
        captureDrafts[previous] = (capture.currentEditor() as? NSTextView)?.string ?? capture.stringValue
      }
      capture.stringValue = captureDrafts[root] ?? ""
      search.stringValue = ""
      sketchResult = HomeSketchResult(); activeRoot = root
      updateSketchCard(); sketchTable.reloadData()
    }
    var files: [HomeNotePreview] = []
    var boardFiles: [HomeNotePreview] = []
    var sketchEntries: [HomeSketchEntry] = []
    func append(_ nodes: [NoteNode]) {
      for node in nodes {
        if node.isFolder { append(node.children) }
        else {
          let body = String(node.searchBody.prefix(300))
          let snippet = body.components(separatedBy: .newlines).first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          } ?? ""
          let entry = HomeNotePreview(url: node.url, snippet: snippet, modified: node.modifiedAt ?? .distantPast)
          if node.documentKind == .board { boardFiles.append(entry) } else { files.append(entry) }
          if node.documentKind == .board, let id = node.sketchID { sketchEntries.append(HomeSketchEntry(url: node.url, id: id)) }
        }
      }
    }
    append(notes)
    let byURL = Dictionary((files + boardFiles).map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
    let recentSet = recent.compactMap { byURL[root.appendingPathComponent($0)] }
    let recentURLs = Set(recentSet.map(\.url))
    func ordered(_ entries: [HomeNotePreview]) -> [HomeNotePreview] {
      let urls = Set(entries.map(\.url))
      return recentSet.filter { urls.contains($0.url) }
        + entries.filter { !recentURLs.contains($0.url) }.sorted { $0.modified > $1.modified }
    }
    let displayed = ordered(files)
    let displayedBoards = ordered(boardFiles)
    resumeURL = currentURL.flatMap { byURL[$0]?.url } ?? ordered(files + boardFiles).first?.url
    resumeCurrent = currentURL != nil || hasDraft
    if let currentURL { resume.title = "Продолжить «\(currentURL.deletingPathExtension().lastPathComponent)»  ›" }
    else if hasDraft { resume.title = "Продолжить черновик  ›" }
    else if let url = resumeURL { resume.title = "Продолжить «\(url.deletingPathExtension().lastPathComponent)»  ›" }
    resume.setAccessibilityLabel(resume.title)
    resume.isHidden = isShowingSketches || isShowingConnections || (!resumeCurrent && resumeURL == nil)
    notesCard.lines = displayed.isEmpty ? [indexError != nil ? "Не удалось прочитать библиотеку" : indexLoading ? "Загрузка заметок…" : "Создать первую заметку"] :
      displayed.prefix(3).map { "• " + $0.name + ($0.snippet.isEmpty ? "" : " — " + $0.snippet) }
    if let planError {
      planCard.lines = ["Не удалось прочитать план", "Открыть план дня"]
      planCard.toolTip = planError
    } else {
      planCard.toolTip = nil
      let rows = plan.prefix(planLoading ? 2 : 3).map { item in
        [item.readableDay, item.time, item.text].filter { !$0.isEmpty }.joined(separator: " · ")
      }
      planCard.lines = planLoading ? [plan.isEmpty ? "Загрузка плана…" : "Обновление плана…"] + rows :
        rows.isEmpty ? ["Нет ближайших дел", "Открыть план дня"] : rows
    }
    if let dateBoard {
      let rows = DateBoardCountdown.upcoming(dateBoard).prefix(3).map { "\($0.label) · \($0.card.text)" }
      taskBoardCard.lines = rows.isEmpty ? [dateBoard.isEmpty ? "Нет карточек" : "\(dateBoard.count) карточек", "Открыть полотно дат"] : rows
    } else { taskBoardCard.lines = ["Открыть полотно дат"] }
    // Use only the already-indexed canvas IDs; never fabricate a preview or
    // render another live canvas on the landing screen.
    boardsCard.lines = displayedBoards.isEmpty
      ? [indexError != nil ? "Не удалось прочитать библиотеку" : indexLoading ? "Загрузка досок…" : "Нет отдельных досок", "Открыть доски"]
      : displayedBoards.prefix(3).map { $0.name }
    sketchResult.entries = sketchEntries
    sketchResult.thumbnail = nil; sketchResult.thumbnailName = nil; sketchResult.thumbnailObjectCount = nil
    sketchResult.errors = 0
    scanInProgress = false
    updateSketchCard(); sketchTable.reloadData()
    needsLayout = true
  }
  private func updateSketchCard() {
    sketchState.stringValue = sketchResult.entries.isEmpty ? "Здесь появятся доски." : "\(sketchResult.entries.count) досок"
  }

  @objc private func submitCapture() {
    let text = (capture.currentEditor() as? NSTextView)?.string ?? capture.stringValue
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      window?.makeFirstResponder(capture); return
    }
    if onAction(.capture(text)) {
      capture.stringValue = ""
      if let root = activeRoot { captureDrafts.removeValue(forKey: root) }
    }
  }
  @objc private func submitSearch() {
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if !query.isEmpty { _ = onAction(.search(query)) }
  }
  @objc private func openSettings() { _ = onAction(.settings) }
  @objc private func openNotes() { _ = onAction(.notes) }
  @objc private func openBoards() { _ = onAction(.openBoardScope) }
  @objc private func openMap() { _ = onAction(.openMap) }
  @objc private func openPlan() { _ = onAction(.plan) }
  @objc private func openTaskBoard() { _ = onAction(.taskBoard) }
  @objc private func continueNote() {
    if resumeCurrent { _ = onAction(.resume) }
    else if let url = resumeURL { _ = onAction(.continueNote(url)) }
  }
  @objc private func openSketches() { _ = onAction(.sketchFilter) }
  /// Called only after model/link/backlink regression verification.
  func enableConnectionMap() { connectionMap.showsEdges = true }
  func refreshConnections(graph: NoteLinkGraph?, currentURL: URL?, loading: Bool = false, error: String? = nil) {
    connectionGraph = graph
    // The persisted maps have their own route; the derived Markdown graph
    // is not a preview of these maps and must never disable their entry.
    if let error {
      connectionSummaryLines = ["Не удалось прочитать связи"]
      connectionState.toolTip = error
    } else {
      connectionState.toolTip = nil
      if loading { connectionSummaryLines = ["Загрузка связей…"] }
      else if let graph {
        let preferred = graph.links.filter { $0.source == currentURL || $0.target == currentURL }
        let preview = preferred.isEmpty ? graph.links : preferred
        var lines = preview.prefix(3).map { $0.source.deletingPathExtension().lastPathComponent + "  →  " + $0.target.deletingPathExtension().lastPathComponent }
        if let source = currentURL {
          let unavailable = graph.unresolvedDetails(from: source)
          if !unavailable.isEmpty {
            lines = Array(lines.prefix(2))
            lines.append("Недоступные ссылки: \(unavailable.count)")
          }
        }
        connectionSummaryLines = lines.isEmpty ? ["Связей пока нет", "Вставить ссылку на заметку"] : lines
      } else { connectionSummaryLines = ["Связи недоступны"] }
    }
    let nodes = graph?.nodes ?? []
    let current = currentURL?.standardizedFileURL
    if graph != nil, !loading, error == nil {
      if connectionCurrentURL != current || connectionSourceURL.map({ !nodes.contains($0) }) == true {
        connectionSourceURL = current.flatMap { nodes.contains($0) ? $0 : nil }
      }
      connectionCurrentURL = current
      if connectionSourceURL == nil, let current, nodes.contains(current) { connectionSourceURL = current }
    }
    connectionPicker.isEnabled = !nodes.isEmpty && error == nil && !loading
    connectionPicker.title = connectionSourceURL?.deletingPathExtension().lastPathComponent ?? "Выбрать заметку"
    connectionPicker.setAccessibilityLabel("Заметка для просмотра ссылок: " + connectionPicker.title)
    connectionInsert.isEnabled = connectionSourceURL != nil && graph != nil && error == nil && !loading
    updateConnectionMap(error: error, loading: loading)
  }
  private func updateConnectionMap(error: String? = nil, loading: Bool = false) {
    let incoming = connectionIncomingURLs, outgoing = connectionOutgoingURLs
    let unavailable = connectionUnavailableLinks
    connectionMap.set(source: error != nil || loading ? nil : connectionSourceURL,
      incoming: error != nil || loading ? [] : incoming, outgoing: error != nil || loading ? [] : outgoing,
      unavailable: error != nil || loading ? [] : unavailable)
    if error != nil { connectionState.stringValue = "Не удалось прочитать связи" }
    else if loading { connectionState.stringValue = "Загрузка связей…" }
    else if connectionSourceURL != nil {
      let broken = unavailable.count
      connectionState.stringValue = incoming.isEmpty && outgoing.isEmpty && broken == 0 ? "У этой заметки пока нет связей" :
        "\(incoming.count) входящих · \(outgoing.count) исходящих"
      if broken > 0 { connectionState.stringValue += " · \(broken) недоступных ссылок" }
    } else { connectionState.stringValue = "Выбери заметку для просмотра текстовых ссылок." }
  }
  /// Supplementary directional link details, not a landing direction or the graph route.
  func showLinkDetails() {
    connectionMap.showsEdges = false // The real graph has its own Notes action.
    isShowingConnections = true; isShowingSketches = false; lastSectionWasConnections = true
    landingViews.forEach { $0.isHidden = true }
    sketchViews.forEach { $0.isHidden = true }
    connectionViews.forEach { $0.isHidden = false }
    scroll.contentView.scroll(to: .zero)
    needsLayout = true
    window?.makeFirstResponder(connectionPicker.isEnabled ? connectionPicker : back)
  }
  @objc private func selectConnectionSource() {
    guard connectionSourcePicker == nil, let window, let root = activeRoot,
          let graph = connectionGraph, !graph.nodes.isEmpty else { return }
    let picker = NativeNoteLinkPicker(owner: window, candidates: graph.nodes, current: nil,
      root: root, title: "Выбрать заметку", confirmTitle: "Показать связи") { [weak self] url in
        guard let self else { return }
        self.connectionSourcePicker = nil
        guard self.activeRoot == root, let url,
              self.connectionGraph?.nodes.contains(url) == true else { return }
        self.connectionSourceURL = url
        self.connectionPicker.title = url.deletingPathExtension().lastPathComponent
        self.connectionPicker.setAccessibilityLabel("Заметка для просмотра ссылок: " + self.connectionPicker.title)
        self.connectionInsert.isEnabled = true
        self.updateConnectionMap()
      }
    connectionSourcePicker = picker
    picker.present()
  }
  @objc private func insertConnection() { _ = onAction(.insertLink(connectionSourceURL)) }

  @objc private func createSketch() { _ = onAction(.createSketch) }
  func numberOfRows(in tableView: NSTableView) -> Int { sketchResult.entries.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard sketchResult.entries.indices.contains(row) else { return nil }
    let id = NSUserInterfaceItemIdentifier("nativeHomeSketchOpen")
    let button = tableView.makeView(withIdentifier: id, owner: self) as? ModernButton
      ?? ModernButton(title: "", target: self, action: #selector(openSketchRow(_:)))
    let entry = sketchResult.entries[row]
    button.identifier = id; button.target = self; button.action = #selector(openSketchRow(_:))
    button.title = entry.name
    button.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: nil)
    button.imagePosition = .imageLeading
    button.setAccessibilityLabel("Открыть доску «\(entry.name)»")
    button.alignment = .left; button.tag = row
    return button
  }
  @objc private func openSketchRow(_ button: NSButton) {
    guard sketchResult.entries.indices.contains(button.tag) else { return }
    _ = onAction(.openSketch(sketchResult.entries[button.tag].url))
  }
  @objc private func openSelectedSketch() {
    let row = sketchTable.selectedRow
    guard sketchResult.entries.indices.contains(row) else { return }
    _ = onAction(.openSketch(sketchResult.entries[row].url))
  }
}
