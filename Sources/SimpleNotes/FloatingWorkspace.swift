import Cocoa

struct WorkspacePanelFrame: Codable, Equatable {
  var x: CGFloat
  var y: CGFloat
  var width: CGFloat
  var height: CGFloat
}

/// The existing editor/sidebar are hosted intact. No second editor or file model.
final class WorkspacePanelHeader: NSView {
  var onDragLocation: ((NSPoint) -> Void)?
  var onMove: ((CGFloat, CGFloat) -> Void)?
  var onFinish: (() -> Void)?
  var onDoubleClick: (() -> Void)?
  var isLocked = false
  var showsDragMark = false
  var stablePosition = false
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard showsDragMark, !isLocked else { return }
    let mark = CGRect(x: bounds.midX - 18, y: bounds.midY - 1, width: 36, height: 2)
    ModernPalette.muted.withAlphaComponent(0.55).setFill()
    NSBezierPath(roundedRect: mark, xRadius: 1, yRadius: 1).fill()
  }
  weak var titleLabel: NSTextField?
  private(set) var dragStartedOnTitle = false
  override func resetCursorRects() { if !isLocked && !stablePosition { addCursorRect(bounds, cursor: .openHand) } }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    if hit is NSButton || hit is NSPopUpButton || hit is NSSegmentedControl { return hit }
    return self
  }
  private var gestureStart: NSPoint?
  override func mouseDown(with event: NSEvent) {
    guard !isLocked else { return }
    if event.clickCount == 2 { onDoubleClick?(); return }
    guard !stablePosition else { return }
    gestureStart = event.locationInWindow
    if let titleLabel {
      dragStartedOnTitle = titleLabel.bounds.insetBy(dx: -4, dy: -5).contains(titleLabel.convert(event.locationInWindow, from: nil))
    }
  }
  override func mouseDragged(with event: NSEvent) {
    guard !isLocked, let start = gestureStart else { return }
    onMove?(event.locationInWindow.x - start.x, start.y - event.locationInWindow.y)
    onDragLocation?(event.locationInWindow)
  }
  override func mouseUp(with event: NSEvent) {
    guard gestureStart != nil else { return }
    gestureStart = nil; dragStartedOnTitle = false; onFinish?()
  }

}

final class WorkspacePanelGrip: NSView {
  var onResize: ((CGFloat, CGFloat) -> Void)?
  var onFinish: (() -> Void)?
  var isLocked = false
  override func resetCursorRects() { if !isLocked { addCursorRect(bounds, cursor: .crosshair) } }
  override func draw(_ dirtyRect: NSRect) {
    guard !isLocked else { return }
    ModernPalette.muted.withAlphaComponent(0.35).setStroke()
    let line = NSBezierPath()
    line.move(to: NSPoint(x: 4, y: 4)); line.line(to: NSPoint(x: 11, y: 11))
    line.move(to: NSPoint(x: 8, y: 4)); line.line(to: NSPoint(x: 11, y: 7))
    line.stroke()
  }
  private var gestureStart: NSPoint?
  override func mouseDown(with event: NSEvent) { if !isLocked { gestureStart = event.locationInWindow } }
  override func mouseDragged(with event: NSEvent) {
    guard !isLocked, let start = gestureStart else { return }
    onResize?(event.locationInWindow.x - start.x, start.y - event.locationInWindow.y)
  }
  override func mouseUp(with event: NSEvent) {
    guard gestureStart != nil else { return }
    gestureStart = nil; onFinish?()
  }

}

struct WorkspaceResizeEdges: OptionSet {
  let rawValue: Int
  static let left = Self(rawValue: 1), right = Self(rawValue: 2)
  static let top = Self(rawValue: 4), bottom = Self(rawValue: 8)
}

final class WorkspacePanelView: NSView {
  var resizeEnabled = true
  var showingCanvas = false { didSet { window?.invalidateCursorRects(for: self) } }
  var onEdgeResize: ((CGFloat, CGFloat, WorkspaceResizeEdges) -> Void)?
  var onEdgeFinish: (() -> Void)?
  private func edges(at point: NSPoint) -> WorkspaceResizeEdges {
    var result: WorkspaceResizeEdges = []
    let inset: CGFloat = 7
    let corner: CGFloat = 14
    let fromTop = isFlipped ? point.y : bounds.height - point.y
    // Broad square corner targets stay reachable inside the rounded outline.
    if (point.x < corner || point.x > bounds.width - corner)
      && (fromTop < corner || fromTop > bounds.height - corner) {
      result.insert(point.x < corner ? .left : .right)
      result.insert(fromTop < corner ? .top : .bottom)
      return result
    }
    if point.x < inset { result.insert(.left) }
    if point.x > bounds.width - inset { result.insert(.right) }
    if fromTop < inset { result.insert(.top) }
    if fromTop > bounds.height - inset { result.insert(.bottom) }
    return result
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    guard bounds.contains(local), !isHidden else { return nil }
    let contentHit = super.hitTest(point)
    if contentHit is NSButton || contentHit is NSPopUpButton || contentHit is NSSegmentedControl { return contentHit }
    if resizeEnabled && !header.isLocked && bounds.contains(local) && !edges(at: local).isEmpty { return self }
    return contentHit ?? self
  }
  private var pointerTracking: NSTrackingArea?
  override func updateTrackingAreas() {
    if let area = pointerTracking { removeTrackingArea(area) }
    let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
    pointerTracking = area; addTrackingArea(area)
    super.updateTrackingAreas()
  }
  override func cursorUpdate(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let edge = edges(at: point)
    if resizeEnabled && !header.isLocked && !edge.isEmpty {
      let horizontal = edge.contains(.left) || edge.contains(.right)
      let vertical = edge.contains(.top) || edge.contains(.bottom)
      if horizontal && vertical {
        Self.diagonalCursor(descending: edge.contains(.left) == edge.contains(.top)).set()
      } else { (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set() }
    } else {
      if showingCanvas { return }
      let hit = hitTest(convert(point, to: superview))
      if hit is NSTextView || (hit as? NSTextField)?.isEditable == true { NSCursor.iBeam.set() }
      else if hit === header && !header.isLocked && !header.stablePosition { NSCursor.openHand.set() }
      else { NSCursor.arrow.set() }
    }
  }
  override func resetCursorRects() {
    if !showingCanvas { addCursorRect(bounds, cursor: .arrow) }
    guard resizeEnabled, !header.isLocked else { return }
    addCursorRect(NSRect(x: 0, y: 7, width: 7, height: max(0, bounds.height - 14)), cursor: .resizeLeftRight)
    addCursorRect(NSRect(x: bounds.width - 7, y: 7, width: 7, height: max(0, bounds.height - 14)), cursor: .resizeLeftRight)
    addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: 7), cursor: .resizeUpDown)
    addCursorRect(NSRect(x: 0, y: bounds.height - 7, width: bounds.width, height: 7), cursor: .resizeUpDown)
    let corner: CGFloat = 14
    for x in [CGFloat(0), bounds.width - corner] {
      for y in [CGFloat(0), bounds.height - corner] {
        let sameDiagonal = (x == 0) == (y != 0)
        addCursorRect(NSRect(x: x, y: y, width: corner, height: corner),
          cursor: Self.diagonalCursor(descending: sameDiagonal))
      }
    }
  }
  private static let descendingCursor = makeDiagonalCursor(descending: true)
  private static let ascendingCursor = makeDiagonalCursor(descending: false)
  private static func diagonalCursor(descending: Bool) -> NSCursor { descending ? descendingCursor : ascendingCursor }
  private static func makeDiagonalCursor(descending: Bool) -> NSCursor {
    if #available(macOS 15.0, *) {
      return NSCursor.frameResize(position: descending ? .topLeft : .topRight, directions: .all)
    }
    let symbol = descending ? "arrow.up.left.and.arrow.down.right" : "arrow.up.right.and.arrow.down.left"
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Изменить ширину и высоту")!
    let cursor = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
      image.draw(in: rect.insetBy(dx: 3, dy: 3)); return true
    }
    return NSCursor(image: cursor, hotSpot: NSPoint(x: 12, y: 12))
  }
  private var gestureStart: NSPoint?
  private var gestureEdges: WorkspaceResizeEdges = []
  override func mouseDown(with event: NSEvent) {
    guard resizeEnabled, !header.isLocked else { return }
    gestureEdges = edges(at: convert(event.locationInWindow, from: nil))
    if !gestureEdges.isEmpty { gestureStart = event.locationInWindow }
  }
  override func mouseDragged(with event: NSEvent) {
    guard resizeEnabled, !header.isLocked, let start = gestureStart else { return }
    onEdgeResize?(event.locationInWindow.x - start.x, start.y - event.locationInWindow.y, gestureEdges)
  }
  override func mouseUp(with event: NSEvent) {
    guard gestureStart != nil else { return }
    gestureStart = nil; gestureEdges = []; onEdgeFinish?()
  }

  let header = WorkspacePanelHeader()
  let grip = WorkspacePanelGrip()
  let label = NSTextField(labelWithString: "")
  let closeButton = ModernButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Скрыть панель")!, target: nil, action: nil)
  var onClose: (() -> Void)?
  @objc private func closePanel() { onClose?() }
  let controls = NSStackView()
  let body: NSView
  var bodyLeading: NSLayoutConstraint!
  var contentTop: NSLayoutConstraint!
  var layoutConstraints: [NSLayoutConstraint] = []
  init(body: NSView, title: String) {
    self.body = body
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true; layer?.cornerRadius = 24; layer?.masksToBounds = true
    layer?.borderWidth = 1
    header.translatesAutoresizingMaskIntoConstraints = false
    body.translatesAutoresizingMaskIntoConstraints = false
    grip.translatesAutoresizingMaskIntoConstraints = false
    label.stringValue = title
    header.titleLabel = label
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.lineBreakMode = .byTruncatingTail
    controls.orientation = .horizontal; controls.spacing = 7
    controls.translatesAutoresizingMaskIntoConstraints = false
    closeButton.setButtonType(.momentaryChange); closeButton.state = .off
    closeButton.role = .plain; closeButton.target = self; closeButton.action = #selector(closePanel)
    closeButton.toolTip = "Скрыть панель"
    closeButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
    closeButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
    let line = NSStackView(views: [closeButton, label, NSView(), controls])
    line.spacing = 8; line.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(line)
    addSubview(header); addSubview(body); addSubview(grip)
    bodyLeading = body.leadingAnchor.constraint(equalTo: leadingAnchor)
    contentTop = body.topAnchor.constraint(equalTo: topAnchor, constant: 42)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor), header.leadingAnchor.constraint(equalTo: leadingAnchor),
      header.trailingAnchor.constraint(equalTo: trailingAnchor), header.heightAnchor.constraint(equalToConstant: 42),
      line.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18),
      line.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14),
      line.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      bodyLeading, body.trailingAnchor.constraint(equalTo: trailingAnchor),
      body.bottomAnchor.constraint(equalTo: bottomAnchor), contentTop,
      grip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      grip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 5),
      grip.widthAnchor.constraint(equalToConstant: 16), grip.heightAnchor.constraint(equalToConstant: 16),
    ])
    setAccessibilityLabel(title)
  }
  required init?(coder: NSCoder) { fatalError() }
  func applyStyle() {
    layer?.backgroundColor = ModernPalette.surface.cgColor
    layer?.borderColor = ModernPalette.line.withAlphaComponent(0.5).cgColor
    label.textColor = ModernPalette.muted
    header.layer?.backgroundColor = ModernPalette.surface.cgColor
    grip.needsDisplay = true
  }
}

final class WorkspaceInspectorDocument: NSView {
  override var isFlipped: Bool { true }
}

final class WorkspaceTextPanel: NSWindowController {
  unowned let app: NotesApp
  let stack = NSStackView()
  private var lastSource = ""
  let inspectorScroll = NSScrollView()
  var onContentChanged: (() -> Void)?
  private let horizontalInset: CGFloat = 14
  private let topInset: CGFloat = 8
  private let bottomInset: CGFloat = 12
  init(app: NotesApp) {
    self.app = app
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 440),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "Сведения и оглавление"
    panel.minSize = NSSize(width: 260, height: 240)
    panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
    super.init(window: panel)
    let scroll = inspectorScroll
    scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay; scroll.borderType = .noBorder; scroll.drawsBackground = false
    let document = WorkspaceInspectorDocument(); document.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
    stack.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack); scroll.documentView = document
    panel.contentView = scroll
    NSLayoutConstraint.activate([
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: horizontalInset),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -horizontalInset),
      stack.topAnchor.constraint(equalTo: document.topAnchor, constant: topInset),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -bottomInset),
    ])
    panel.center(); panel.setFrameAutosaveName("Workspace.Info")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func close() {
    if let panel = window { panel.parent?.removeChildWindow(panel) }
    super.close()
  }
  func refresh() {
    let source = app.editor.string + app.titleField.stringValue + (app.currentURL?.path ?? "") + String(app.dirty) + app.selectedTopicPath
    guard source != lastSource || stack.arrangedSubviews.isEmpty else { return }
    lastSource = source
    stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
    func label(_ text: String, heading: Bool = false) {
      let view = NSTextField(wrappingLabelWithString: text)
      view.font = .systemFont(ofSize: heading ? 13 : 11, weight: heading ? .medium : .regular)
      view.textColor = heading ? ModernPalette.text : ModernPalette.muted
      stack.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    func divider() {
      let line = NSBox(); line.boxType = .separator
      stack.addArrangedSubview(line)
      line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    func row(_ views: [NSView]) {
      let group = NSStackView(views: views); group.spacing = 6
      stack.addArrangedSubview(group)
      group.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    func caption(_ text: String) -> NSTextField {
      let field = NSTextField(labelWithString: text)
      field.font = .systemFont(ofSize: 11, weight: .medium)
      field.textColor = ModernPalette.muted
      field.lineBreakMode = .byTruncatingMiddle
      return field
    }
    let body = app.editor.string
    let words = body.split(whereSeparator: \.isWhitespace).count
    let status = caption(app.dirty ? "Изменено · не сохранено" : app.currentURL == nil ? "Черновик" : "На диске")
    status.textColor = app.dirty ? .systemOrange : ModernPalette.muted
    row([caption("Слов  \(words)"), caption("Знаков  \(body.count)"), caption("Чтение ≈ \(max(1, (words + 199) / 200)) мин"), NSView()])
    row([status, NSView()])
    typealias Entry = (title: String, offset: Int, line: Int, depth: Int)
    var headings: [Entry] = []
    var line = 0
    var fence: String?
    let sourceText = body as NSString
    var offset = 0
    while offset < sourceText.length {
      let lineOffset = offset
      var end = 0, contentEnd = 0
      sourceText.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
      offset = end
      let text = sourceText.substring(with: NSRange(location: lineOffset, length: contentEnd - lineOffset))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let marker = String(text.prefix(3))
      defer { line += 1 }
      if marker == "```" || marker == "~~~" {
        if fence == nil { fence = marker } else if fence == marker { fence = nil }
        continue
      }
      guard fence == nil, !text.isEmpty, lineOffset <= sourceText.length else { continue }
      if let prefix = text.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
        headings.append((String(text[prefix.upperBound...]), lineOffset, line, text.prefix { $0 == "#" }.count - 1))
      }
    }
    func navigation(_ title: String, _ entries: [Entry], task: Bool = false) {
      guard !entries.isEmpty else { return }
      divider(); label(title, heading: true)
      for entry in entries {
        let button = NSButton(title: entry.title, target: self, action: #selector(jump(_:)))
        button.identifier = NSUserInterfaceItemIdentifier("\(entry.offset):\(entry.line)")
        button.alignment = .left; button.isBordered = false
        button.font = .systemFont(ofSize: 12, weight: entry.depth == 0 && !task ? .medium : .regular)
        button.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.toolTip = "Перейти к строке \(entry.line + 1) · " + entry.title
        let icon = NSImageView(image: NSImage(systemSymbolName: task ? "square" : "chevron.right", accessibilityDescription: nil)!)
        icon.contentTintColor = ModernPalette.accent
        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: CGFloat(entry.depth * 12)).isActive = true
        row([indent, icon, button, NSView()])
      }
    }
    navigation("Оглавление", headings)
    if let url = app.currentURL {
      divider()
      let file = ModernButton(title: "Показать в Finder", target: self, action: #selector(revealFile))
      file.controlSize = .small
      let path = caption(app.relativePath(url)); path.toolTip = url.path
      path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      row([path, NSView(), file])
      let link = ModernButton(title: "Скопировать ссылку", target: self, action: #selector(copyNoteLink))
      link.controlSize = .small
      row([link, NSView()])
      if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
        label("Изменено  " + DateFormatter.localizedString(from: modified, dateStyle: .medium, timeStyle: .short))
      }
    }
    window?.backgroundColor = ModernPalette.surface
    onContentChanged?()
  }
  func measuredBodyHeight(at width: CGFloat) -> CGFloat {
    let contentWidth = max(1, width - 2 * horizontalInset)
    let rows = stack.arrangedSubviews.filter { !$0.isHidden }
    let content = rows.reduce(CGFloat.zero) { height, row in
      if let field = row as? NSTextField, let cell = field.cell {
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: contentWidth, height: 10_000))
        return height + ceil(size.height)
      }
      return height + ceil(row.fittingSize.height)
    }
    return topInset + content + CGFloat(max(0, rows.count - 1)) * stack.spacing + bottomInset
  }
  @objc private func copyNoteLink() {
    guard let url = app.currentURL else { return }
    let link = NoteCalendarText.link(root: app.root, path: app.relativePath(url))
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(link.absoluteString, forType: .string)
  }
  @objc private func revealFile() {
    if let url = app.currentURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }
  @objc private func jump(_ sender: NSButton) {
    guard let value = sender.identifier?.rawValue else { return }
    let coordinates = value.split(separator: ":").compactMap { Int($0) }
    guard coordinates.count == 2, coordinates[0] <= (app.editor.string as NSString).length else { return }
    let offset = coordinates[0]
    if app.quickMode { app.expandQuickNote() }
    app.showWindow()
    if let workspace = app.floatingWorkspace {
      if workspace.canvasBoard != nil { workspace.showRegularNote() }
      if workspace.standardLayout { workspace.recordActiveNote() }
      else { workspace.selectPanel("editor") }
    }
    if app.mode.selectedSegment == 1 {
      app.jumpToReadingHeading(line: coordinates[1])
      return
    }
    app.editor.setSelectedRange(NSRange(location: offset, length: 0))
    app.editor.scrollRangeToVisible(app.editor.selectedRange())
    app.window.makeFirstResponder(app.editor)
  }
}

private struct PanelGroup: Codable {
  var members: [String]
  var active: String
  var originals: [String: WorkspacePanelFrame]
}

private struct NamedWorkspaceLayout: Codable {
  var name: String
  var frames: [String: WorkspacePanelFrame]
  var visible: [String]
  var group: PanelGroup?
}

final class PanelTabButton: NSButton {
  static let side: CGFloat = 28
  var isCurrentTab = false { didSet { needsDisplay = true } }
  var canvasSelectionFill: NSColor? { didSet { needsDisplay = true } }
  override func resetCursorRects() {
    super.resetCursorRects()
    if canvasSelectionFill != nil { addCursorRect(bounds, cursor: .arrow) }
  }
  var selectionRect: NSRect {
    let edge = min(Self.side, bounds.width, bounds.height)
    return NSRect(x: bounds.midX - edge / 2, y: bounds.midY - edge / 2, width: edge, height: edge)
  }
  override func draw(_ dirtyRect: NSRect) {
    if isCurrentTab {
      (canvasSelectionFill ?? ModernPalette.selection).setFill()
      NSBezierPath(roundedRect: selectionRect, xRadius: 8, yRadius: 8).fill()
    }
    super.draw(dirtyRect)
  }
  var detach: ((NSPoint) -> Void)?
  private var start: NSPoint?
  override func mouseDown(with event: NSEvent) {
    start = event.locationInWindow
    highlight(true)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start, let detach else { return }
    if abs(event.locationInWindow.x - start.x) > 32 {
      self.start = nil; highlight(false)
      detach(event.locationInWindow)
    }
  }
  override func mouseUp(with event: NSEvent) {
    highlight(false)
    guard start != nil else { return }
    start = nil
    if bounds.contains(convert(event.locationInWindow, from: nil)) { performClick(nil) }
  }
}

private final class PanelDropHint: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class FloatingWorkspace: NSObject, NSMenuDelegate {
  private(set) lazy var windowTabs = WorkspaceWindowTabs(app: app)
  private var group: PanelGroup?
  private var joinTimer: Timer?
  private var hoverTarget: String?
  private var latestDragPoint: NSPoint?
  private var embedded: [String: WorkspacePanelView] = [:]
  private var embeddedVisible: Set<String> = []
  private var lastBoardHostSize = NSSize.zero
  private var namedLayouts: [NamedWorkspaceLayout] = []
  private weak var layoutPicker: NSPopUpButton?
  private weak var layoutMenu: NSMenu?
  private static let embeddable = ["board"]
  private var joinedDuringDrag = false
  private var hint: PanelDropHint?
  private let rail = NSStackView()
  private var railOnCanvas = false
  private var boardOutForWidget = false
  private var railConstraints: [NSLayoutConstraint] = []
  private var panels: [(String, WorkspacePanelView)] {
    [("editor", main), ("sidebar", sidebar), ("tools", toolsPanel)] +
      Self.embeddable.compactMap { id in embedded[id].map { (id, $0) } }
  }
  private func panel(_ id: String) -> WorkspacePanelView {
    embedded[id] ?? (id == "sidebar" ? sidebar : id == "tools" ? toolsPanel : main)
  }
  private func descriptor(_ id: String) -> (title: String, symbol: String) {
    switch id {
    case "editor": return ("Заметка", "square.and.pencil")
    case "sidebar": return ("Библиотека", "books.vertical")
    case "board": return ("Полотно дат", "square.grid.2x2")
    case "reminders": return ("Напоминания", "bell")
    default: return ("Сведения и оглавление", "list.bullet.rectangle")
    }
  }
  private func hostedController(_ id: String) -> NSWindowController? {
    switch id {
    case "board":
      if app.dateBoardController == nil { app.dateBoardController = DateBoardController(app: app) }
      return app.dateBoardController
    case "reminders":
      if app.remindersController == nil { app.remindersController = RemindersWindowController(app: app) }
      return app.remindersController
    default: return nil
    }
  }
  @discardableResult
  private func embed(_ id: String) -> WorkspacePanelView? {
    if let existing = embedded[id] { return existing }
    guard let window = hostedController(id)?.window, window.attachedSheet == nil,
      let content = window.contentView else { return nil }
    if windowTabs.contains(window) { windowTabs.separate(window, closing: false) }
    window.orderOut(nil)
    window.contentView = NSView()
    let view = WorkspacePanelView(body: content, title: descriptor(id).title)
    view.isHidden = true
    embedded[id] = view
    host.addSubview(view)
    view.layoutConstraints = [view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      view.topAnchor.constraint(equalTo: host.topAnchor), view.widthAnchor.constraint(equalToConstant: 640),
      view.heightAnchor.constraint(equalToConstant: 440)]
    NSLayoutConstraint.activate(view.layoutConstraints)
    view.onClose = { [weak self] in self?.setVisible(id, false) }
    view.header.onMove = { [weak self] dx, dy in self?.move(id, dx: dx, dy: dy) }
    view.header.onFinish = { [weak self] in self?.finishGesture() }
    view.header.onDoubleClick = { [weak self] in self?.maximize(id) }
    view.grip.onResize = { [weak self] dx, dy in self?.resize(id, dx: dx, dy: dy) }
    view.grip.onFinish = { [weak self] in self?.finishGesture() }
    view.onEdgeResize = { [weak self] dx, dy, edges in self?.resize(id, dx: dx, dy: dy, edges: edges) }
    view.onEdgeFinish = { [weak self] in self?.finishGesture() }
    configureDrag(id)
    view.header.isLocked = locked; view.grip.isLocked = locked
    view.applyStyle()
    return view
  }
  @discardableResult
  func presentEmbedded(_ id: String) -> Bool {
    guard Self.embeddable.contains(id) else { return false }
    if id == "board", boardOutForWidget, let controller = app.dateBoardController {
      _ = presentWidgetBoard(controller)
      return true
    }
    if app.quickMode { app.expandQuickNote() }
    if app.readingFocus.isActive { app.leaveReadingFocus() }
    if embedded[id] == nil, let window = hostedController(id)?.window,
      window.isVisible || windowTabs.contains(window) {
      window.makeKeyAndOrderFront(nil)
      return true
    }
    guard let view = embed(id) else { return false }
    embeddedVisible.insert(id)
    if groupedPanels.contains(id) { selectPanel(id) }
    app.showWindow()
    view.isHidden = false
    activatePanel(containing: view)
    layout(); saveLayout(); refreshControls()
    return true
  }
  // A widget link temporarily borrows the same view to avoid a second writer to
  // the board store. It does not change the workspace tab group or saved layout.
  func presentWidgetBoard(_ controller: DateBoardController) -> Bool {
    guard let board = controller.window else { return false }
    if windowTabs.showMemberFromWidget(board) { return true }
    guard let panel = embedded["board"] else { return false }
    guard app.window.attachedSheet == nil || boardOutForWidget else { return true }
    if !boardOutForWidget {
      let body = panel.body
      let pins = panel.constraints.filter { $0.firstItem === body || $0.secondItem === body }
      NSLayoutConstraint.deactivate(pins)
      body.removeFromSuperview()
      board.contentView = body
      body.translatesAutoresizingMaskIntoConstraints = true
      controller.setHostedInWorkspace(false)
      boardOutForWidget = true
      lastBoardHostSize = .zero
      panel.isHidden = true
      controller.didCloseWidgetWindow = { [weak self, weak panel, weak board] in
        guard let self, let panel, let board else { return }
        board.contentView = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(body, positioned: .below, relativeTo: panel.header)
        NSLayoutConstraint.activate(pins)
        self.boardOutForWidget = false
        self.lastBoardHostSize = .zero
        self.layout()
      }
    }
    if standardLayout { layout() }
    if board.isMiniaturized { board.deminiaturize(nil) }
    controller.showWindow(nil)
    board.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    return true
  }
  func openIndependentPanel(_ id: String) {
    guard !locked, !(id == "board" && boardOutForWidget), let view = embedded[id], let window = hostedController(id)?.window,
      app.window.attachedSheet == nil else { return }
    if id == "board" { app.dateBoardController?.setHostedInWorkspace(false) }
    let currentFrame = app.window.convertToScreen(view.convert(view.bounds, to: nil))
    cancelJoin()
    removeMember(id)
    embeddedVisible.remove(id)
    embedded.removeValue(forKey: id)
    NSLayoutConstraint.deactivate(view.layoutConstraints)
    view.body.removeFromSuperview()
    window.contentView = view.body
    view.body.translatesAutoresizingMaskIntoConstraints = true
    view.removeFromSuperview()
    if id == "board" { lastBoardHostSize = .zero }
    window.setContentSize(NSSize(width: max(currentFrame.width, window.contentMinSize.width),
      height: max(currentFrame.height - 42, window.contentMinSize.height)))
    window.setFrameOrigin(currentFrame.origin)
    if !window.titlebarAccessoryViewControllers.contains(where: { $0.view.identifier?.rawValue == "redockWorkspacePanel" }) {
      let accessory = NSTitlebarAccessoryViewController()
      accessory.layoutAttribute = .right
      let button = NSButton(image: NSImage(systemSymbolName: "arrow.down.right.and.arrow.up.left", accessibilityDescription: "Вернуть в основное окно")!,
        target: self, action: #selector(returnToWorkspace(_:)))
      button.frame = NSRect(x: 0, y: 0, width: 34, height: 24)
      button.identifier = NSUserInterfaceItemIdentifier("redockWorkspacePanel")
      button.isBordered = false; button.toolTip = "Вернуть в основное окно"
      accessory.view = button; window.addTitlebarAccessoryViewController(accessory)
    }
    window.makeKeyAndOrderFront(nil)
    layout(); saveLayout(); refreshControls()
  }
  @objc private func returnToWorkspace(_ sender: NSButton) {
    guard let window = sender.window, window.attachedSheet == nil,
      let id = Self.embeddable.first(where: { hostedController($0)?.window === window }),
      embed(id) != nil else { return }
    if standardLayout && id == "board" { _ = showStandardPlanning(.board) }
    else { _ = presentEmbedded(id) }
  }
  private func hideEmbedded(_ id: String) {
    embeddedVisible.remove(id)
    embedded[id]?.isHidden = true
    if let window = hostedController(id)?.window, window.isVisible || windowTabs.contains(window) {
      window.close()
    }
    layout(); saveLayout()
  }
  var groupedPanels: [String] { group?.members ?? [] }
  var activePanel: String? { group?.active }
  private func configureDrag(_ id: String) {
    let header = panel(id).header
    header.onDragLocation = { [weak self] point in self?.trackJoin(id, at: point) }
    header.toolTip = Self.embeddable.contains(id)
      ? "Перетащи заголовок, чтобы объединить или отделить панель"
      : "Перетащи заголовок на другую панель"
  }
  @objc private func cancelPanelHover() { cancelJoin() }
  private func cancelJoin() {
    joinTimer?.invalidate(); joinTimer = nil
    if let target = hoverTarget, target != "@edge" { panel(target).applyStyle() }
    hoverTarget = nil
    hint?.removeFromSuperview(); hint = nil
    for (_, panel) in panels { panel.alphaValue = 1 }
  }
  private func destination(_ id: String, at point: NSPoint) -> String? {
    guard !locked, !app.quickMode, !app.readingFocus.isActive else { return nil }
    for case let view as WorkspacePanelView in host.subviews.reversed() {
      guard view !== panel(id), !view.isHidden, view.bounds.contains(view.convert(point, from: nil)) else { continue }
      guard view.header.bounds.contains(view.header.convert(point, from: nil)) else { return nil }
      return panels.first { $0.1 === view }?.0
    }
    return nil
  }
  private func dragDestination(_ id: String, at point: NSPoint) -> String? {
    if let target = destination(id, at: point) { return target }
    guard !locked, !app.quickMode, !app.readingFocus.isActive, let view = embedded[id],
      view.header.dragStartedOnTitle, app.window.attachedSheet == nil else { return nil }
    let local = host.convert(point, from: nil)
    let bounds = host.bounds
    guard bounds.insetBy(dx: -22, dy: -22).contains(local) else { return nil }
    let edge = min(local.x - bounds.minX, bounds.maxX - local.x, local.y - bounds.minY, bounds.maxY - local.y)
    return edge <= 19 ? "@edge" : nil
  }
  private func trackJoin(_ id: String, at point: NSPoint) {
    guard !joinedDuringDrag else { return }
    latestDragPoint = point
    let target = dragDestination(id, at: point)
    guard target != hoverTarget else { return }
    cancelJoin()
    guard let target else { return }
    hoverTarget = target
    if target != "@edge" { panel(target).layer?.borderColor = ModernPalette.accent.cgColor }
    panel(id).alphaValue = 0.74
    let message = PanelDropHint(labelWithString: target == "@edge" ? "Удерживай для отдельного окна" : "Удерживай для объединения")
    message.font = .systemFont(ofSize: 11, weight: .medium)
    message.alignment = .center
    message.textColor = ModernPalette.text
    message.wantsLayer = true; message.layer?.cornerRadius = 9
    message.layer?.backgroundColor = ModernPalette.selection.blended(withFraction: 0.74, of: ModernPalette.surface)?.cgColor
    message.frame = NSRect(x: 12, y: panel(id).bounds.height - 74, width: 190, height: 26)
    panel(id).addSubview(message); hint = message
    let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
      guard let self else { return }
      defer { self.cancelJoin() }
      guard self.hoverTarget == target, let latest = self.latestDragPoint,
            self.dragDestination(id, at: latest) == target,
            self.dragStart[id] != nil, self.app.window.isVisible else { return }
      self.joinedDuringDrag = true
      if target == "@edge" { self.openIndependentPanel(id); self.finishGesture() }
      else { self.combine(id, with: target) }
    }
    joinTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  private func combine(_ source: String, with target: String) {
    guard let destination = frames[target], let original = dragStart[source] else { return }
    var combined = group ?? PanelGroup(members: [], active: source, originals: [:])
    for id in [target, source] where !combined.members.contains(id) {
      combined.members.append(id)
      combined.originals[id] = id == source ? original : frames[id]
    }
    combined.active = source
    var shared = destination
    shared.width = max(shared.width, combined.members.contains("editor") ? 600 : 460)
    shared.height = max(360, shared.height)
    shared.x = min(shared.x, max(16, host.bounds.width - shared.width - 16))
    shared.y = min(shared.y, max(16, host.bounds.height - shared.height - 16))
    for id in combined.members {
      frames[id] = shared
      maximized.removeValue(forKey: id)
    }
    group = combined
    rebuildRail()
    layout(); saveLayout()
  }
  private var shouldOverlayRailOnCanvas: Bool {
    !standardLayout && group?.active == "editor" && canvasBoard != nil && !app.quickMode
  }
  private func rebuildRail() {
    NSLayoutConstraint.deactivate(railConstraints); railConstraints.removeAll()
    rail.removeFromSuperview()
    rail.arrangedSubviews.forEach { rail.removeArrangedSubview($0); $0.removeFromSuperview() }
    for (_, view) in panels { view.bodyLeading.constant = 0 }
    railOnCanvas = shouldOverlayRailOnCanvas
    let canvasRailTop: CGFloat = 12
    let canvasRailVerticalInsets: CGFloat = 4
    canvasBoard?.dockedTabsTopClearance = railOnCanvas ? canvasRailTop + PanelTabButton.side + canvasRailVerticalInsets : 0
    guard let group, !app.quickMode, !standardLayout else { return }
    let active = panel(group.active)
    // Canvas tabs sit over the upper left, above the independently scrolling
    // tool dock. Neither the drawing area nor the dock's x position is inset.
    active.bodyLeading.constant = railOnCanvas ? 0 : 40
    rail.orientation = railOnCanvas ? .horizontal : .vertical
    rail.spacing = railOnCanvas ? 2 : 5
    rail.identifier = railOnCanvas ? NSUserInterfaceItemIdentifier("canvasDockedPanelTabs") : nil
    rail.translatesAutoresizingMaskIntoConstraints = false
    rail.edgeInsets = railOnCanvas ? NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
                                   : NSEdgeInsets(top: 4, left: 3, bottom: 4, right: 3)
    rail.wantsLayer = true
    rail.layer?.cornerRadius = railOnCanvas ? 9 : 13
    rail.layer?.borderWidth = railOnCanvas ? 0.5 : 0
    rail.layer?.backgroundColor = ModernPalette.sidebar.cgColor
    for id in group.members {
      let (title, symbol) = descriptor(id)
      let tab = PanelTabButton()
      tab.identifier = NSUserInterfaceItemIdentifier(id)
      tab.target = self; tab.action = #selector(choosePanel(_:))
      tab.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
      tab.imagePosition = .imageOnly; tab.isBordered = false; tab.title = ""
      tab.setAccessibilityLabel(title)
      tab.toolTip = locked ? title : title + " · Потяни в сторону, чтобы отделить"
      tab.isCurrentTab = id == group.active
      tab.contentTintColor = id == group.active ? ModernPalette.accent : ModernPalette.muted
      if !locked {
        tab.detach = { [weak self] point in self?.detachPanel(id, at: point) }
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Отделить панель", action: #selector(detachFromMenu(_:)), keyEquivalent: "")
        item.target = self; item.representedObject = id; tab.menu = menu
      }
      rail.addArrangedSubview(tab)
      NSLayoutConstraint.activate([tab.widthAnchor.constraint(equalToConstant: PanelTabButton.side),
        tab.heightAnchor.constraint(equalToConstant: PanelTabButton.side)])
    }
    active.addSubview(rail)
    if railOnCanvas {
      railConstraints = [rail.leadingAnchor.constraint(equalTo: active.leadingAnchor, constant: 10),
                         rail.topAnchor.constraint(equalTo: active.topAnchor, constant: canvasRailTop)]
      refreshCanvasRailStyle()
    } else {
      railConstraints = [rail.leadingAnchor.constraint(equalTo: active.leadingAnchor, constant: 4),
                         rail.topAnchor.constraint(equalTo: active.topAnchor, constant: 46)]
    }
    NSLayoutConstraint.activate(railConstraints)
  }

  @objc private func refreshCanvasRailStyle() {
    guard railOnCanvas, let canvasBoard else { return }
    canvasBoard.effectiveAppearance.performAsCurrentDrawingAppearance {
      let background = FreeCanvasAppearance.background(app.defaults)
      let foreground = FreeCanvasAppearance.foreground(app.defaults)
      let selection = background.blended(withFraction: 0.13, of: foreground) ?? background
      rail.layer?.backgroundColor = (background.blended(withFraction: 0.035, of: foreground) ?? background).cgColor
      rail.layer?.borderColor = foreground.withAlphaComponent(0.18).cgColor
      for case let tab as PanelTabButton in rail.arrangedSubviews {
        tab.canvasSelectionFill = selection
        tab.contentTintColor = foreground.withAlphaComponent(tab.isCurrentTab ? 0.93 : 0.73)
        tab.window?.invalidateCursorRects(for: tab)
      }
    }
  }
  @objc private func choosePanel(_ button: NSButton) {
    if let id = button.identifier?.rawValue { selectPanel(id) }
  }
  func selectPanel(_ id: String) {
    guard !standardLayout, !app.quickMode, group?.members.contains(id) == true, group?.active != id else { return }
    group?.active = id
    if id == "tools" { info?.refresh() }
    activatePanel(containing: panel(id))
    rebuildRail(); layout(); saveLayout()
    if id == "editor" {
      if let canvasBoard { canvasBoard.focusCanvas() }
      else if app.mode.selectedSegment == 0 { app.window.makeFirstResponder(app.editor) }
    }
  }
  @objc private func detachFromMenu(_ item: NSMenuItem) {
    if let id = item.representedObject as? String { detachPanel(id, at: nil) }
  }
  func detachPanel(_ id: String, at point: NSPoint?) {
    guard !locked, groupedPanels.contains(id) else { return }
    removeMember(id)
    if let point, var frame = frames[id] {
      let position = host.convert(point, from: nil)
      frame.x = max(16, min(position.x - 60, host.bounds.width - frame.width - 16))
      frame.y = max(16, min(host.bounds.height - position.y - 20, host.bounds.height - frame.height - 16))
      frames[id] = frame
    }
    activatePanel(containing: panel(id))
    layout(); saveLayout()
  }
  private func removeMember(_ id: String) {
    guard var old = group, old.members.contains(id) else { return }
    maximized.removeValue(forKey: "group")
    old.members.removeAll { $0 == id }
    frames[id] = old.originals.removeValue(forKey: id) ?? frames[id]
    if old.active == id { old.active = old.members[0] }
    if old.members.count == 1 {
      let last = old.members[0]
      frames[last] = old.originals[last] ?? frames[last]
      group = nil
    } else { group = old }
    panel(id).isHidden = false
    panel(old.active).isHidden = false
    rebuildRail()
  }
  private func restoreGroup() {
    guard let data = app.defaults.data(forKey: "workspacePanelGroup"),
          let saved = try? JSONDecoder().decode(PanelGroup.self, from: data),
          saved.members.count >= 2, Set(saved.members).count == saved.members.count,
          saved.members.contains(saved.active),
          saved.members.allSatisfy({ frames[$0] != nil && saved.originals[$0] != nil }),
          !saved.members.contains("sidebar") || app.menuVisible,
          !saved.members.contains("editor") || !main.isHidden else { return }
    for id in saved.members where Self.embeddable.contains(id) {
      guard embed(id) != nil else { return }
      embeddedVisible.insert(id)
    }
    group = saved
    if saved.members.contains("tools") { showTool("info", visible: true) }
    rebuildRail()
  }

  unowned let app: NotesApp
  let host: NSView
  let main: WorkspacePanelView
  let sidebar: WorkspacePanelView
  let read = ModernButton(title: "Чтение", target: nil, action: nil)
  let more = ModernPopUpButton(frame: .zero, pullsDown: true)
  let viewMenu = NSMenu(title: "Вид")
  let canvasDragHandle = WorkspacePanelHeader()
  var canvasBoard: FreeCanvasView?
  var canvasBoardID: UUID?
  var suspendedCanvas: SuspendedNoteCanvas?
  // Stable layout uses independent state; never overwrite saved floating layouts.
  var standardLayout: Bool { app.defaults.object(forKey: "standardWorkspaceLayout") as? Bool ?? true }
  private enum StandardOverlay { case none, places, notes }
  private var standardOverlay: StandardOverlay = .none
  private var standardShowPlaces = true
  private var standardShowList = true
  private var standardFocus = false
  private var standardInspector = false
  private var standardInspectorOverlayRequested = false
  private var standardPlanningContent = false
  var isStandardPlanningVisible: Bool { standardLayout && standardPlanningContent && !app.quickMode }
  private var detachedInspectorVisible = false
  private var standardRouting = false
  var standardPlanning: NativePlanningWorkspace?
  private var standardNavigation: NativeLibraryNavigation?
  private var nativeEditorChrome: NativeNoteEditorChrome?
  private weak var floatingCanvasButton: NSButton?
  private weak var libraryTrashButton: NSView?
  private var navigationToggle: NSButton?
  private var notesToggle: NSButton?
  private weak var titlebarGear: NSButton?
  private var standardInstalled = false
  var unsavedCanvasDocuments: [URL: [UUID: FreeCanvasDocument]] = [:]
  private(set) var frames: [String: WorkspacePanelFrame] = [:]
  private var dragStart: [String: WorkspacePanelFrame] = [:]
  private var collapsePending: Set<String> = []
  private var maximized: [String: WorkspacePanelFrame] = [:]
  private var timer: Timer?
  private var activationMonitor: Any?
  deinit { if let monitor = activationMonitor { NSEvent.removeMonitor(monitor) }; timer?.invalidate() }
  func activatePanel(containing view: NSView) {
    guard !standardLayout else { return }
    var current: NSView? = view
    while let candidate = current {
      if let panel = candidate as? WorkspacePanelView, panel.superview === host {
        if host.subviews.last !== panel {
          host.addSubview(panel, positioned: .above, relativeTo: nil)
          panel.window?.invalidateCursorRects(for: panel)
        }
        return
      }
      current = candidate.superview
    }
  }
  var info: WorkspaceTextPanel?
  var toolsPanel: WorkspacePanelView!
  let toolsTabs = NSTabView()
  private let toolSwitches = NSStackView()
  var toolItems: [String: NSTabViewItem] = [:]
  var libraryActionsMenu: NSMenu?
  var refreshWheel: ModernButton?
  var refreshStatus: NSTextField?
  var libraryCount: NSTextField?
  var contextFormat: ContextFormatBar!
  private var toolsBeforeQuick = false
  private var hasToolsLayout = false
  private var titleDividerOffset: NSLayoutConstraint?
  private var titleDividerThickness: NSLayoutConstraint?
  var settingsChecks: [String: NSSwitch] = [:]
  var compact: Bool { !app.defaults.bool(forKey: "workspaceFullTools") }
  var locked: Bool { app.defaults.bool(forKey: "workspaceLocked") }
  var snap: Bool { app.defaults.object(forKey: "workspaceSnap") as? Bool ?? true }
  private var adjusting = false
  private var isQuick = false
  private var framesBeforeQuick: [String: WorkspacePanelFrame]?
  private var keepInspectorHeightAfterQuick = false
  func beginQuickWorkspace() {
    if !standardLayout { framesBeforeQuick = frames }
  }
  func endQuickWorkspace() {
    if let previous = framesBeforeQuick {
      frames = previous; framesBeforeQuick = nil
      // Quick entry is not a request to resize an existing inspector. Hold its
      // frame until the next deliberate note selection or inspector action.
      keepInspectorHeightAfterQuick = true
    }
    layout()
  }
  private var statusLeading: NSLayoutConstraint?
  private var statusBottom: NSLayoutConstraint?
  private var compactStatusConstraints: [NSLayoutConstraint] = []
  private var compactSidebarHeights: [NSLayoutConstraint] = []
  private var sidebarLabelTop: NSLayoutConstraint?
  private var legacyFindLeading: NSLayoutConstraint?
  private var compactFindLeading: NSLayoutConstraint?
  private let titleDivider = NSView()
  private var legacyEditorLayout: [NSLayoutConstraint] = []
  private var compactEditorLayout: [NSLayoutConstraint] = []
  private var bodyWithoutSearch: NSLayoutConstraint?
  private var bodyWithSearch: NSLayoutConstraint?
  private var folderRow: NSView?
  init(app: NotesApp, editor: NSView, sidebar: NSView, host: NSView) {
    self.app = app; self.host = host
    self.main = WorkspacePanelView(body: editor, title: "Заметка")
    self.sidebar = WorkspacePanelView(body: sidebar, title: "Библиотека")
    super.init()
  }
  static func install(app: NotesApp) -> FloatingWorkspace? {
    guard let host = app.window?.contentView, let editor = app.editorScroll.superview else { return nil }
    // Deactivate only the outer layout; the live editor's own constraints stay intact.
    let old = host.constraints.filter { constraint in
      [constraint.firstItem as? NSView, constraint.secondItem as? NSView].contains { $0 === editor || $0 === app.sidebarView }
    }
    NSLayoutConstraint.deactivate(old)
    app.sidebarWidth.isActive = false
    editor.removeFromSuperview(); app.sidebarView.removeFromSuperview()
    let workspace = FloatingWorkspace(app: app, editor: editor, sidebar: app.sidebarView, host: host)
    for (id, panel) in [("editor", workspace.main), ("sidebar", workspace.sidebar)] {
      host.addSubview(panel)
      panel.onClose = { [weak workspace] in workspace?.setVisible(id, false) }
      panel.layoutConstraints = [panel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
        panel.topAnchor.constraint(equalTo: host.topAnchor), panel.widthAnchor.constraint(equalToConstant: 500),
        panel.heightAnchor.constraint(equalToConstant: 500)]
      NSLayoutConstraint.activate(panel.layoutConstraints)
      panel.header.onMove = { [weak workspace] dx, dy in workspace?.move(id, dx: dx, dy: dy) }
      panel.header.onFinish = { [weak workspace] in workspace?.finishGesture() }
      panel.header.onDoubleClick = { [weak workspace] in workspace?.maximize(id) }
      panel.grip.onResize = { [weak workspace] dx, dy in workspace?.resize(id, dx: dx, dy: dy) }
      panel.grip.onFinish = { [weak workspace] in workspace?.finishGesture() }
      panel.onEdgeResize = { [weak workspace] dx, dy, edges in workspace?.resize(id, dx: dx, dy: dy, edges: edges) }
      panel.onEdgeFinish = { [weak workspace] in workspace?.finishGesture() }
    }
    let canvasHandle = workspace.canvasDragHandle
    canvasHandle.translatesAutoresizingMaskIntoConstraints = false
    canvasHandle.identifier = NSUserInterfaceItemIdentifier("canvasWindowDragHandle")
    canvasHandle.setAccessibilityLabel("Перетащить окно полотна")
    canvasHandle.showsDragMark = true
    canvasHandle.isHidden = true
    canvasHandle.onMove = { [weak workspace] dx, dy in workspace?.move("editor", dx: dx, dy: dy) }
    canvasHandle.onFinish = { [weak workspace] in workspace?.finishGesture() }
    canvasHandle.onDoubleClick = { [weak workspace] in workspace?.maximize("editor") }
    workspace.main.addSubview(canvasHandle)
    NSLayoutConstraint.activate([
      canvasHandle.centerXAnchor.constraint(equalTo: workspace.main.centerXAnchor),
      canvasHandle.topAnchor.constraint(equalTo: workspace.main.topAnchor, constant: 8),
      canvasHandle.widthAnchor.constraint(equalToConstant: 104),
      canvasHandle.heightAnchor.constraint(equalToConstant: 13),
    ])
    workspace.activationMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak workspace] event in
      if let workspace = workspace, event.window === workspace.app.window,
        let hit = workspace.host.hitTest(workspace.host.convert(event.locationInWindow, from: nil)) {
        workspace.activatePanel(containing: hit)
      }
      return event
    }
    let accessory = NSTitlebarAccessoryViewController()
    accessory.layoutAttribute = .right
    let gear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Настройки")!, target: app, action: #selector(NotesApp.showSettings))
    gear.frame = NSRect(x: 0, y: 0, width: 36, height: 26)
    gear.isBordered = false
    gear.toolTip = "Настройки"
    gear.contentTintColor = .secondaryLabelColor
    accessory.view = gear
    workspace.titlebarGear = gear
    app.window.addTitlebarAccessoryViewController(accessory)
    workspace.installToolsPanel()
    _ = workspace.windowTabs
    NotificationCenter.default.addObserver(workspace, selector: #selector(cancelPanelHover), name: NSApplication.didResignActiveNotification, object: nil)
    NotificationCenter.default.addObserver(workspace, selector: #selector(refreshCanvasRailStyle),
      name: FreeCanvasAppearance.notification, object: nil)
    for (id, _) in workspace.panels { workspace.configureDrag(id) }
    workspace.configureControls()
    workspace.captureCompactConstraints()
    workspace.installContextFormat()
    workspace.restoreLayout()
    workspace.installStandardWorkspace()
    workspace.installViewMenu()
    workspace.timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak workspace] _ in
      guard let workspace = workspace else { return }
      if workspace.isVisible("info") { workspace.info?.refresh() }
      workspace.refreshControls()
    }
    return workspace
  }
  private func installToolsPanel() {
    toolsTabs.tabViewType = .noTabsNoBorder
    toolsTabs.translatesAutoresizingMaskIntoConstraints = false
    toolsPanel = WorkspacePanelView(body: toolsTabs, title: "Инструменты")
    host.addSubview(toolsPanel)
    toolsPanel.layoutConstraints = [toolsPanel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      toolsPanel.topAnchor.constraint(equalTo: host.topAnchor), toolsPanel.widthAnchor.constraint(equalToConstant: 660),
      toolsPanel.heightAnchor.constraint(equalToConstant: 400)]
    NSLayoutConstraint.activate(toolsPanel.layoutConstraints)
    toolsPanel.isHidden = true
    toolsPanel.label.isHidden = true
    toolSwitches.spacing = 4
    toolsPanel.controls.addArrangedSubview(toolSwitches)
    toolsPanel.header.onMove = { [weak self] dx, dy in self?.move("tools", dx: dx, dy: dy) }
    toolsPanel.header.onFinish = { [weak self] in self?.finishGesture() }
    toolsPanel.onEdgeResize = { [weak self] dx, dy, edges in self?.resize("tools", dx: dx, dy: dy, edges: edges) }
    toolsPanel.onEdgeFinish = { [weak self] in self?.finishGesture() }
    toolsPanel.onClose = { [weak self] in self?.setVisible("info", false) }
  }
  @objc private func hideTools() { toolsPanel.isHidden = true; refreshControls() }
  private func rebuildToolSwitches() {
    toolSwitches.arrangedSubviews.forEach { toolSwitches.removeArrangedSubview($0); $0.removeFromSuperview() }
    toolSwitches.addArrangedSubview(NSTextField(labelWithString: "Сведения и оглавление"))
  }
  private func showTool(_ id: String, visible: Bool) {
    keepInspectorHeightAfterQuick = false
    if !visible { hideTools(); return }
    if info == nil {
      let controller = WorkspaceTextPanel(app: app)
      info = controller
      controller.onContentChanged = { [weak self] in self?.layout() }
      let item = NSTabViewItem(identifier: "info")
      let content = controller.window!.contentView!
      controller.window!.contentView = NSView()
      item.view = content
      toolItems["info"] = item
      toolsTabs.addTabViewItem(item)
      rebuildToolSwitches()
    }
    info?.refresh()
    toolsPanel.isHidden = false
    if !standardLayout, !hasToolsLayout, let editor = frames["editor"] {
      let width = min(390, max(320, editor.width - 32))
      frames["tools"] = WorkspacePanelFrame(x: editor.x + max(16, editor.width - width - 16),
        y: editor.y + 64, width: width, height: 150)
      hasToolsLayout = true
    }
    host.addSubview(toolsPanel, positioned: .above, relativeTo: nil)
    layout(); saveLayout()
  }
  private func installContextFormat() {
    contextFormat = ContextFormatBar(app: app)
    let bar = contextFormat!; bar.translatesAutoresizingMaskIntoConstraints = false
    main.body.addSubview(bar)
    NSLayoutConstraint.activate([bar.leadingAnchor.constraint(greaterThanOrEqualTo: main.body.leadingAnchor, constant: 12),
      bar.trailingAnchor.constraint(equalTo: main.body.trailingAnchor, constant: -24),
      bar.bottomAnchor.constraint(equalTo: main.body.bottomAnchor, constant: -62), bar.heightAnchor.constraint(equalToConstant: 38)])
    app.titleField.cell?.wraps = true; app.titleField.cell?.isScrollable = false
    app.titleField.cell?.usesSingleLineMode = false
    app.titleField.maximumNumberOfLines = 0; app.titleField.lineBreakMode = .byWordWrapping
  }
  func updateContextFormatting() { contextFormat?.update() }
  func refreshNoteBoardAvailability() { nativeEditorChrome?.refresh(forceRead: true) }
  func recordActiveNote() {
    if !app.quickMode { keepInspectorHeightAfterQuick = false }
    if standardLayout, standardInstalled {
      let hadNotesOverlay = standardOverlay == .notes && host.bounds.width < 850
      standardNavigation?.selectSection(.notes)
      standardPlanningContent = false
      standardPlanning?.setActive(false)
      standardOverlay = .none
      layout()
      if hadNotesOverlay && app.window.firstResponder === app.outline {
        if let canvasBoard { canvasBoard.focusCanvas() }
        else if app.mode.selectedSegment == 0 { app.window.makeFirstResponder(app.editor) }
        else if let preview = app.preview { app.window.makeFirstResponder(preview) }
      }
    } else { selectPanel("editor") }
    refreshControls()
  }
  private func captureCompactConstraints() {
    folderRow = app.topics.superview
    let body = main.body
    legacyEditorLayout = body.constraints.filter {
      (($0.firstItem as? NSView) === app.titleField && $0.firstAttribute == .top)
      || (($0.firstItem as? NSView) === app.editorScroll && $0.firstAttribute == .top)
      || (($0.firstItem as? NSView) === app.workspaceFindBar && $0.firstAttribute == .top)
    }
    titleDivider.translatesAutoresizingMaskIntoConstraints = false
    titleDivider.wantsLayer = true; titleDivider.isHidden = true
    body.addSubview(titleDivider)
    titleDividerOffset = titleDivider.topAnchor.constraint(equalTo: app.titleField.bottomAnchor, constant: 4)
    titleDividerThickness = titleDivider.heightAnchor.constraint(equalToConstant: 0.5)
    compactEditorLayout = [
      app.titleField.topAnchor.constraint(equalTo: body.topAnchor, constant: 12),
      titleDivider.leadingAnchor.constraint(equalTo: app.titleField.leadingAnchor),
      titleDivider.trailingAnchor.constraint(equalTo: app.titleField.trailingAnchor),
      titleDividerOffset!, titleDividerThickness!
    ]
    bodyWithoutSearch = app.editorScroll.topAnchor.constraint(equalTo: titleDivider.bottomAnchor, constant: 6)
    if let find = app.workspaceFindBar {
      compactEditorLayout.append(find.topAnchor.constraint(equalTo: titleDivider.bottomAnchor, constant: 8))
      bodyWithSearch = app.editorScroll.topAnchor.constraint(equalTo: find.bottomAnchor, constant: 8)
    }

    for view in [app.groupingButton, app.groupingStatus, app.workspaceSidebarHeading].compactMap({ $0 }) {
      compactSidebarHeights.append(view.heightAnchor.constraint(equalToConstant: 0))
    }
    sidebarLabelTop = sidebar.body.constraints.first { ($0.firstItem as? NSView) === app.workspaceSidebarHeading && $0.firstAttribute == .top }
    statusLeading = main.body.constraints.first { ($0.firstItem as? NSView) === app.status && $0.firstAttribute == .leading }
    statusBottom = main.body.constraints.first { ($0.firstItem as? NSView) === app.status && $0.firstAttribute == .bottom }
    if let save = app.saveNoteButton {
      compactStatusConstraints = [app.status.leadingAnchor.constraint(equalTo: main.body.leadingAnchor, constant: 24),
        app.status.centerYAnchor.constraint(equalTo: save.centerYAnchor),
        app.status.trailingAnchor.constraint(lessThanOrEqualTo: save.leadingAnchor, constant: -12)]
    }
  }
  private func configureControls() {
    if let bar = app.workspaceFindBar {
      legacyFindLeading = main.body.constraints.first { ($0.firstItem as? NSView) === bar && $0.firstAttribute == .leading }
      compactFindLeading = bar.leadingAnchor.constraint(equalTo: main.body.leadingAnchor, constant: 24)
    }
    let search = ModernButton()
    search.role = .plain
    search.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Поиск в заметке")
    search.imagePosition = .imageOnly
    search.toolTip = "Поиск в заметке · ⌘F"
    search.target = app; search.action = #selector(NotesApp.toggleNoteFind)
    search.widthAnchor.constraint(equalToConstant: 28).isActive = true
    main.controls.addArrangedSubview(search)
    read.font = .systemFont(ofSize: 11)
    read.role = .plain; read.target = self; read.action = #selector(toggleReading)
    read.imagePosition = .imageLeading
    more.addItem(withTitle: "Действия"); more.isBordered = false
    more.setAccessibilityLabel("Действия с заметкой")
    func add(_ title: String, _ action: Selector) {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = app
      more.menu?.addItem(item)
    }
    add("Чтение на всё окно", #selector(NotesApp.toggleReadingFocus))
    add("На полотно дат…", #selector(NotesApp.addCurrentNoteToDateBoard))
    let inspector = ModernButton(image: NSImage(systemSymbolName: "list.bullet.rectangle", accessibilityDescription: "Сведения и оглавление")!, target: self, action: #selector(toggleInspector))
    inspector.imagePosition = .imageOnly
    inspector.toolTip = "Сведения, задачи и оглавление"
    inspector.widthAnchor.constraint(equalToConstant: 28).isActive = true
    main.controls.addArrangedSubview(inspector)

    more.menu?.addItem(.separator())
    add("История изменений…", #selector(NotesApp.showNoteHistory))
    add("Экспорт PDF…", #selector(NotesApp.showPDFSettings))


    main.controls.addArrangedSubview(read)
    let openCanvas = ModernButton()
    openCanvas.role = .plain
    openCanvas.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: nil)
      ?? NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
    openCanvas.imagePosition = .imageOnly
    openCanvas.identifier = NSUserInterfaceItemIdentifier("editorOpenFreeCanvas")
    openCanvas.setAccessibilityLabel("Открыть полотно")
    openCanvas.target = self
    openCanvas.action = #selector(showFreeCanvas)
    openCanvas.widthAnchor.constraint(equalToConstant: 28).isActive = true
    openCanvas.heightAnchor.constraint(equalToConstant: 28).isActive = true
    main.controls.addArrangedSubview(openCanvas)
    floatingCanvasButton = openCanvas
    let actions = ModernButton.menuTrigger("Действия с заметкой", target: self, action: #selector(noteActions(_:)))
    main.controls.addArrangedSubview(actions)
    let sideMore = ModernPopUpButton(frame: .zero, pullsDown: true)
    sideMore.addItem(withTitle: "Действия"); sideMore.isBordered = false
    for (title, action) in [("Новая папка…", #selector(NotesApp.addTopic)),
      ("Группировать по смыслу", #selector(NotesApp.groupNotesByMeaning))] {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = app; sideMore.menu?.addItem(item)
    }

    sideMore.setAccessibilityLabel("Действия библиотеки")
    let wheel = ModernButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Обновить список")!, target: app, action: #selector(NotesApp.refreshLibrary))
    wheel.role = .plain; wheel.wantsLayer = true; wheel.toolTip = "Обновить список"
    wheel.widthAnchor.constraint(equalToConstant: 24).isActive = true
    refreshWheel = wheel; wheel.translatesAutoresizingMaskIntoConstraints = false; sidebar.body.addSubview(wheel)
    let libraryActionButton = ModernButton.menuTrigger("Действия библиотеки", target: self, action: #selector(libraryActions(_:)))
    libraryActionsMenu = sideMore.menu
    sidebar.controls.addArrangedSubview(libraryActionButton)
    app.settingsButton.isHidden = true
    let trash = WorkspaceLibraryTrash(app: app)
    trash.translatesAutoresizingMaskIntoConstraints = false
    sidebar.body.addSubview(trash)
    libraryTrashButton = trash
    let count = NSTextField(labelWithString: "Всего (0)")
    count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    count.translatesAutoresizingMaskIntoConstraints = false
    sidebar.body.addSubview(count)
    libraryCount = count
    let librarySort = ModernButton(image: NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "Сортировка заметок")!,
      target: self, action: #selector(showLibrarySort(_:)))
    librarySort.role = .plain
    librarySort.imagePosition = .imageOnly
    librarySort.toolTip = "Сортировка заметок"
    librarySort.setAccessibilityLabel("Сортировка заметок")
    librarySort.translatesAutoresizingMaskIntoConstraints = false
    sidebar.body.addSubview(librarySort)
    let label = NSTextField(labelWithString: ""); label.font = .systemFont(ofSize: 10); label.textColor = ModernPalette.muted
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.translatesAutoresizingMaskIntoConstraints = false; sidebar.body.addSubview(label)
    if let top = sidebar.body.constraints.first(where: {
      ($0.secondItem as? NSView) === app.searchStatus && $0.secondAttribute == .bottom
        && $0.firstAttribute == .top && $0.firstItem is NSScrollView
    }) { top.constant = 32 }
    NSLayoutConstraint.activate([
      trash.leadingAnchor.constraint(equalTo: sidebar.body.leadingAnchor, constant: 13),
      trash.centerYAnchor.constraint(equalTo: app.refreshButton.centerYAnchor),
      trash.widthAnchor.constraint(equalToConstant: 94),
      trash.heightAnchor.constraint(equalToConstant: 26),
      count.leadingAnchor.constraint(equalTo: sidebar.body.leadingAnchor, constant: 14),
      count.topAnchor.constraint(equalTo: app.searchStatus.bottomAnchor, constant: 9),
      wheel.trailingAnchor.constraint(equalTo: sidebar.body.trailingAnchor, constant: -13),
      wheel.centerYAnchor.constraint(equalTo: count.centerYAnchor),
      librarySort.leadingAnchor.constraint(equalTo: count.trailingAnchor, constant: 5),
      librarySort.centerYAnchor.constraint(equalTo: count.centerYAnchor),
      librarySort.widthAnchor.constraint(equalToConstant: 24),
      librarySort.heightAnchor.constraint(equalToConstant: 24),
      label.leadingAnchor.constraint(greaterThanOrEqualTo: librarySort.trailingAnchor, constant: 4),
      label.trailingAnchor.constraint(equalTo: wheel.leadingAnchor, constant: -5),
      label.centerYAnchor.constraint(equalTo: count.centerYAnchor),
    ])
    refreshStatus = label
  }
  private func menuItem(_ title: String, _ id: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(togglePanel(_:)), keyEquivalent: "")
    item.target = self; item.representedObject = id
    return item
  }
  private func installViewMenu() {
    viewMenu.delegate = self
    let normal = NSMenuItem(title: "Обычная заметка", action: #selector(showRegularNote), keyEquivalent: "")
    normal.target = self
    viewMenu.addItem(normal)
    let canvas = NSMenuItem(title: "Свободное полотно", action: #selector(showFreeCanvas), keyEquivalent: "")
    canvas.target = self
    viewMenu.addItem(canvas)
    let zoomEditor = NSMenuItem(title: "Развернуть заметку / вернуть размер", action: #selector(toggleEditorSize), keyEquivalent: "")
    zoomEditor.target = self
    viewMenu.addItem(zoomEditor)
    let exportCanvas = NSMenuItem(title: "Экспортировать заметку и полотно…", action: #selector(exportFreeCanvasNote), keyEquivalent: "")
    exportCanvas.target = self
    viewMenu.addItem(exportCanvas)
    viewMenu.addItem(.separator())
    for (id, title) in panelChoices { viewMenu.addItem(menuItem(title, id)) }
    viewMenu.addItem(.separator())
    let reading = NSMenuItem(title: "Чтение / редактирование", action: #selector(toggleReading), keyEquivalent: "")
    reading.target = self; viewMenu.addItem(reading)
    viewMenu.addItem(menuItem("Рендер на всё окно", "readingFocus"))
    viewMenu.addItem(.separator())
    let standard = NSMenuItem(title: "Стандартный вид", action: #selector(restoreStandardWorkspace), keyEquivalent: "")
    standard.target = self; viewMenu.addItem(standard)
    let free = NSMenuItem(title: "Свободная раскладка", action: #selector(showDetachedWorkspace), keyEquivalent: "")
    free.target = self; viewMenu.addItem(free)
    viewMenu.addItem(.separator())
    let layouts = NSMenuItem(title: "Рабочее пространство", action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: "Рабочее пространство")
    submenu.delegate = self
    layoutMenu = submenu
    rebuildLayoutMenu()
    layouts.submenu = submenu; viewMenu.addItem(layouts)
    viewMenu.addItem(menuItem("Закрепить расположение панелей", "lock"))
    let settings = NSMenuItem(title: "Настройки панелей…", action: #selector(openSettings), keyEquivalent: "")
    settings.target = self; viewMenu.addItem(settings)
    let parent = NSMenuItem(title: "Вид", action: nil, keyEquivalent: "")
    parent.submenu = viewMenu
    NSApp.mainMenu?.insertItem(parent, at: max(1, (NSApp.mainMenu?.numberOfItems ?? 1) - 1))
  }
  var panelChoices: [(String, String)] { [("sidebar", "Библиотека в основном окне"), ("editor", "Заметка"),
    ("info", "Сведения и оглавление"), ("board", "Полотно дат"),
    ("reminders", "Все напоминания"),
    ("fullTools", "Полная панель редактора")] }
  func isVisible(_ id: String) -> Bool {
    if standardLayout && standardInstalled && !app.quickMode {
      switch id {
      case "sidebar": return !sidebar.isHidden
      case "editor": return !main.isHidden
      case "info": return standardInspector && !toolsPanel.isHidden
      case "board": return (standardPlanningContent && standardPlanning?.showingEmbeddedPanelID == "board")
        || app.dateBoardController?.window?.isVisible == true
      case "reminders": return (standardPlanningContent && standardPlanning?.showingEmbeddedPanelID == "reminders")
        || app.remindersController?.window?.isVisible == true
      default: break
      }
    }
    switch id {
    case "sidebar": return app.menuVisible && (!sidebar.isHidden || groupedPanels.contains("sidebar"))
    case "editor": return !main.isHidden || groupedPanels.contains("editor")
    case "info": return (!toolsPanel.isHidden || groupedPanels.contains("tools")) && toolItems["info"] != nil
    case "board": return embeddedVisible.contains(id) || app.dateBoardController?.window?.isVisible == true || windowTabs.contains(app.dateBoardController?.window)
    case "reminders": return embeddedVisible.contains(id) || app.remindersController?.window?.isVisible == true || windowTabs.contains(app.remindersController?.window)
    case "fullTools": return !compact
    case "lock": return locked
    case "readingFocus": return app.readingFocus.isActive
    default: return false
    }
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    for item in menu.items {
      if item.action == #selector(restoreStandardWorkspace) { item.state = standardLayout ? .on : .off }
      if item.action == #selector(showDetachedWorkspace) { item.state = standardLayout ? .off : .on }
      if item.action == #selector(showFreeCanvas) { item.state = canvasBoard == nil ? .off : .on }
      if item.action == #selector(showRegularNote) { item.state = canvasBoard == nil ? .on : .off }
      if let id = item.representedObject as? String { item.state = isVisible(id) ? .on : .off }
    }
  }
  func refreshControls() {
    read.title = app.mode.selectedSegment == 1 ? "Редактировать" : "Чтение"
    read.image = NSImage(systemSymbolName: app.mode.selectedSegment == 1 ? "square.and.pencil" : "book", accessibilityDescription: nil)
    main.label.stringValue = app.selectedTopicPath.isEmpty ? "Заметка" : app.selectedTopicPath
    let reading = app.mode.selectedSegment == 1 && !app.quickMode
    app.titleField.isHidden = reading
    titleDivider.isHidden = !compact || reading || app.quickMode
    titleDividerOffset?.constant = reading ? 0 : 4
    titleDividerThickness?.constant = reading ? 0 : 0.5
    bodyWithoutSearch?.constant = reading ? 0 : 6
    compactEditorLayout.first?.constant = reading ? 4 : 12
    if reading { app.titleHeight.constant = 0 }
    else if compact, !app.quickMode {
      let width = max(120, main.body.bounds.width - 48)
      let title = app.titleField.stringValue.isEmpty ? "Название заметки" : app.titleField.stringValue
      let rect = (title as NSString).boundingRect(with: NSSize(width: width, height: 10000),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: app.titleField.font ?? NSFont.systemFont(ofSize: 28)])
      app.titleHeight.constant = max(ceil((app.titleField.font?.ascender ?? 26) - (app.titleField.font?.descender ?? -7)) + 2, ceil(rect.height) + 2)
    } else if !app.quickMode { app.titleHeight.constant = max(44, app.titleHeight.constant) }
    app.refreshButton.isHidden = true
    refreshStatus?.stringValue = app.manualRefreshStarted != nil ? "Обновление…" : app.refreshButton.title == "✓ Обновлено" ? "Список обновлён" : app.refreshButton.title == "Повторить обновление" ? "Не удалось обновить" : ""
    refreshWheel?.isEnabled = app.manualRefreshStarted == nil
    if standardLayout && standardInstalled {
      sidebar.label.stringValue = standardNavigation?.scopeTitle ?? "Заметки"
      libraryCount?.stringValue = String(app.tree.count)
    } else {
      sidebar.label.stringValue = "Библиотека"
      libraryCount?.stringValue = "Всего (\(app.allNotes.reduce(0) { $0 + $1.noteCount }))"
    }
    nativeEditorChrome?.refresh()
    contextFormat?.update()
    for (id, control) in settingsChecks { control.state = isVisible(id) ? .on : .off }
  }
  @objc func toggleReading() {
    if isStandardPlanningVisible { recordActiveNote() }
    if canvasBoard != nil { showRegularNote() }
    if app.quickMode { app.expandQuickNote() }
    app.leaveReadingFocus()
    app.mode.selectedSegment = app.mode.selectedSegment == 1 ? 0 : 1
    app.changeMode(); refreshControls()
  }
  @objc private func noteActions(_ sender: NSButton) { showActions(more.menu!, from: sender) }
  @objc private func showLibrarySort(_ sender: NSButton) {
    let menu = NSMenu(title: "Сортировка заметок")
    for order in LibrarySortOrder.allCases {
      let item = NSMenuItem(title: order.titleText, action: #selector(changeLibrarySort(_:)), keyEquivalent: "")
      item.tag = order.rawValue
      item.target = self
      item.state = order == app.librarySortOrder ? .on : .off
      menu.addItem(item)
    }
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc private func changeLibrarySort(_ sender: NSMenuItem) {
    if let order = LibrarySortOrder(rawValue: sender.tag) { app.setLibrarySortOrder(order) }
  }
  @objc private func libraryActions(_ sender: NSButton) { if let menu = libraryActionsMenu { showActions(menu, from: sender) } }
  private func showActions(_ menu: NSMenu, from button: NSButton) {
    menuNeedsUpdate(menu)
    ModernDropdown.present(menu: menu, anchor: button, skipFirst: true)
  }
  @objc private func toggleInspector() {
    if !standardLayout && groupedPanels.contains("tools") { selectPanel("tools") }
    else { setVisible("info", !isVisible("info")) }
  }
  @objc func togglePanel(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    setVisible(id, !isVisible(id))
  }
  func setVisible(_ id: String, _ visible: Bool) {
    if app.quickMode { app.expandQuickNote() }
    if app.readingFocus.isActive { app.leaveReadingFocus() }
    if standardLayout && standardInstalled {
      switch id {
      case "sidebar": setSidebarVisible(visible); return
      case "editor": if visible { recordActiveNote() }; return
      case "info", "outline", "tools":
        standardInspector = visible
        standardInspectorOverlayRequested = visible
        showTool("info", visible: visible)
        layout(); return
      case "board":
        if visible { _ = showStandardPlanning(.board) } else { recordActiveNote() }
        return
      case "reminders":
        if visible { _ = showStandardPlanning(.reminders) } else { recordActiveNote() }
        return
      default: break
      }
    }
    let key = ["info", "outline"].contains(id) ? "tools" : id
    if groupedPanels.contains(key) {
      if visible { selectPanel(key); return }
      removeMember(key)
      layout(); saveLayout()
    }
    switch id {
    case "sidebar": app.setMenuVisible(visible)
    case "tools": toolsPanel.isHidden = !visible
    case "editor": main.isHidden = !visible; app.defaults.set(!visible, forKey: "workspaceEditorHidden")
    case "info", "outline": showTool(id, visible: visible)
    case "board": if visible { app.showDateBoard() } else { hideEmbedded(id) }
    case "reminders": if visible { app.showAllReminders() } else { app.remindersController?.close() }
    case "fullTools": app.defaults.set(visible, forKey: "workspaceFullTools"); applyCompactChrome()
    case "lock": app.defaults.set(visible, forKey: "workspaceLocked"); applyStyle()
    case "readingFocus": app.toggleReadingFocus()
    default: break
    }
    refreshControls()
  }
  @objc func openSettings() {
    app.showSettings()
    app.settingsController?.workspaceTabs?.selectTabViewItem(withIdentifier: "Панели")
  }
  func makeSettings() -> NSView {
    let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
    let heading = NSTextField(labelWithString: "Панели и рабочее пространство")
    heading.font = .systemFont(ofSize: 18, weight: .semibold); stack.addArrangedSubview(heading)
    let hint = NSTextField(wrappingLabelWithString: "Удерживай заголовок над другой панелью, чтобы объединить их. У края окна панель отделится.")
    hint.textColor = .secondaryLabelColor; stack.addArrangedSubview(hint)
    let picker = ModernPopUpButton(frame: .zero, pullsDown: false)
    picker.setAccessibilityLabel("Мои раскладки")
    layoutPicker = picker
    let save = ModernButton(title: "Сохранить текущую…", target: self, action: #selector(saveNamedLayout))
    let open = ModernButton(title: "Применить", target: self, action: #selector(applyPickedLayout))
    let remove = ModernButton(title: "Удалить", target: self, action: #selector(removePickedLayout))
    let layouts = NSStackView(views: [picker, save, open, remove]); layouts.spacing = 6
    stack.addArrangedSubview(layouts)
    rebuildLayoutMenu()
    for (id, title) in panelChoices + [("lock", "Закрепить расположение панелей")] {
      let check = NSSwitch(); check.target = self; check.action = #selector(settingsToggle(_:)); check.controlSize = .small; check.setAccessibilityLabel(title)
      check.identifier = NSUserInterfaceItemIdentifier(id); settingsChecks[id] = check
      let row = NSStackView(views: [NSTextField(labelWithString: title), NSView(), check])
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    let reset = ModernButton(title: "Сбросить расположение", target: self, action: #selector(resetLayout))
    stack.addArrangedSubview(reset)
    refreshControls()
    return stack
  }
  @objc private func settingsToggle(_ sender: NSSwitch) {
    guard let id = sender.identifier?.rawValue else { return }; setVisible(id, sender.state == .on)
  }
  private func rebuildLayoutMenu(selected: String? = nil) {
    let choice = selected ?? layoutPicker?.titleOfSelectedItem
    layoutPicker?.removeAllItems()
    if namedLayouts.isEmpty { layoutPicker?.addItem(withTitle: "Нет сохранённых раскладок"); layoutPicker?.isEnabled = false }
    else { layoutPicker?.addItems(withTitles: namedLayouts.map(\.name)); layoutPicker?.isEnabled = true }
    if let choice { layoutPicker?.selectItem(withTitle: choice) }
    guard let menu = layoutMenu else { return }
    menu.removeAllItems()
    let save = menu.addItem(withTitle: "Сохранить текущую…", action: #selector(saveNamedLayout), keyEquivalent: "")
    save.target = self
    for layout in namedLayouts {
      let item = menu.addItem(withTitle: layout.name, action: #selector(openNamedLayout(_:)), keyEquivalent: "")
      item.target = self; item.representedObject = layout.name
    }
    menu.addItem(.separator())
    let reset = menu.addItem(withTitle: "Сбросить расположение", action: #selector(resetLayout), keyEquivalent: "")
    reset.target = self
  }
  private func persistNamedLayouts(selected: String? = nil) {
    if let data = try? JSONEncoder().encode(namedLayouts) { app.defaults.set(data, forKey: "namedWorkspaceLayouts") }
    rebuildLayoutMenu(selected: selected)
  }
  @objc private func saveNamedLayout() {
    guard !app.quickMode else { return }
    guard !standardLayout else { app.showError("Сохранение расположения панелей доступно в свободной раскладке."); return }
    let alert = NSAlert()
    alert.messageText = "Сохранить раскладку"
    alert.informativeText = "Сохраняются расположение, видимость и группы панелей."
    alert.addButton(withTitle: "Сохранить"); alert.addButton(withTitle: "Отмена")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    field.placeholderString = "Название раскладки"
    alert.accessoryView = field; alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    if namedLayouts.contains(where: { $0.name == name }) {
      let overwrite = NSAlert()
      overwrite.messageText = "Заменить раскладку «\(name)»?"
      overwrite.addButton(withTitle: "Заменить"); overwrite.addButton(withTitle: "Отмена")
      guard overwrite.runModal() == .alertFirstButtonReturn else { return }
    }
    saveLayout(named: name)
  }
  func saveLayout(named name: String) {
    guard !standardLayout else { return }
    let ids = ["editor", "sidebar", "info", "fullTools"] + Self.embeddable
    namedLayouts.removeAll { $0.name == name }
    namedLayouts.append(NamedWorkspaceLayout(name: name, frames: frames, visible: ids.filter { isVisible($0) }, group: group))
    persistNamedLayouts(selected: name)
  }
  @objc private func openNamedLayout(_ sender: NSMenuItem) {
    if let name = sender.representedObject as? String { applyLayout(named: name) }
  }
  @objc private func applyPickedLayout() {
    if let name = layoutPicker?.titleOfSelectedItem { applyLayout(named: name) }
  }
  @objc private func removePickedLayout() {
    guard let name = layoutPicker?.titleOfSelectedItem, namedLayouts.contains(where: { $0.name == name }) else { return }
    namedLayouts.removeAll { $0.name == name }; persistNamedLayouts()
  }
  func applyLayout(named name: String) {
    guard let saved = namedLayouts.first(where: { $0.name == name }) else { return }
    setStandardLayout(false)
    app.leaveReadingFocus()
    if app.quickMode { app.expandQuickNote() }
    cancelJoin(); group = nil; maximized.removeAll()
    frames = defaultFrames().merging(saved.frames) { _, rhs in rhs }
    let visible = Set(saved.visible)
    app.setMenuVisible(visible.contains("sidebar"))
    main.isHidden = !visible.contains("editor")
    app.defaults.set(main.isHidden, forKey: "workspaceEditorHidden")
    if visible.contains("info") { showTool("info", visible: true) } else { toolsPanel.isHidden = true }
    for id in Self.embeddable {
      if visible.contains(id) {
        if embed(id) != nil { embeddedVisible.insert(id) }
      } else { hideEmbedded(id) }
    }
    if let savedGroup = saved.group, savedGroup.members.count >= 2,
      savedGroup.members.contains(savedGroup.active),
      savedGroup.members.allSatisfy({ id in panels.contains(where: { $0.0 == id }) }) { group = savedGroup }
    app.defaults.set(visible.contains("fullTools"), forKey: "workspaceFullTools")
    rebuildRail(); layout(); applyCompactChrome(); saveLayout(); refreshControls()
  }
  @objc func resetLayout() {
    if standardLayout { restoreStandardWorkspace() } else { preset("calm") }
  }
  // Existing focus/reset tests keep using this internal hook. Factory layouts are not offered in the UI.
  func preset(_ id: String) {
    app.leaveReadingFocus()
    if app.quickMode { app.expandQuickNote() }
    cancelJoin(); group = nil; maximized.removeAll(); rebuildRail()
    frames = defaultFrames(); app.defaults.set(false, forKey: "workspaceEditorHidden")
    main.isHidden = false
    app.setMenuVisible(id != "reading" && id != "dates")
    if id == "reading" { app.mode.selectedSegment = 1; app.changeMode(); frames["editor"] = WorkspacePanelFrame(x: 24, y: 24, width: host.bounds.width - 48, height: host.bounds.height - 48) }
    else { app.mode.selectedSegment = 0; app.changeMode() }
    if id == "dates" {
      frames["editor"] = WorkspacePanelFrame(x: 24, y: 24, width: max(560, host.bounds.width - 48), height: host.bounds.height - 48)
      app.showDateBoard()
    }
    if id == "calm" {
      toolsPanel.isHidden = true
      for id in Self.embeddable where embeddedVisible.contains(id) { hideEmbedded(id) }
    }
    layout(); saveLayout()
  }
  func defaultFrames() -> [String: WorkspacePanelFrame] {
    let h = max(410, host.bounds.height - 48), w = host.bounds.width
    return ["sidebar": WorkspacePanelFrame(x: 24, y: 24, width: 256, height: h),
      "editor": WorkspacePanelFrame(x: 296, y: 24, width: max(560, w - 320), height: h),
      "tools": WorkspacePanelFrame(x: max(24, w - 700), y: 120, width: 660, height: 400),
      "board": WorkspacePanelFrame(x: max(24, w - 650), y: 68, width: 615, height: min(h, 520)),
      "reminders": WorkspacePanelFrame(x: max(24, w - 790), y: 100, width: 755, height: min(h, 535))]
  }
  private func restoreLayout() {
    frames = defaultFrames()
    if let data = app.defaults.data(forKey: "namedWorkspaceLayouts"),
      let saved = try? JSONDecoder().decode([NamedWorkspaceLayout].self, from: data) { namedLayouts = saved }
    if let data = app.defaults.data(forKey: "floatingWorkspaceLayout"),
      let saved = try? JSONDecoder().decode([String: WorkspacePanelFrame].self, from: data) {
      hasToolsLayout = (saved["tools"]?.width ?? 0) >= 320
      for id in ["editor", "sidebar", "tools"] + Self.embeddable {
        if let frame = saved[id], [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite), frame.width >= 200, frame.height >= (id == "tools" ? 68 : 200) { frames[id] = frame }
      }
    }
    main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden")
    for id in app.defaults.stringArray(forKey: "workspaceEmbeddedPanels") ?? [] where Self.embeddable.contains(id) {
      if embed(id) != nil { embeddedVisible.insert(id) }
    }
    restoreGroup()
    layout(); applyCompactChrome()
  }
  func saveLayout() {
    guard !app.quickMode, !standardLayout, framesBeforeQuick == nil else { return }
    if let group, let data = try? JSONEncoder().encode(group) {
      app.defaults.set(data, forKey: "workspacePanelGroup")
    } else { app.defaults.removeObject(forKey: "workspacePanelGroup") }
    var restingFrames = frames
    for (id, frame) in maximized {
      if id == "group" { for member in groupedPanels { restingFrames[member] = frame } }
      else { restingFrames[id] = frame }
    }
    if let data = try? JSONEncoder().encode(restingFrames) { app.defaults.set(data, forKey: "floatingWorkspaceLayout") }
    app.defaults.set(embeddedVisible.sorted(), forKey: "workspaceEmbeddedPanels")
  }
  func updateEditorChrome() {
    let boardVisible = canvasBoard != nil && !app.quickMode
    main.header.isHidden = app.quickMode || boardVisible
    main.body.isHidden = boardVisible
    if boardVisible { main.toolTip = nil }
    canvasDragHandle.isLocked = locked
    canvasDragHandle.isHidden = !boardVisible || locked || standardLayout
    canvasBoard?.isHidden = !boardVisible
    canvasBoard?.usesNativeNoteNavigation = standardLayout
    nativeEditorChrome?.refresh()
    main.contentTop.constant = app.quickMode || boardVisible ? 0 : 42
    if main.showingCanvas != boardVisible { main.showingCanvas = boardVisible }
    if railOnCanvas != shouldOverlayRailOnCanvas { rebuildRail() }
  }

  func layout() {
    guard !adjusting, !app.readingFocus.isActive else { return }
    adjusting = true; defer { adjusting = false }
    let quick = app.quickMode
    if quick && !isQuick { main.isHidden = false; toolsBeforeQuick = !toolsPanel.isHidden; toolsPanel.isHidden = true }
    if !quick && isQuick { main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden"); toolsPanel.isHidden = !toolsBeforeQuick }
    if isQuick != quick {
      cancelJoin(); rebuildRail()
      windowTabs.quickModeChanged(quick)
    }
    isQuick = quick
    if quick { restoreEditorLayout(activateLegacy: false) }
    if standardInstalled {
      standardNavigation?.isHidden = quick || !standardLayout
      standardPlanning?.isHidden = quick || !standardLayout || !standardPlanningContent
      standardPlanning?.setActive(!quick && standardLayout && standardPlanningContent)
    }
    updateEditorChrome()
    if standardLayout && standardInstalled && !quick {
      layoutStandardWorkspace()
      return
    }
    navigationToggle?.isHidden = true; notesToggle?.isHidden = true
    main.grip.isHidden = quick
    main.resizeEnabled = !quick; sidebar.resizeEnabled = !quick
    main.header.stablePosition = false; sidebar.header.stablePosition = false
    main.closeButton.isHidden = false; sidebar.closeButton.isHidden = false
    if !standardLayout { titlebarGear?.isHidden = false }
    sidebar.isHidden = quick || !app.menuVisible
    for (id, view) in embedded { view.isHidden = quick || !embeddedVisible.contains(id) }
    if quick {
      applyFrame(WorkspacePanelFrame(x: 0, y: 0, width: host.bounds.width, height: host.bounds.height), to: main)
      main.layer?.cornerRadius = 0
    } else {
      if let group, let shared = frames[group.active] {
        for id in group.members {
          frames[id] = shared
          panel(id).isHidden = id != group.active || (id == "sidebar" && !app.menuVisible)
        }
      }
      for (id, panel) in panels {
        guard var f = frames[id] else { continue }
        let minW: CGFloat = groupedPanels.contains(id) ? (groupedPanels.contains("editor") ? 600 : 460) : id == "editor" ? 560 : id == "tools" ? 320 : id == "reminders" ? 420 : id == "board" ? 350 : 220
        f.width = max(minW, min(f.width, max(minW, host.bounds.width - 32)))
        let standaloneInspector = id == "tools" && !groupedPanels.contains(id)
        if standaloneInspector, !panel.isHidden, !keepInspectorHeightAfterQuick, let info {
          let chrome = panel.contentTop.constant
          let natural = info.measuredBodyHeight(at: f.width) + chrome
          f.height = max(chrome + 26, min(natural, max(chrome + 26, host.bounds.height - 32), 570))
          frames[id]?.height = f.height
        } else {
          let minH: CGFloat = standaloneInspector ? 68 : 360
          f.height = max(minH, min(f.height, max(minH, host.bounds.height - 32)))
        }
        f.x = max(16, min(f.x, max(16, host.bounds.width - f.width - 16)))
        f.y = max(16, min(f.y, max(16, host.bounds.height - f.height - 16)))
        applyFrame(f, to: panel)
      }
      main.layer?.cornerRadius = 24
      applyCompactChrome()
    }
    if boardOutForWidget { embedded["board"]?.isHidden = true }
    app.sideHandle.isHidden = true
    host.layoutSubtreeIfNeeded()
    if let board = embedded["board"], !board.isHidden, board.body.bounds.size != lastBoardHostSize {
      lastBoardHostSize = board.body.bounds.size
      app.dateBoardController?.refreshHostedLayout()
    }
    if embedded["reminders"]?.isHidden == false { app.remindersController?.refreshHostedLayout() }
  }
  private func installStandardWorkspace() {
    let navigation = NativeLibraryNavigation(app: app)
    navigation.identifier = NSUserInterfaceItemIdentifier("standardLibraryNavigation")
    navigation.autoresizingMask = []
    navigation.translatesAutoresizingMaskIntoConstraints = true
    host.addSubview(navigation)
    standardNavigation = navigation
    app.nativeLibraryNavigation = navigation
    navigation.isEnabledInWorkspace = standardLayout
    navigation.onSectionChange = { [weak self] section in
      guard let self, self.standardLayout, !self.standardRouting else { return }
      switch section {
      case .notes:
        self.standardPlanningContent = false
        self.standardPlanning?.setActive(false)
        if self.host.bounds.width < 850 && self.standardOverlay == .places {
          self.standardOverlay = .notes
        } else if self.standardOverlay == .places { self.standardOverlay = .none }
        self.layout()
      case .today: _ = self.showStandardPlanning(.today)
      case .planning: _ = self.showStandardPlanning(.board)
      }
    }
    navigation.onScopeChange = { [weak self] _ in
      guard let self, self.standardLayout else { return }
      self.standardShowList = true
      self.standardFocus = false
      if self.host.bounds.width < 850 { self.standardOverlay = .notes }
      else { self.standardOverlay = .none }
      self.layout()
      self.refreshControls()
    }
    let chrome = NativeNoteEditorChrome(workspace: self)
    nativeEditorChrome = chrome
    main.controls.insertArrangedSubview(chrome, at: max(0, main.controls.arrangedSubviews.count - 1))
    let accessory = NSTitlebarAccessoryViewController()
    accessory.layoutAttribute = .right
    let navButton = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Навигация")!, target: self, action: #selector(toggleStandardNavigation))
    let listButton = NSButton(image: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "Список заметок")!, target: self, action: #selector(toggleStandardList))
    for (button, id, label) in [(navButton, "standardNavigationToggle", "Навигация"), (listButton, "standardListToggle", "Список заметок")] {
      button.identifier = NSUserInterfaceItemIdentifier(id)
      button.setAccessibilityLabel(label)
      button.isBordered = false
      button.frame.size = NSSize(width: 34, height: 26)
    }
    let buttons = NSStackView(views: [navButton, listButton])
    buttons.orientation = .horizontal; buttons.spacing = 2
    buttons.frame = NSRect(x: 0, y: 0, width: 70, height: 26)
    accessory.view = buttons
    app.window.addTitlebarAccessoryViewController(accessory)
    navigationToggle = navButton; notesToggle = listButton
    standardShowList = app.defaults.object(forKey: "standardWorkspaceListVisible") as? Bool ?? true
    detachedInspectorVisible = !toolsPanel.isHidden
    standardInstalled = true
    if standardLayout { app.menuVisible = standardShowList }
    layout(); app.applySearch(); applyCompactChrome()
  }

  func restoreStandardDestination() {
    guard standardLayout else { return }
    switch app.defaults.string(forKey: "nativeLibrarySection") {
    case NativeLibrarySection.today.rawValue: _ = showStandardPlanning(.today)
    case NativeLibrarySection.planning.rawValue:
      let saved = app.defaults.string(forKey: "standardPlanningSection").flatMap(NativePlanningWorkspace.Section.init(rawValue:))
      _ = showStandardPlanning(saved == .reminders ? .reminders : .board)
    default: break
    }
  }

  @objc func restoreStandardWorkspace() { setStandardLayout(true) }
  @objc func showDetachedWorkspace() { setStandardLayout(false) }

  func setStandardLayout(_ enabled: Bool) {
    guard standardInstalled else { return }
    app.leaveReadingFocus()
    if app.quickMode { app.expandQuickNote() }
    guard enabled != standardLayout else {
      if enabled {
        standardFocus = false; standardShowPlaces = true; standardShowList = true
        app.defaults.set(true, forKey: "standardWorkspaceListVisible")
        standardOverlay = .none; recordActiveNote()
      }
      return
    }
    cancelJoin()
    if enabled { detachedInspectorVisible = !toolsPanel.isHidden }
    app.defaults.set(enabled, forKey: "standardWorkspaceLayout")
    standardNavigation?.isEnabledInWorkspace = enabled
    standardOverlay = .none; standardFocus = false
    standardPlanningContent = false
    standardPlanning?.setActive(false)
    standardInspector = false
    standardInspectorOverlayRequested = false
    toolsPanel.isHidden = true
    if enabled { app.menuVisible = standardShowList; standardNavigation?.selectSection(.notes) }
    else {
      toolsPanel.isHidden = !detachedInspectorVisible
      app.dateBoardController?.setHostedInWorkspace(false)
      app.menuVisible = !app.defaults.bool(forKey: "sidebarHidden")
      app.sidebarView.isHidden = !app.menuVisible
      main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden")
      if let panel = embedded.removeValue(forKey: "reminders"), let target = app.remindersController?.window {
        NSLayoutConstraint.deactivate(panel.layoutConstraints)
        panel.body.removeFromSuperview()
        target.contentView = panel.body
        panel.body.translatesAutoresizingMaskIntoConstraints = true
        app.remindersController?.setHostedInWorkspace(false)
        panel.removeFromSuperview()
      }
      for (_, panel) in panels {
        panel.header.isHidden = false; panel.header.stablePosition = false
        panel.resizeEnabled = true
        panel.grip.isHidden = false; panel.closeButton.isHidden = false
        panel.contentTop.constant = 42
      }
    }
    rebuildRail()
    layout()
    app.applySearch()
    refreshControls()
  }

  @objc private func toggleStandardNavigation() {
    guard standardLayout else { return }
    standardFocus = false
    if host.bounds.width >= 1050 {
      standardShowPlaces.toggle()
      standardOverlay = .none
    } else {
      standardOverlay = standardOverlay == .places ? .none : .places
    }
    layout()
  }

  @objc private func toggleStandardList() {
    if standardLayout && host.bounds.width < 850 {
      standardNavigation?.selectSection(.notes)
      standardPlanningContent = false
      standardShowList = true
      standardOverlay = standardOverlay == .notes ? .none : .notes
      standardFocus = false
      layout(); return
    }
    setSidebarVisible(!standardShowList)
  }

  @discardableResult
  func showStandardPlanning(_ section: NativePlanningWorkspace.Section, day: String? = nil) -> Bool {
    guard standardLayout && standardInstalled else { return false }
    if app.quickMode { app.expandQuickNote() }
    app.leaveReadingFocus()
    if !standardPlanningContent {
      canvasBoard?.finishEditing()
      app.window.makeFirstResponder(nil)
    }
    let destination: NativeLibrarySection = section == .today ? .today : .planning
    standardRouting = true
    standardNavigation?.selectSection(destination)
    standardRouting = false
    if standardPlanning == nil {
      let planning = NativePlanningWorkspace(app: app)
      planning.identifier = NSUserInterfaceItemIdentifier("standardPlanningWorkspace")
      planning.translatesAutoresizingMaskIntoConstraints = true
      planning.autoresizingMask = []
      planning.onLayoutChange = { [weak self] in
        if let self, self.standardPlanningContent, let section = self.standardPlanning?.section {
          self.app.defaults.set(section.rawValue, forKey: "standardPlanningSection")
        }
        self?.layout()
      }
      host.addSubview(planning)
      standardPlanning = planning
    }
    standardPlanningContent = true
    app.defaults.set(section.rawValue, forKey: "standardPlanningSection")
    standardFocus = false; standardOverlay = .none
    standardPlanning?.show(section, day: day)
    standardPlanning?.setActive(true)
    if section == .board { app.dateBoardController?.reloadLibrary() }
    if section == .reminders { app.remindersController?.refresh(app.activeReminders()) }
    app.showWindow()
    layout()
    return true
  }

  private func layoutStandardWorkspace() {
    let width = host.bounds.width, height = host.bounds.height
    guard width > 0, height > 0 else { return }
    let nav = standardNavigation
    let placesWidth: CGFloat = 200
    let listWidth: CGFloat = 280
    let showsPlaces = !standardFocus && standardShowPlaces && width >= 1050
    let notesSection = !standardPlanningContent
    let showsList = !standardFocus && standardShowList && notesSection && width >= 850
    var x: CGFloat = showsPlaces ? placesWidth : 0
    if showsList { x += listWidth }
    let inspectorWidth: CGFloat = 320
    let dockInspector = !standardFocus && notesSection && standardInspector && width - x >= 880
    let contentWidth = max(1, width - x - (dockInspector ? inspectorWidth : 0))
    let listOverlay = notesSection && standardOverlay == .notes && width < 850
    let placesOverlay = standardOverlay == .places && width < 1050
    nav?.isHidden = !(showsPlaces || placesOverlay)
    nav?.frame = NSRect(x: 0, y: 0, width: placesWidth, height: height)
    sidebar.isHidden = !(showsList || listOverlay)
    app.sidebarView.isHidden = sidebar.isHidden
    app.menuVisible = !sidebar.isHidden
    main.isHidden = !notesSection
    standardPlanning?.isHidden = notesSection
    applyFrame(.init(x: showsPlaces ? placesWidth : 0, y: 0, width: listWidth, height: height), to: sidebar)
    applyFrame(.init(x: x, y: 0, width: contentWidth, height: height), to: main)
    standardPlanning?.frame = NSRect(x: x, y: 0, width: contentWidth, height: height)
    // If too narrow to dock, an explicitly requested inspector overlays the right edge.
    if dockInspector { standardInspectorOverlayRequested = false }
    let inspectorVisible = dockInspector || (!standardFocus && notesSection && standardInspector && standardInspectorOverlayRequested)
    toolsPanel.isHidden = !inspectorVisible
    if inspectorVisible {
      applyFrame(.init(x: max(x, width - inspectorWidth), y: 0, width: min(inspectorWidth, width - x), height: height), to: toolsPanel)
      host.addSubview(toolsPanel, positioned: .above, relativeTo: nil)
    }
    for panel in [main, sidebar, toolsPanel].compactMap({ $0 }) {
      panel.resizeEnabled = false; panel.grip.isHidden = true
      panel.header.stablePosition = true; panel.header.isLocked = false
      panel.closeButton.isHidden = panel !== toolsPanel
      panel.layer?.cornerRadius = 0; panel.layer?.borderWidth = 0.5
    }
    for (_, panel) in embedded { panel.isHidden = true }
    applyCompactChrome()
    host.layoutSubtreeIfNeeded()
    if standardPlanningContent, let planning = standardPlanning,
      let id = planning.showingEmbeddedPanelID {
      let controller = hostedController(id)
      let external = (id == "board" && boardOutForWidget)
        || (embedded[id] == nil && (controller?.window?.isVisible == true || controller?.window?.isMiniaturized == true || windowTabs.contains(controller?.window)))
      if !external, let panel = embed(id) {
        planning.setExternalPanel(nil)
        if id == "reminders" { app.remindersController?.setHostedInWorkspace(true) }
        if id == "board" { app.dateBoardController?.setHostedInWorkspace(true) }
        let area = planning.contentHost.convert(planning.contentHost.bounds, to: host)
        panel.header.isHidden = true; panel.contentTop.constant = 0
        panel.resizeEnabled = false; panel.grip.isHidden = true
        panel.layer?.cornerRadius = 0; panel.layer?.borderWidth = 0
        panel.isHidden = false
        applyFrame(.init(x: area.minX, y: height - area.maxY, width: max(1, area.width), height: max(1, area.height)), to: panel)
        host.addSubview(panel, positioned: .above, relativeTo: planning)
        host.layoutSubtreeIfNeeded()
        if id == "board", panel.body.bounds.size != lastBoardHostSize {
          lastBoardHostSize = panel.body.bounds.size
          app.dateBoardController?.refreshHostedLayout()
        } else if id == "reminders" { app.remindersController?.refreshHostedLayout() }
      } else { planning.setExternalPanel(id) }
    } else { standardPlanning?.setExternalPanel(nil) }
    if listOverlay { host.addSubview(sidebar, positioned: .above, relativeTo: nil) }
    if placesOverlay, let nav { host.addSubview(nav, positioned: .above, relativeTo: nil) }
    navigationToggle?.isHidden = false; notesToggle?.isHidden = false
    app.sideHandle.isHidden = true
  }

  private func applyFrame(_ frame: WorkspacePanelFrame, to panel: WorkspacePanelView) {
    let c = panel.layoutConstraints
    guard c.count == 4 else { return }
    c[0].constant = frame.x; c[1].constant = frame.y; c[2].constant = frame.width; c[3].constant = frame.height
  }
  func setSidebarVisible(_ visible: Bool) {
    if standardLayout && standardInstalled {
      standardFocus = false
      standardShowList = visible
      standardNavigation?.selectSection(.notes)
      standardPlanningContent = false
      standardOverlay = visible && host.bounds.width < 850 ? .notes : .none
      app.menuVisible = visible
      app.defaults.set(visible, forKey: "standardWorkspaceListVisible")
      layout(); refreshControls()
      return
    }
    let revealing = visible && !app.menuVisible
    if !visible && groupedPanels.contains("sidebar") && !app.quickMode {
      removeMember("sidebar"); layout(); saveLayout()
    }
    app.menuVisible = visible
    app.defaults.set(!visible, forKey: "sidebarHidden")
    sidebar.isHidden = !visible || app.quickMode || (groupedPanels.contains("sidebar") && activePanel != "sidebar")
    app.sidebarView.isHidden = !visible || app.quickMode
    if revealing && host.bounds.width < 850 && !sidebar.isHidden {
      // A narrow workspace layers its floating panels; a newly opened library must be clickable.
      activatePanel(containing: sidebar)
    }
    app.sideHandle.isHidden = true
    app.mainTrailing.constant = visible ? -(frames["sidebar"]?.width ?? 256) : 0
    app.menuToggle.setAccessibilityLabel(visible ? "Скрыть меню" : "Показать меню")
    refreshControls()
  }
  func move(_ id: String, dx: CGFloat, dy: CGFloat) {
    guard !standardLayout, !locked, !joinedDuringDrag, let original = frames[id] else { return }
    if dragStart[id] == nil { dragStart[id] = original }
    guard let start = dragStart[id] else { return }
    var f = start; f.x += dx; f.y += dy
    if snap {
      for target in [CGFloat(24), host.bounds.width - f.width - 24] where abs(f.x - target) < 10 { f.x = target }
      for target in [CGFloat(24), host.bounds.height - f.height - 24] where abs(f.y - target) < 10 { f.y = target }
      if let other = frames[id == "editor" ? "sidebar" : "editor"], abs(f.x - other.x - other.width - 16) < 10 { f.x = other.x + other.width + 16 }
    }
    frames[id] = f; layout()
  }
  func resize(_ id: String, dx: CGFloat, dy: CGFloat, edges: WorkspaceResizeEdges = [.right, .bottom]) {
    guard !standardLayout, !locked, !joinedDuringDrag, let original = frames[id] else { return }
    if dragStart[id] == nil { dragStart[id] = original }
    guard let start = dragStart[id] else { return }
    var f = start
    let minW: CGFloat = groupedPanels.contains(id) ? (groupedPanels.contains("editor") ? 600 : 460) : id == "editor" ? 560 : id == "tools" ? 320 : id == "reminders" ? 420 : id == "board" ? 350 : 220
    let rawW = start.width + (edges.contains(.left) ? -dx : edges.contains(.right) ? dx : 0)
    let rawH = start.height + (edges.contains(.top) ? -dy : edges.contains(.bottom) ? dy : 0)
    let autoHeight = id == "tools" && !groupedPanels.contains(id)
    let resizingVertically = edges.contains(.top) || edges.contains(.bottom)
    let shouldCollapse = rawW < minW * 0.55 || (resizingVertically && rawH < (autoHeight ? 48 : 120))
    if shouldCollapse { collapsePending.insert(id) } else { collapsePending.remove(id) }
    f.width = max(minW, rawW)
    f.height = autoHeight ? start.height : max(360, rawH)
    if edges.contains(.left) { f.x = start.x + start.width - f.width }
    if edges.contains(.top) { f.y = start.y + start.height - f.height }
    frames[id] = f; layout()
    let panel = panel(id)
    panel.alphaValue = shouldCollapse ? 0.45 : 1
    panel.toolTip = shouldCollapse ? "Отпусти, чтобы скрыть. Вернуть: меню Вид." : "Изменить размер панели"
  }
  func finishGesture() {
    cancelJoin(); joinedDuringDrag = false
    let collapsed = collapsePending
    for id in collapsed {
      if let original = dragStart[id] { frames[id] = original }
      setVisible(id, false)
    }
    collapsePending.removeAll(); dragStart.removeAll()
    for (_, panel) in panels { panel.alphaValue = 1 }
    layout(); saveLayout()
  }
  @objc private func toggleEditorSize() {
    setVisible("editor", true)
    maximize("editor")
  }
  func maximize(_ id: String) {
    if standardLayout {
      guard id == "editor" else { return }
      standardFocus.toggle()
      standardOverlay = .none
      layout(); return
    }
    let target = groupedPanels.contains(id) ? (activePanel ?? id) : id
    guard let frame = frames[target] else { return }
    let key = groupedPanels.contains(id) ? "group" : id
    if let previous = maximized.removeValue(forKey: key) {
      frames[target] = previous
    } else {
      guard !locked else { return }
      maximized[key] = frame
      frames[target] = WorkspacePanelFrame(x: 16, y: 16, width: host.bounds.width - 32, height: host.bounds.height - 32)
      activatePanel(containing: panel(target))
    }
    layout(); saveLayout()
  }
  func applyStyle() {
    let background = ModernPalette.dark ? ModernPalette.color("#111114") : ModernPalette.color("#E8E9EF")
    let surface = standardLayout ? ModernPalette.canvas : background
    host.wantsLayer = true; host.layer?.backgroundColor = surface.cgColor
    app.window.backgroundColor = surface
    standardNavigation?.applyStyle()
    contextFormat?.applyStyle()
    standardPlanning?.applyStyle()
    for (_, panel) in panels {
      panel.applyStyle()
      panel.layer?.cornerRadius = standardLayout ? 0 : 24
      panel.layer?.borderWidth = standardLayout ? 0.5 : 1
    }
    if group != nil { rebuildRail() }
    windowTabs.refreshStrip()
    for (_, panel) in panels {
      panel.header.isLocked = !standardLayout && locked; panel.grip.isLocked = locked
      panel.grip.needsDisplay = true
    }
    read.contentTintColor = ModernPalette.muted
    info?.window?.backgroundColor = ModernPalette.surface
  }
  private func restoreEditorLayout(activateLegacy: Bool = true) {
    NSLayoutConstraint.deactivate(compactEditorLayout)
    bodyWithoutSearch?.isActive = false; bodyWithSearch?.isActive = false
    if activateLegacy { NSLayoutConstraint.activate(legacyEditorLayout) }
    titleDivider.isHidden = true
    folderRow?.isHidden = app.quickMode
  }
  func applyCompactChrome() {
    guard !app.quickMode, !app.readingFocus.isActive else { return }
    if compact {
      NSLayoutConstraint.deactivate(legacyEditorLayout)
      NSLayoutConstraint.activate(compactEditorLayout)
      bodyWithoutSearch?.isActive = !app.noteFindExpanded
      bodyWithSearch?.isActive = app.noteFindExpanded
      titleDivider.isHidden = false; folderRow?.isHidden = true
      titleDivider.layer?.backgroundColor = ModernPalette.line.withAlphaComponent(0.5).cgColor
      app.editor.textContainerInset = NSSize(width: 0, height: 4)
    } else {
      restoreEditorLayout()
      app.editor.textContainerInset = NSSize(width: 12, height: 12)
    }
    for view in app.workspaceQuietViews { view.isHidden = compact }
    let stable = standardLayout && standardInstalled
    NSLayoutConstraint.deactivate(app.stableLibraryCollapse)
    for view in app.stableLibraryLegacyControls { view.isHidden = stable }
    if stable { NSLayoutConstraint.activate(app.stableLibraryCollapse) }
    libraryTrashButton?.isHidden = stable
    floatingCanvasButton?.isHidden = stable
    nativeEditorChrome?.isHidden = !stable
    titlebarGear?.isHidden = stable
    app.readingFocusButton.isHidden = compact
    app.workspaceFindBar?.isHidden = compact && !app.noteFindExpanded
    if compact { legacyFindLeading?.isActive = false; compactFindLeading?.isActive = true }
    else { compactFindLeading?.isActive = false; legacyFindLeading?.isActive = true }
    app.groupingButton.isHidden = compact
    app.groupingStatus.isHidden = compact
    app.workspaceSidebarHeading?.isHidden = compact
    if compact { NSLayoutConstraint.activate(compactSidebarHeights) }
    else { NSLayoutConstraint.deactivate(compactSidebarHeights) }
    sidebarLabelTop?.constant = compact ? 4 : 26
    app.mode.isHidden = compact
    if let bar = app.workspaceFormattingBar {
      bar.isHidden = true
      app.workspaceFormattingHeight?.constant = 0
    }
    if compact {
      statusLeading?.isActive = false; statusBottom?.isActive = false
      NSLayoutConstraint.activate(compactStatusConstraints)
      app.headerHeight.constant = 102
    } else {
      NSLayoutConstraint.deactivate(compactStatusConstraints)
      statusLeading?.isActive = true; statusBottom?.isActive = true
      app.headerHeight.constant = 148 * max(0.7, app.defaults.double(forKey: "headerScale") == 0 ? 1 : app.defaults.double(forKey: "headerScale"))
    }
    updateEditorChrome()
    applyStyle(); refreshControls()
  }
}
/// A shared tab strip for document-sized windows. Each controller keeps ownership
/// of its view hierarchy and responders; switching does not close any document.
final class WorkspaceWindowTabs: NSObject {
  unowned let app: NotesApp
  private var members: [NSWindow] = []
  private var originals: [ObjectIdentifier: NSRect] = [:]
  private weak var active: NSWindow?
  private weak var moving: NSWindow?
  private weak var target: NSWindow?
  private var original = NSRect.zero
  private var started = 0.0
  private var tracking: Timer?
  private var changing = false
  private var joined = false
  private let strip = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let guide = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private var candidates: [NSWindow] {
    [app.window, app.dateBoardController?.window, app.remindersController?.window].compactMap { $0 }
  }
  func contains(_ window: NSWindow?) -> Bool {
    guard let window else { return false }
    return members.contains(window)
  }
  init(app: NotesApp) {
    self.app = app
    super.init()
    for panel in [strip, guide] {
      panel.isOpaque = false; panel.backgroundColor = .clear
      panel.hasShadow = true; panel.isReleasedWhenClosed = false
      panel.isExcludedFromWindowsMenu = true; panel.hidesOnDeactivate = false
      panel.isMovable = false
    }
    guide.ignoresMouseEvents = true
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(willMove(_:)), name: NSWindow.willMoveNotification, object: nil)
    center.addObserver(self, selector: #selector(keyChanged(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
    center.addObserver(self, selector: #selector(closing(_:)), name: NSWindow.willCloseNotification, object: nil)
    center.addObserver(self, selector: #selector(resized(_:)), name: NSWindow.didResizeNotification, object: nil)
    center.addObserver(self, selector: #selector(cancelTracking), name: NSApplication.didResignActiveNotification, object: nil)
  }
  deinit { tracking?.invalidate() }
  private var enabled: Bool { !app.quickMode && !app.defaults.bool(forKey: "workspaceLocked") }
  private func eligible(_ window: NSWindow) -> Bool {
    candidates.contains(window) && window.isVisible && !window.isMiniaturized &&
      window.attachedSheet == nil && !window.styleMask.contains(.fullScreen) && (window.tabbedWindows?.count ?? 1) <= 1
  }
  @objc private func willMove(_ notification: Notification) {
    guard !changing, enabled, let source = notification.object as? NSWindow, source !== moving,
          eligible(source), NSEvent.pressedMouseButtons & 1 != 0 else { return }
    cancelTracking()
    original = source.frame; moving = source
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      self?.track(point: NSEvent.mouseLocation, pressed: NSEvent.pressedMouseButtons & 1 != 0)
    }
    tracking = timer; RunLoop.main.add(timer, forMode: .common)
  }
  private func track(point: NSPoint, pressed: Bool) {
    guard enabled, let source = moving, eligible(source) else { cancelTracking(); return }
    if joined {
      if !pressed, let target {
        let before = original
        cancelTracking()
        combine(source, with: target, original: before)
      }
      return
    }
    guard pressed else { cancelTracking(); return }
    let underneath = NSApp.orderedWindows.first { view in
      view !== source && view !== guide && view !== strip && view.isVisible && view.frame.contains(point)
    }
    guard let window = underneath, eligible(window), window.frame.maxY - point.y <= 30,
          members.isEmpty || contains(source) || contains(window) else {
      clearGuide(); return
    }
    if target !== window {
      clearGuide(); target = window; started = ProcessInfo.processInfo.systemUptime
      showGuide("Удерживай для объединения", on: source)
    } else if ProcessInfo.processInfo.systemUptime - started >= 1 {
      joined = true
      showGuide("Отпусти для объединения", on: source)
    }
  }
  private func showGuide(_ text: String, on source: NSWindow) {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = .white
    label.alignment = .center
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 210, height: 32))
    box.wantsLayer = true; box.layer?.cornerRadius = 11; box.layer?.backgroundColor = ModernPalette.accent.cgColor
    label.frame = NSRect(x: 4, y: 8, width: 202, height: 17); box.addSubview(label)
    guide.contentView = box
    guide.setFrame(NSRect(x: source.frame.midX - 105, y: source.frame.maxY - 72, width: 210, height: 32), display: true)
    if guide.parent == nil { source.addChildWindow(guide, ordered: .above) }
  }
  private func clearGuide() {
    target = nil; joined = false
    guide.parent?.removeChildWindow(guide); guide.orderOut(nil)
  }
  @objc private func cancelTracking() {
    tracking?.invalidate(); tracking = nil; moving = nil; clearGuide()
  }

  func combine(_ source: NSWindow, with destination: NSWindow, original: NSRect) {
    guard enabled, source !== destination, eligible(source), eligible(destination),
          members.isEmpty || contains(source) || contains(destination) else { return }
    for window in [destination, source] where !contains(window) {
      originals[ObjectIdentifier(window)] = window === source ? original : window.frame
      members.append(window)
    }
    present(source, frame: destination.frame)
  }
  @discardableResult
  func showMemberFromWidget(_ window: NSWindow) -> Bool {
    guard contains(window) else { return false }
    if let frame = active?.frame, active !== window { present(window, frame: frame) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    return true
  }
  private func hideStrip() {
    strip.parent?.removeChildWindow(strip)
    strip.orderOut(nil)
  }
  private func present(_ window: NSWindow, frame: NSRect) {
    guard !changing, contains(window), active?.attachedSheet == nil else { return }
    changing = true; defer { changing = false }
    hideStrip()
    active = window
    var rect = frame
    rect.size.width = max(frame.width, members.map { $0.minSize.width }.max() ?? 0)
    rect.size.height = max(frame.height, members.map { $0.minSize.height }.max() ?? 0)
    rect.origin.y = frame.maxY - rect.height
    if let screen = window.screen ?? NSScreen.main {
      let area = screen.visibleFrame
      rect.origin.x = max(area.minX + 35, min(rect.minX, area.maxX - rect.width))
      rect.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
    }
    window.setFrame(rect, display: true)
    window.makeKeyAndOrderFront(nil)
    for other in members where other !== window { other.orderOut(nil) }
    refreshStrip()
  }
  func quickModeChanged(_ quick: Bool) {
    if quick { cancelTracking(); hideStrip() }
    else if contains(app.window), let active, active !== app.window {
      present(app.window, frame: active.frame)
    } else { refreshStrip() }
  }
  func refreshStrip() {
    hideStrip()
    guard let active, !app.quickMode, active.isVisible, !active.styleMask.contains(.fullScreen) else { return }
    let height = CGFloat(members.count * 36 + 8)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: height))
    content.wantsLayer = true; content.layer?.cornerRadius = 12
    content.layer?.backgroundColor = ModernPalette.surface.cgColor
    for (index, window) in members.enumerated() {
      let symbol = window === app.window ? "square.and.pencil" : window === app.dateBoardController?.window ? "calendar" : "bell"
      let tab = PanelTabButton(frame: NSRect(x: 3, y: height - 36 - CGFloat(index * 36),
        width: PanelTabButton.side, height: PanelTabButton.side))
      tab.tag = index; tab.title = ""; tab.imagePosition = .imageOnly; tab.isBordered = false
      tab.image = NSImage(systemSymbolName: symbol, accessibilityDescription: window.title)
      tab.toolTip = window.title
      tab.isCurrentTab = window === active
      tab.contentTintColor = window === active ? ModernPalette.accent : ModernPalette.muted
      tab.target = self; tab.action = #selector(selectWindow(_:))
      if enabled {
        tab.detach = { [weak self, weak window] _ in
          guard let window else { return }
          self?.separate(window, closing: false)
        }
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Отделить окно", action: #selector(detachWindow(_:)), keyEquivalent: "")
        item.tag = index; item.target = self; tab.menu = menu
      }
      content.addSubview(tab)
    }
    strip.contentView = content
    strip.setFrame(NSRect(x: active.frame.minX - 33, y: active.frame.maxY - height - 34, width: 34, height: height), display: true)
    active.addChildWindow(strip, ordered: .above)
  }
  @objc private func selectWindow(_ sender: NSButton) {
    guard members.indices.contains(sender.tag), let active else { return }
    present(members[sender.tag], frame: active.frame)
  }
  @objc private func detachWindow(_ sender: NSMenuItem) {
    if members.indices.contains(sender.tag) { separate(members[sender.tag], closing: false) }
  }
  @objc private func keyChanged(_ notification: Notification) {
    guard !changing, !app.quickMode, let window = notification.object as? NSWindow,
          contains(window), window !== active, let active else { return }
    present(window, frame: active.frame)
  }
  @objc private func resized(_ notification: Notification) {
    guard !changing, let window = notification.object as? NSWindow, window === active, strip.parent === window else { return }
    strip.setFrameOrigin(NSPoint(x: window.frame.minX - 33, y: window.frame.maxY - strip.frame.height - 34))
  }
  @objc private func closing(_ notification: Notification) {
    guard let window = notification.object as? NSWindow, contains(window) else { return }
    separate(window, closing: true)
  }
  func separate(_ window: NSWindow, closing: Bool) {
    guard !changing, contains(window), let active else { return }
    let frame = active.frame
    hideStrip()
    members.removeAll { $0 === window }
    let next = active === window ? members[0] : active
    if members.count == 1 {
      members.removeAll()
      self.active = nil
      if let rect = originals.removeValue(forKey: ObjectIdentifier(next)) { next.setFrame(rect, display: true) }
      next.makeKeyAndOrderFront(nil)
    } else { present(next, frame: frame) }
    if let rect = originals.removeValue(forKey: ObjectIdentifier(window)) { window.setFrame(rect, display: !closing) }
    if !closing { window.makeKeyAndOrderFront(nil) }
  }
}
