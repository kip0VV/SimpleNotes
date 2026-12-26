import Cocoa
import QuartzCore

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
    if hit is NSButton || hit is NSPopUpButton || hit is NSSegmentedControl || (hit is WorkspacePanelHeader && hit !== self) { return hit }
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
    controls.orientation = .horizontal; controls.spacing = ModernSpacing.controlGap
    controls.translatesAutoresizingMaskIntoConstraints = false
    closeButton.setButtonType(.momentaryChange); closeButton.state = .off
    closeButton.role = .plain; closeButton.target = self; closeButton.action = #selector(closePanel)
    closeButton.toolTip = "Скрыть панель"
    closeButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
    closeButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
    let line = NSStackView(views: [closeButton, label, NSView(), controls])
    line.spacing = ModernSpacing.iconGap; line.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(line)
    addSubview(header); addSubview(body); addSubview(grip)
    bodyLeading = body.leadingAnchor.constraint(equalTo: leadingAnchor)
    contentTop = body.topAnchor.constraint(equalTo: topAnchor, constant: 42)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor), header.leadingAnchor.constraint(equalTo: leadingAnchor),
      header.trailingAnchor.constraint(equalTo: trailingAnchor), header.heightAnchor.constraint(equalToConstant: 42),
      line.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: ModernSpacing.panelInset),
      line.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -ModernSpacing.panelInset),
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

private struct DockedWorkspaceLayout: Codable {
  var libraryVisible = true
  var libraryWidth: CGFloat = 264
  var tabs: [String] = []
  var active: String? = nil
  var edge = "right"
  var sideWidth: CGFloat = 340
  var bottomHeight: CGFloat = 330
  var detached: [String: WorkspacePanelFrame]? = nil
}

/// The hit strip is separate from controls: dragging a divider never starts an editor selection.
private final class DockResizeStrip: NSView {
  var vertical = true
  // Library chrome and its hit target are deliberately independent. Other
  // dock dividers retain their existing visuals and behavior.
  var softLibraryEdge = false
  var contrastOverride: Bool? { didSet { needsDisplay = true } }
  var showsRestingBoundary: Bool { softLibraryEdge && (contrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast) }
  var onDrag: ((CGFloat) -> Void)?
  var onFinish: (() -> Void)?
  private var previous: NSPoint?
  private var hoverPosition: CGFloat?
  private var boundaryTracking: NSTrackingArea?
  override func resetCursorRects() { addCursorRect(bounds, cursor: vertical ? .resizeLeftRight : .resizeUpDown) }
  override func updateTrackingAreas() {
    if let boundaryTracking { removeTrackingArea(boundaryTracking) }
    if softLibraryEdge {
      let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
      boundaryTracking = area; addTrackingArea(area)
    }
    super.updateTrackingAreas()
  }
  private func indicate(_ event: NSEvent) {
    guard softLibraryEdge else { return }
    let point = convert(event.locationInWindow, from: nil)
    hoverPosition = vertical ? point.y : point.x
    needsDisplay = true
  }
  override func mouseEntered(with event: NSEvent) { indicate(event) }
  override func mouseMoved(with event: NSEvent) { indicate(event) }
  override func mouseExited(with event: NSEvent) { if previous == nil { hoverPosition = nil; needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    guard softLibraryEdge else { return }
    // Increase Contrast gets one legible separator; normal windows have no
    // resting vertical line at all.
    // A compact grip in the gap, never a wall between the rounded surfaces.
    let length = min(36, vertical ? bounds.height : bounds.width)
    let middle = vertical ? bounds.midY : bounds.midX
    let hovering = hoverPosition != nil && window?.isKeyWindow == true
      && (previous != nil || (window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false))
    guard showsRestingBoundary || hovering || window?.firstResponder === self else { return }
    let position = hovering ? (hoverPosition ?? middle) : middle
    let lower = max(0, min((vertical ? bounds.height : bounds.width) - length, position - length / 2))
    (hovering || window?.firstResponder === self ? ModernPalette.accent : ModernPalette.muted).setFill()
    let indicator = vertical ? NSRect(x: bounds.midX - 1, y: lower, width: 2, height: length)
      : NSRect(x: lower, y: bounds.midY - 1, width: length, height: 2)
    NSBezierPath(roundedRect: indicator, xRadius: 1, yRadius: 1).fill()
  }
  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
  override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
  override func keyDown(with event: NSEvent) {
    if vertical && (event.keyCode == 123 || event.keyCode == 124) { adjust(event.keyCode == 124 ? 12 : -12); return }
    if !vertical && (event.keyCode == 125 || event.keyCode == 126) { adjust(event.keyCode == 126 ? 12 : -12); return }
    super.keyDown(with: event)
  }
  override func accessibilityPerformIncrement() -> Bool { adjust(accessibilityDirection * 12); return true }
  override func accessibilityPerformDecrement() -> Bool { adjust(-accessibilityDirection * 12); return true }
  var accessibilityDirection: CGFloat = 1
  private func adjust(_ amount: CGFloat) { onDrag?(amount); onFinish?(); needsDisplay = true }
  override func mouseDown(with event: NSEvent) { previous = event.locationInWindow; indicate(event) }
  override func mouseDragged(with event: NSEvent) {
    guard let previous else { return }
    let next = event.locationInWindow
    self.previous = next
    onDrag?(vertical ? next.x - previous.x : next.y - previous.y)
    indicate(event)
  }
  override func mouseUp(with event: NSEvent) { previous = nil; hoverPosition = nil; needsDisplay = true; onFinish?() }
}

private struct NamedWorkspaceLayout: Codable {
  var name: String
  var frames: [String: WorkspacePanelFrame]
  var visible: [String]
  var group: PanelGroup?
  var docked: DockedWorkspaceLayout? = nil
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

/// Only decorative chrome: cannot intercept mouse, keyboard, accessibility or drag.
private final class WorkspaceTransitionDecoration: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var acceptsFirstResponder: Bool { false }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true; setAccessibilityElement(false)
    autoresizingMask = []
  }
  required init?(coder: NSCoder) { fatalError() }
}

private struct WorkspaceChromeState: Equatable {
  let library: NSRect?
  let auxiliary: NSRect?
  let tab: String?
  let edge: String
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
  private var auxiliaryAppearanceKeys: [String: String] = [:]
  /// Utility controllers use the application theme in both ownership states.
  /// The borrowed content inherits its actual host; a retained independent
  /// window must not freeze the appearance from its construction date.
  private func refreshAuxiliaryAppearance(_ id: String, force: Bool = false) {
    let controller: NSWindowController?
    switch id {
    case "board": controller = app.dateBoardController
    case "reminders": controller = app.remindersController
    default: return
    }
    guard let controller, let window = controller.window else { return }
    let name = (NSApp.appearance ?? NSApp.effectiveAppearance).name.rawValue
    let key = "\(ObjectIdentifier(controller))|\(name)|\(app.defaults.string(forKey: "appearance") ?? "system")|\(ModernPalette.reduceTransparency)"
    guard force || auxiliaryAppearanceKeys[id] != key else { return }
    auxiliaryAppearanceKeys[id] = key
    window.appearance = NSApp.appearance
    let content = (id == "board" && boardOutForWidget) ? window.contentView : (embedded[id]?.body ?? window.contentView)
    content?.appearance = nil
    // Controllers own their semantic layer/text colors; do not reconstruct
    // cards, reload data, or alter the selected reminder on a routine layout.
    if let board = controller as? DateBoardController { board.applyStyle() }
    else if let reminders = controller as? RemindersWindowController { reminders.applyStyle() }
  }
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
    refreshAuxiliaryAppearance(id, force: true)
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
    windowTabs.separateForUtilityWidget(board)
    guard let panel = embedded["board"] else { return false }
    if app.window.attachedSheet != nil && !boardOutForWidget {
      deferUtilityWidgetUntilSheetEnds { [weak self] in self?.app.showDateBoardFromWidget() }
      return true
    }
    if !boardOutForWidget {
      let body = panel.body
      let pins = panel.constraints.filter { $0.firstItem === body || $0.secondItem === body }
      NSLayoutConstraint.deactivate(pins)
      body.removeFromSuperview()
      board.contentView = body
      body.translatesAutoresizingMaskIntoConstraints = true
      controller.setHostedInWorkspace(false)
      boardOutForWidget = true
      refreshAuxiliaryAppearance("board", force: true)
      lastBoardHostSize = .zero
      panel.isHidden = true
      controller.didCloseWidgetWindow = { [weak self, weak panel, weak board] in
        guard let self, let panel, let board else { return }
        board.contentView = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(body, positioned: .below, relativeTo: panel.header)
        NSLayoutConstraint.activate(pins)
        self.boardOutForWidget = false
        self.refreshAuxiliaryAppearance("board", force: true)
        self.lastBoardHostSize = .zero
        self.layout()
      }
    }
    installStandalonePlanningReturn(.board, window: board)
    refreshExternalPlanningPage()
    if board.isMiniaturized { board.deminiaturize(nil) }
    controller.showWindow(nil)
    board.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    return true
  }
  func openIndependentPanel(_ id: String) {
    guard (!locked || fullPlanningSection?.rawValue == id || restoringDockSnapshot || (standardLayout && !dock.tabs.contains(id))), !(id == "board" && boardOutForWidget), let view = embedded[id], let window = hostedController(id)?.window,
      app.window.attachedSheet == nil else { return }
    if id == "board" { app.dateBoardController?.setHostedInWorkspace(false) }
    if id == "reminders" { app.remindersController?.setHostedInWorkspace(false) }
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
    refreshAuxiliaryAppearance(id, force: true)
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
      button.isBordered = false; button.toolTip = "Вернуть в основное окно вкладкой"
      accessory.view = button; window.addTitlebarAccessoryViewController(accessory)
    }
    window.makeKeyAndOrderFront(nil)
    layout(); saveLayout(); refreshControls()
  }
  @objc private func returnToWorkspace(_ sender: NSButton) {
    guard let window = sender.window, window.attachedSheet == nil,
      let id = ["board", "reminders"].first(where: { hostedController($0)?.window === window }) else { return }
    if id == "board" { _ = showFullPlanning(.board); return }
    guard embed(id) != nil else { return }
    forgetDetachedPanel(id)
    if standardLayout { addDockTab(id) }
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
  @objc private func cancelPanelHover() { cancelJoin(); clearDockPreview(); cancelPanelTransition() }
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
  private func noteOnlyGroup(_ original: PanelGroup) -> PanelGroup? {
    var saved = original
    saved.members.removeAll { $0 == "board" || $0 == "today" }
    if saved.members.count < 2 {
      for id in saved.members { frames[id] = saved.originals[id] ?? frames[id] }
      return nil
    }
    if !saved.members.contains(saved.active) { saved.active = saved.members[0] }
    return saved
  }
  private func restoreGroup() {
    guard let data = app.defaults.data(forKey: "workspacePanelGroup"),
          let original = try? JSONDecoder().decode(PanelGroup.self, from: data),
          let saved = noteOnlyGroup(original),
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
  var boardUnavailableView: NSView?
  var suspendedCanvas: SuspendedNoteCanvas?
  // Stable layout uses independent state; never overwrite saved floating layouts.
  var standardLayout: Bool { app.defaults.object(forKey: "standardWorkspaceLayout") as? Bool ?? true }
  private enum StandardOverlay { case none, places, notes }
  private var standardOverlay: StandardOverlay = .none
  private var standardShowPlaces = false
  private var standardShowList = true
  private var dock = DockedWorkspaceLayout()
  private let libraryDivider = DockResizeStrip()
  private let auxiliaryDivider = DockResizeStrip()
  private let auxiliaryShell = NSView()
  private let auxiliaryBody = NSView()
  private let auxiliaryBar = NSStackView()
  private let auxiliaryDrag = WorkspacePanelHeader()
  private let dockTitleLabel = NSTextField(labelWithString: "")
  private static let dockInset = ModernPalette.panelGap
  private static let dockRadius = ModernPalette.panelRadius
  private static let dockHeaderHeight: CGFloat = 38
  private(set) var isHomeVisible = false
  private(set) var fullPlanningSection: NativePlanningWorkspace.Section?
  private(set) var fullGraphController: ConnectionsMapController?
  private var fullWorkspaceActive: Bool { fullPlanningSection != nil || fullGraphController != nil }
  private let fullPlanningShell = NSView()
  private let fullPlanningBody = NSView()
  private let fullPlanningTitle = NSTextField(labelWithString: "")
  private let fullPlanningMenu = ModernButton.menuTrigger("Действия планирования", target: nil, action: nil)
  private let fullGraphReturn = ModernButton(title: "К заметке", target: nil, action: nil)
  private let bottomMapShell = NSView()
  private let bottomMapDivider = DockResizeStrip()
  private let bottomMapCollapsedHeader = NSStackView()
  private let bottomMapCollapsedTitle = NSTextField(labelWithString: "Карта")
  private let mapButton = ModernButton(title: "Карта", target: nil, action: nil)
  private let mapBackButton = ModernButton()
  private let mapForwardButton = ModernButton()
  private(set) var bottomMapView: BottomConnectionsMapView?
  private var bottomMapRoot: URL?
  private(set) var bottomMapRequested = false
  private var bottomMapExplicitlyCollapsed = false
  private var bottomMapDesiredHeight: CGFloat?
  private var bottomMapActuallyCollapsed = false
  private var lastBottomMapMinimumEditorHeight: CGFloat = 0
  private weak var bottomMapRestoreButton: ModernButton?
  var isBottomMapVisible: Bool { bottomMapRequested && !bottomMapShell.isHidden && bottomMapShell.superview != nil }
  var bottomMapFrame: NSRect { bottomMapShell.frame }
  var isBottomMapCollapsed: Bool { isBottomMapVisible && bottomMapActuallyCollapsed }
  var isBottomMapGrouped: Bool { standardLayout && bottomMapRequested && dock.tabs.contains("noteMap") }

  private var fullPlanningChromeInstalled = false
  private var prePlanningVisibleViews: [NSView] = []
  private(set) weak var planningReturnResponder: NSResponder?
  var fullPlanningFrame: NSRect { fullPlanningShell.frame }
  var fullPlanningIsVisible: Bool { fullWorkspaceActive && !fullPlanningShell.isHidden && !isHomeVisible }
  var isFullGraphVisible: Bool { fullGraphController != nil && fullPlanningIsVisible }
  var isFullPlanningVisible: Bool { fullPlanningIsVisible }
  private var preHomeVisibleViews: [NSView] = []
  var auxiliaryHeaderFrame: NSRect { auxiliaryDrag.convert(auxiliaryDrag.bounds, to: host) }
  var auxiliarySurfaceFrame: NSRect { auxiliaryShell.frame }
  var libraryDividerFrame: NSRect { libraryDivider.frame }
  var isAuxiliaryHeaderVisible: Bool { !auxiliaryShell.isHidden && !isHomeVisible }
  /// Root owns Home and responder restoration. Do not remove or reparent the
  /// live editor/preview, mutate saved layout, or hide auxiliary windows.
  func setHomeVisible(_ visible: Bool) {
    guard visible != isHomeVisible else { return }
    if visible { leaveFullPlanning() }
    isHomeVisible = visible
    cancelPanelTransition(); clearDockPreview(); cancelJoin()
    if visible {
      var views: [NSView] = [main, sidebar, toolsPanel, auxiliaryShell, libraryDivider, auxiliaryDivider, rail, bottomMapShell, bottomMapDivider]
      views.append(contentsOf: embedded.values.map { $0 as NSView })
      if let navigation = standardNavigation, navigation.superview === host { views.append(navigation) }
      if let planning = standardPlanning, planning.superview === host { views.append(planning) }
      preHomeVisibleViews = views.filter { $0.superview === host && !$0.isHidden }
      preHomeVisibleViews.forEach { $0.isHidden = true }
      setTitlebarGearVisible(false); setTitlebarLibraryVisible(false)
    } else {
      preHomeVisibleViews.forEach { $0.isHidden = false }; preHomeVisibleViews.removeAll()
      layout()
      confirmHomeReturn()
    }
  }
  private func revealWorkAreaIfNeeded() { if isHomeVisible { app.showWorkArea() } }
  private var pendingDockEdge: String?
  private var dockGuide: WorkspaceTransitionDecoration?
  private var transitionDecoration: WorkspaceTransitionDecoration?
  private var transitionGeneration: UInt64 = 0
  private var transitionDepth = 0
  private var transitionStart: WorkspaceChromeState?
  private var transitionAccessibilityOverride: (motion: Bool, transparency: Bool)?
  private var transitionAccessibilityObserver: NSObjectProtocol?
  private let transitionAnimationKey = "workspace.chrome.opacity"
  private let previewAnimationKey = "workspace.dock.opacity"
  var panelTransitionIsAnimating: Bool {
    sidebar.layer?.animation(forKey: transitionAnimationKey) != nil || transitionDecoration?.layer?.animation(forKey: transitionAnimationKey) != nil
  }
  var panelTransitionDecorationCount: Int { transitionDecoration?.superview == nil ? 0 : 1 }
  var dockPreviewCount: Int { dockGuide?.superview == nil ? 0 : 1 }
  var dockPreviewIsAnimating: Bool { dockGuide?.layer?.animation(forKey: previewAnimationKey) != nil }
  /// Tests supply both settings without mutating system-wide accessibility preferences.
  func setPanelTransitionAccessibilityOverride(reduceMotion: Bool?, reduceTransparency: Bool?) {
    if let reduceMotion, let reduceTransparency { transitionAccessibilityOverride = (reduceMotion, reduceTransparency) }
    else { transitionAccessibilityOverride = nil }
    refreshTransitionAccessibility()
  }
  private var reduceMotion: Bool { transitionAccessibilityOverride?.motion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  private var reduceTransparency: Bool { transitionAccessibilityOverride?.transparency ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
  private var auxiliaryOverlayRequested = false
  private var detachedDockTabs = Set<String>()
  private var detachedFolderWindow: NSWindow?
  private var detachedCloseObservers: [String: NSObjectProtocol] = [:]
  private var detachedFrameObservers: [String: [NSObjectProtocol]] = [:]
  private var restoringDockSnapshot = false
  private var standardDockInitialized = false
  private var standardFocus = false
  private var standardInspector = false
  private var standardInspectorOverlayRequested = false
  private var standardPlanningContent = false
  var isStandardPlanningVisible: Bool { fullPlanningIsVisible }
  var isPlanningInputFocused: Bool {
    if fullPlanningIsVisible { return true }
    guard standardLayout, standardPlanningContent, let responder = app.window.firstResponder else { return false }
    let candidate = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder as? NSView
    guard let candidate else { return false }
    if let planning = standardPlanning, candidate.isDescendant(of: planning) { return true }
    return embedded.values.contains { !$0.isHidden && candidate.isDescendant(of: $0) }
  }
  var dockedPanelIDs: [String] { dock.tabs }
  var activeDockedPanelID: String? { dock.active }
  var dockedPanelEdge: String { dock.edge }
  var dockedLibraryWidth: CGFloat { dock.libraryWidth }
  // Per-workspace test seam: never changes the user's system-wide setting.
  func setLibraryBoundaryContrastOverride(_ override: Bool?) { libraryDivider.contrastOverride = override }
  var libraryBoundaryShowsRestingLine: Bool { libraryDivider.showsRestingBoundary }
  var detachedDockedPanelIDs: Set<String> { detachedDockTabs }
  private var detachedInspectorVisible = false
  private var standardRouting = false
  var standardPlanning: NativePlanningWorkspace?
  private var standardNavigation: NativeLibraryNavigation?
  private weak var floatingCanvasButton: NSButton?
  private weak var libraryTrashButton: NSView?
  private var notesToggle: NSButton?
  private weak var titlebarGear: NSButton?
  // .right titlebar accessory controllers observe their view's width. Merely
  // hiding the view leaves its entire width reserved in the titlebar, hence
  // the old list icon floated inward by the 36pt invisible settings button.
  private func setTitlebarButton(_ button: NSButton?, visible: Bool, width: CGFloat) {
    guard let button else { return }
    let target: CGFloat = visible ? width : 0
    if abs(button.frame.width - target) > 0.1 { button.frame.size.width = target }
    button.isHidden = !visible
  }
  private func setTitlebarGearVisible(_ visible: Bool) {
    setTitlebarButton(titlebarGear, visible: visible, width: 36)
  }
  private func setTitlebarLibraryVisible(_ visible: Bool) {
    guard let notesToggle else { return }
    setTitlebarButton(notesToggle, visible: visible, width: notesToggle.intrinsicContentSize.width)
  }
  private var standardInstalled = false
  var unsavedCanvasDocuments: [URL: [UUID: FreeCanvasDocument]] = [:]
  private(set) var frames: [String: WorkspacePanelFrame] = [:]
  private var dragStart: [String: WorkspacePanelFrame] = [:]
  private var collapsePending: Set<String> = []
  private var maximized: [String: WorkspacePanelFrame] = [:]
  private var timer: Timer?
  private var activationMonitor: Any?
  deinit { if let observer = pendingUtilitySheetObserver { NotificationCenter.default.removeObserver(observer) }; if let observer = transitionAccessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }; if let monitor = activationMonitor { NSEvent.removeMonitor(monitor) }; timer?.invalidate(); for observer in detachedCloseObservers.values { NotificationCenter.default.removeObserver(observer) }; for observer in detachedFrameObservers.values.flatMap({ $0 }) { NotificationCenter.default.removeObserver(observer) } }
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
    leaveFullPlanning()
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
    if !standardLayout { host.addSubview(toolsPanel, positioned: .above, relativeTo: nil) }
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
  func recordActiveNote() {
    leaveFullPlanning()
    beginPanelTransition(); defer { endPanelTransition() }
    if !app.quickMode { keepInspectorHeightAfterQuick = false }
    if standardLayout, standardInstalled {
      let hadNotesOverlay = standardOverlay == .notes && host.bounds.width < 720
      standardNavigation?.selectSection(.notes)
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
      app.titleField.topAnchor.constraint(equalTo: body.topAnchor, constant: ModernSpacing.md),
      titleDivider.leadingAnchor.constraint(equalTo: app.titleField.leadingAnchor),
      titleDivider.trailingAnchor.constraint(equalTo: app.titleField.trailingAnchor),
      titleDividerOffset!, titleDividerThickness!
    ]
    bodyWithoutSearch = app.editorScroll.topAnchor.constraint(equalTo: titleDivider.bottomAnchor, constant: ModernSpacing.sm)
    if let find = app.workspaceFindBar {
      compactEditorLayout.append(find.topAnchor.constraint(equalTo: titleDivider.bottomAnchor, constant: 8))
      bodyWithSearch = app.editorScroll.topAnchor.constraint(equalTo: find.bottomAnchor, constant: 8)
    }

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
    read.configureCompactCommand()
    read.target = self; read.action = #selector(toggleReading)
    read.identifier = NSUserInterfaceItemIdentifier("noteReadingToggle")
    read.setAccessibilityLabel("Чтение")
    more.addItem(withTitle: "Действия"); more.isBordered = false
    more.setAccessibilityLabel("Действия с заметкой")
    func add(_ title: String, _ action: Selector) {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = app
      more.menu?.addItem(item)
    }
    let widthMenu = NSMenu(title: "Вид текста")
    for (title, tag) in [("Комфортная ширина", 1), ("По ширине панели", 0)] {
      let item = NSMenuItem(title: title, action: #selector(NotesApp.chooseReadableNoteWidth(_:)), keyEquivalent: "")
      item.tag = tag; item.target = app; widthMenu.addItem(item)
    }
    let width = NSMenuItem(title: "Вид текста", action: nil, keyEquivalent: "")
    width.submenu = widthMenu; more.menu?.addItem(width)
    add("Режим фокуса", #selector(NotesApp.toggleReadingFocus))
    let inspector = NSMenuItem(title: "Оглавление", action: #selector(toggleInspector), keyEquivalent: "")
    inspector.target = self; more.menu?.addItem(inspector)
    // Board creation is a separate document action available via the global
    // insertion menu and Boards section, not an action on this text.
    more.menu?.addItem(.separator())
    add("На полотно дат…", #selector(NotesApp.addCurrentNoteToDateBoard))
    add("История изменений…", #selector(NotesApp.showNoteHistory))
    add("Экспорт PDF…", #selector(NotesApp.showPDFSettings))


    for (button, title, symbol, action, id) in [
      (mapBackButton, "Назад", "chevron.left", #selector(NotesApp.mapNavigateBack), "noteMapBack"),
      (mapForwardButton, "Вперёд", "chevron.right", #selector(NotesApp.mapNavigateForward), "noteMapForward")
    ] {
      button.role = .plain; button.imagePosition = .imageOnly; button.controlSize = .small
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      button.target = app; button.action = action; button.toolTip = title
      button.setAccessibilityLabel(title); button.setAccessibilityIdentifier(id)
      button.widthAnchor.constraint(equalToConstant: 27).isActive = true
      button.isHidden = true
      main.controls.addArrangedSubview(button)
    }
    mapButton.configureCompactCommand(selectedState: true)
    mapButton.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: nil)
    mapButton.target = app; mapButton.action = #selector(NotesApp.toggleBottomMap)
    mapButton.setAccessibilityIdentifier("noteBottomMapToggle")
    mapButton.setAccessibilityLabel("Карта"); mapButton.toolTip = "Открыть или закрыть карту заметки"
    // Keep trailing map/menu stationary as the reading label changes width.
    main.controls.addArrangedSubview(read)
    main.controls.addArrangedSubview(mapButton)
    let openCanvas = ModernButton()
    openCanvas.role = .plain
    openCanvas.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: nil)
      ?? NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
    openCanvas.imagePosition = .imageOnly
    openCanvas.identifier = NSUserInterfaceItemIdentifier("editorOpenFreeCanvas")
    openCanvas.setAccessibilityLabel("Открыть доску")
    openCanvas.target = self
    openCanvas.action = #selector(showFreeCanvas)
    openCanvas.widthAnchor.constraint(equalToConstant: 28).isActive = true
    openCanvas.heightAnchor.constraint(equalToConstant: 28).isActive = true
    main.controls.addArrangedSubview(openCanvas)
    floatingCanvasButton = openCanvas
    let actions = ModernButton.menuTrigger("Действия с заметкой", target: self, action: #selector(noteActions(_:)))
    main.controls.addArrangedSubview(actions)
  }

  private func menuItem(_ title: String, _ id: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(togglePanel(_:)), keyEquivalent: "")
    item.target = self; item.representedObject = id
    return item
  }
  private func installViewMenu() {
    viewMenu.delegate = self
    let zoomEditor = NSMenuItem(title: "Развернуть заметку / вернуть размер", action: #selector(toggleEditorSize), keyEquivalent: "")
    zoomEditor.target = self
    viewMenu.addItem(zoomEditor)
    viewMenu.addItem(.separator())
    for (id, title) in panelChoices { viewMenu.addItem(menuItem(title, id)) }
    viewMenu.addItem(.separator())
    let standard = NSMenuItem(title: "Раскладка по умолчанию", action: #selector(restoreStandardWorkspace), keyEquivalent: "")
    standard.target = self; viewMenu.addItem(standard)
    let free = NSMenuItem(title: "Свободная раскладка (плавающие панели)", action: #selector(showDetachedWorkspace), keyEquivalent: "")
    free.target = self; viewMenu.addItem(free)
    viewMenu.addItem(.separator())
    let layouts = NSMenuItem(title: "Расположение панелей", action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: "Расположение панелей")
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
  var panelChoices: [(String, String)] { [("sidebar", "Библиотека"), ("editor", "Заметка"),
    ("folders", "Дерево папок"), ("info", "Оглавление"), ("today", "План на день"), ("board", "Полотно дат"),
    ("reminders", "Напоминания"),
    ("fullTools", "Полная панель редактора")] }
  func isVisible(_ id: String) -> Bool {
    if id == "board" { return fullPlanningSection == .board || app.dateBoardController?.window?.isVisible == true || windowTabs.contains(app.dateBoardController?.window) }
    if id == "today" { return fullPlanningSection == .today || app.dateBoardController?.existingDayPlanWindow?.isVisible == true }
    if standardLayout && standardInstalled && !app.quickMode {
      switch id {
      case "sidebar": return !sidebar.isHidden
      case "editor": return !main.isHidden
      case "info", "outline": return dock.tabs.contains("info") || (detachedDockTabs.contains("info") && info?.window?.isVisible == true)
      case "today": return dock.tabs.contains("today") || (detachedDockTabs.contains("today") && detachedWindow("today")?.isVisible == true)
      case "folders": return dock.tabs.contains("folders") || (detachedDockTabs.contains("folders") && detachedFolderWindow?.isVisible == true)
      case "board": return dock.tabs.contains("board")
        || app.dateBoardController?.window?.isVisible == true
      case "reminders": return dock.tabs.contains("reminders")
        || app.remindersController?.window?.isVisible == true
      default: break
      }
    }
    switch id {
    case "sidebar": return app.menuVisible && (!sidebar.isHidden || groupedPanels.contains("sidebar"))
    case "editor": return !main.isHidden || groupedPanels.contains("editor")
    case "folders": return detachedFolderWindow?.isVisible == true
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
      if item.action == #selector(showRegularNote) {
        item.state = canvasBoard == nil && app.currentDocumentKind != .board ? .on : .off
        item.isEnabled = app.currentDocumentKind != .board
      }
      if [#selector(NotesApp.toggleReadableNoteWidth), #selector(NotesApp.toggleReadingFocus),
          #selector(NotesApp.showPDFSettings)].contains(item.action) {
        item.isEnabled = app.currentDocumentKind != .board
      }
      if let id = item.representedObject as? String {
        if id == "editor" && item.action == #selector(togglePanel(_:)) {
          item.title = standardLayout ? "Фокус на заметке" : "Заметка"
          item.state = standardLayout ? .off : (isVisible(id) ? .on : .off)
        } else if item.action == #selector(NotesApp.performNoteAction(_:)) {
          if ["preview", "editor", "readingFocus", "noteFind"].contains(id) {
            item.isEnabled = app.currentDocumentKind != .board
          }
          switch id {
          case "preview": item.state = app.mode.selectedSegment == 1 && canvasBoard == nil ? .on : .off
          case "editor": item.state = app.mode.selectedSegment == 0 && canvasBoard == nil ? .on : .off
          case "readingFocus": item.state = app.readingFocus.isActive ? .on : .off
          case "autoHide": item.state = app.autoHide.state
          case "dates": item.state = app.showDates ? .on : .off
          default: item.state = .off
          }
        } else { item.state = isVisible(id) ? .on : .off }
      }
      if item.action == #selector(NotesApp.toggleReadableNoteWidth) { item.state = app.readableNoteWidth ? .on : .off }
    }
  }
  /// Use measured button content, not a reserved maximum-width tile.
  /// The trailing map is independent; narrow panels compress the heading,
  /// then the map label, before giving up the signed Reading command.
  private func updateReadingHeaderControl(reading: Bool) {
    let title = reading ? "Редактировать" : "Чтение"
    let remaining = main.controls.arrangedSubviews.filter { $0 !== read && $0 !== mapButton && !$0.isHidden }
    let otherWidth = remaining.reduce(CGFloat.zero) { total, view in
      let intrinsic = view.intrinsicContentSize.width
      return total + (intrinsic > 0 ? intrinsic : ModernSpacing.compactControl)
    }
    let count = remaining.count + (read.isHidden ? 0 : 1) + (mapButton.isHidden ? 0 : 1)
    let headerWidth = main.header.bounds.width
    let closeWidth: CGFloat = main.closeButton.isHidden ? 0 : ModernSpacing.compactControl + ModernSpacing.iconGap
    let available = headerWidth > 0
      ? headerWidth - 2 * ModernSpacing.panelInset - otherWidth
        - CGFloat(max(0, count - 1)) * ModernSpacing.controlGap
        - closeWidth - 2 * ModernSpacing.iconGap - 40
      : .greatestFiniteMagnitude
    let mapWidth = mapButton.isHidden ? 0 : mapButton.compactCommandWidth(for: "Карта")
    let mapIconWidth = mapButton.isHidden ? 0 : mapButton.compactCommandWidth(for: "", iconOnly: true)
    var readingTitle = title
    var readWidth = read.isHidden ? 0 : read.compactCommandWidth(for: title)
    // Shorten the long editing label only where the complete pair cannot fit.
    if reading && readWidth + mapWidth > available && !read.isHidden {
      readingTitle = "Правка"; readWidth = read.compactCommandWidth(for: readingTitle)
    }
    let mapIconOnly = !mapButton.isHidden && readWidth + mapWidth > available
    mapButton.imagePosition = mapIconOnly ? .imageOnly : .imageLeading
    let actualMapWidth = mapIconOnly ? mapIconWidth : mapWidth
    let readIconOnly = !read.isHidden && readWidth + actualMapWidth > available
    read.imagePosition = readIconOnly ? .imageOnly : .imageLeading
    read.title = readingTitle
    read.image = NSImage(systemSymbolName: reading ? "square.and.pencil" : "book", accessibilityDescription: nil)
    read.setAccessibilityLabel(title)
    read.toolTip = title
    read.invalidateIntrinsicContentSize()
    mapButton.invalidateIntrinsicContentSize()
  }

  func refreshControls(measureTitle: Bool = true) {
    let boardOnly = (app.currentDocumentKind == .board || isEmptyBoardScopeVisible) && !app.quickMode
    let emptyDocument = isEmptyDocumentScopeVisible && !app.quickMode
    let readingActive = !boardOnly && !emptyDocument && canvasBoard == nil && app.mode.selectedSegment == 1
    mapButton.isHidden = app.quickMode || emptyDocument || app.currentURL == nil
    mapButton.state = bottomMapRequested ? .on : .off
    mapButton.setAccessibilityLabel(bottomMapRequested ? "Закрыть карту" : "Карта")
    mapBackButton.isHidden = app.quickMode || app.currentURL == nil || !app.mapNavigationControlsEnabled
      || (app.mapBackHistory.isEmpty && app.mapForwardHistory.isEmpty)
    mapForwardButton.isHidden = mapBackButton.isHidden
    mapBackButton.isEnabled = !app.mapBackHistory.isEmpty
    mapForwardButton.isEnabled = !app.mapForwardHistory.isEmpty
    read.isHidden = boardOnly || emptyDocument
    for case let button as NSButton in main.controls.arrangedSubviews
      where button.action == #selector(NotesApp.toggleNoteFind) {
      button.isHidden = boardOnly || emptyDocument
    }
    main.label.stringValue = isEmptyBoardScopeVisible ? "Доска" : (app.selectedTopicPath.isEmpty ? (boardOnly ? "Доска" : "Заметка") : app.selectedTopicPath)
    updateReadingHeaderControl(reading: readingActive)
    let reading = app.mode.selectedSegment == 1 && !app.quickMode
    app.titleField.isHidden = reading
    titleDivider.isHidden = !compact || reading || app.quickMode
    titleDividerOffset?.constant = reading ? 0 : 4
    titleDividerThickness?.constant = reading ? 0 : 0.5
    bodyWithoutSearch?.constant = reading ? 0 : 6
    compactEditorLayout.first?.constant = reading ? 4 : 12
    if reading { app.titleHeight.constant = 0 }
    else if measureTitle, compact, !app.quickMode {
      let width = max(120, standardLayout ? app.noteTitleLayoutWidth : main.body.bounds.width - 48)
      let title = app.titleField.stringValue.isEmpty ? "Название заметки" : app.titleField.stringValue
      let rect = (title as NSString).boundingRect(with: NSSize(width: width, height: 10000),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: app.titleField.font ?? NSFont.systemFont(ofSize: 28)])
      app.titleHeight.constant = max(ceil((app.titleField.font?.ascender ?? 26) - (app.titleField.font?.descender ?? -7)) + 2, ceil(rect.height) + 2)
    } else if measureTitle, !app.quickMode { app.titleHeight.constant = max(44, app.titleHeight.constant) }
    standardNavigation?.refreshLibraryChrome()
    refreshStatus?.stringValue = app.manualRefreshStarted != nil ? "Обновление…" : app.refreshButton.title == "✓ Обновлено" ? "Список обновлён" : app.refreshButton.title == "Повторить обновление" ? "Не удалось обновить" : ""
    refreshWheel?.isEnabled = app.manualRefreshStarted == nil
    if standardLayout && standardInstalled {
      sidebar.label.stringValue = standardNavigation?.scopeTitle ?? "Заметки"
      libraryCount?.stringValue = String(app.tree.reduce(0) { $0 + $1.noteCount })
    } else {
      sidebar.label.stringValue = "Библиотека"
      libraryCount?.stringValue = "Всего (\(app.allNotes.reduce(0) { $0 + $1.noteCount }))"
    }
    contextFormat?.update()
    for (id, control) in settingsChecks { control.state = isVisible(id) ? .on : .off }
    if bottomMapRequested, !isBottomMapGrouped, !adjusting, !app.quickMode, !isHomeVisible,
      !fullWorkspaceActive, !app.readingFocus.isActive, main.bounds.width > 0 {
      main.layoutSubtreeIfNeeded()
      if abs(minimumMapEditorHeight(for: main.bounds.width) - lastBottomMapMinimumEditorHeight) > 2 { layout() }
    }
  }
  @objc func toggleReading() {
    app.toggleNoteReading(); refreshControls()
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
    if menu === more.menu {
      for item in menu.items {
        if let submenu = item.submenu, item.title == "Вид текста" {
          item.isEnabled = app.currentDocumentKind != .board
          for choice in submenu.items {
            choice.state = (choice.tag == 1) == app.readableNoteWidth ? .on : .off
            choice.isEnabled = item.isEnabled
          }
        }
        if item.action == #selector(NotesApp.toggleReadingFocus) {
          item.state = app.readingFocus.isActive ? .on : .off
        }
        if item.action == #selector(toggleInspector) {
          item.state = isVisible("info") ? .on : .off
        }
      }
    }
    ModernDropdown.present(menu: menu, anchor: button, skipFirst: true)
  }
  @objc private func toggleInspector() {
    if !standardLayout && groupedPanels.contains("tools") { selectPanel("tools") }
    else { setVisible("info", !isVisible("info")) }
  }
  @objc func togglePanel(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    if id == "editor" && standardLayout {
      setVisible(id, true)
      if let canvasBoard { canvasBoard.focusCanvas() }
      else if app.mode.selectedSegment == 1 { app.window.makeFirstResponder(app.preview) }
      else { app.window.makeFirstResponder(app.editor) }
      return
    }
    setVisible(id, !isVisible(id))
  }
  func setVisible(_ id: String, _ visible: Bool) {
    if id == "board" || id == "today", let section = NativePlanningWorkspace.Section(rawValue: id) {
      if visible { _ = showFullPlanning(section) }
      else if fullPlanningSection == section { app.showHome() }
      else if id == "board" { app.dateBoardController?.close() }
      else { app.dateBoardController?.sharedDayPlanController().close() }
      return
    }
    if id == "reminders" && fullWorkspaceActive { if visible { _ = openAuxiliaryIndependently(id) } else { app.remindersController?.close() }; return }
    leaveFullPlanning()
    revealWorkAreaIfNeeded()
    if app.quickMode { app.expandQuickNote() }
    if app.readingFocus.isActive { app.leaveReadingFocus() }
    if standardLayout && standardInstalled {
      switch id {
      case "sidebar": setSidebarVisible(visible); return
      case "editor": if visible { recordActiveNote() }; return
      case "info", "outline", "tools":
        if visible { activateDockTab("info") }
        else if detachedDockTabs.contains("info") { info?.window?.close() }
        else { closeDockTab("info") }; return
      case "today", "board", "reminders":
        if visible { activateDockTab(id) }
        else if !dock.tabs.contains(id) {
          if id == "board" { app.dateBoardController?.close() }
          else if id == "reminders" { app.remindersController?.close() }
          else { app.dateBoardController?.sharedDayPlanController().close() }
        } else { closeDockTab(id) }; return
      case "folders":
        if visible { activateDockTab(id) }
        else if detachedDockTabs.contains(id) { detachedFolderWindow?.close() }
        else { closeDockTab(id) }; return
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
    case "folders": if visible { detachFolderTree() } else { detachedFolderWindow?.close() }
    case "today": if visible { app.showDayPlan() }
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
    let hint = NSTextField(wrappingLabelWithString: "Перетаскивай заголовки панелей или используй меню размещения. Сохранённые раскладки не меняют заметки.")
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
    let ids = ["editor", "sidebar", "info", "fullTools"] + Self.embeddable
    if standardLayout { persistDock() }
    namedLayouts.removeAll { $0.name == name }
    namedLayouts.append(NamedWorkspaceLayout(name: name, frames: frames, visible: ids.filter { isVisible($0) }, group: group, docked: standardLayout ? dock : nil))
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
    revealWorkAreaIfNeeded()
    guard let saved = namedLayouts.first(where: { $0.name == name }) else { return }
    if let restored = saved.docked {
      setStandardLayout(true); dock = restored; standardShowList = dock.libraryVisible
      standardFocus = false; standardOverlay = .none; restoreDockTabs(); auxiliaryOverlayRequested = false; persistDock(); layout(); refreshControls(); return
    }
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
    embeddedVisible.remove("board")
    if let original = saved.group, let savedGroup = noteOnlyGroup(original), savedGroup.members.count >= 2,
      savedGroup.members.contains(savedGroup.active),
      savedGroup.members.allSatisfy({ id in panels.contains(where: { $0.0 == id }) }) { group = savedGroup }
    app.defaults.set(visible.contains("fullTools"), forKey: "workspaceFullTools")
    rebuildRail(); layout(); applyCompactChrome(); saveLayout(); refreshControls()
  }
  @objc func resetLayout() { restoreStandardWorkspace() }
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
    // Old planning panels are no longer restored beside the editor. Their
    // independent window/controller and saved frame remain available.
    embeddedVisible.remove("board")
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
    let boardOnly = (app.currentDocumentKind == .board || isEmptyBoardScopeVisible) && !app.quickMode
    let boardVisible = canvasBoard != nil && !app.quickMode
    let emptyDocument = isEmptyDocumentScopeVisible && !app.quickMode
    main.header.isHidden = app.quickMode
    main.body.isHidden = boardVisible || boardOnly || emptyDocument
    boardUnavailableView?.isHidden = !(boardOnly || emptyDocument) || boardVisible
    if boardVisible || boardOnly || emptyDocument { main.toolTip = nil }
    read.isHidden = boardOnly || emptyDocument
    for case let button as NSButton in main.controls.arrangedSubviews
      where button.action == #selector(NotesApp.toggleNoteFind) {
      button.isHidden = boardOnly || emptyDocument
    }
    canvasDragHandle.isLocked = locked
    canvasDragHandle.isHidden = true // The visible note header is the drag handle.
    canvasBoard?.isHidden = !boardVisible
    canvasBoard?.usesNativeNoteNavigation = standardLayout
    canvasBoard?.allowsReturnToNote = false
    main.contentTop.constant = app.quickMode ? 0 : 42
    if main.showingCanvas != (boardVisible || boardOnly) { main.showingCanvas = boardVisible || boardOnly }
    if railOnCanvas != shouldOverlayRailOnCanvas { rebuildRail() }
  }

  func layout() {
    guard !adjusting, !app.readingFocus.isActive, !isHomeVisible else { return }
    adjusting = true; defer { adjusting = false }
    let quick = app.quickMode
    if fullWorkspaceActive {
      if quick { leaveFullPlanning() }
      else { layoutFullPlanning(); return }
    }
    if quick && !isQuick { main.isHidden = false; toolsBeforeQuick = !toolsPanel.isHidden; toolsPanel.isHidden = true }
    if !quick && isQuick { main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden"); toolsPanel.isHidden = !toolsBeforeQuick }
    if isQuick != quick {
      cancelPanelTransition(); clearDockPreview()
      cancelJoin(); rebuildRail()
      windowTabs.quickModeChanged(quick)
    }
    isQuick = quick
    if quick { restoreEditorLayout(activateLegacy: false) }
    if standardInstalled {
      if !detachedDockTabs.contains("folders") { standardNavigation?.isHidden = quick || !standardLayout }
      standardPlanning?.isHidden = quick || !standardLayout || !standardPlanningContent
      if quick || !standardLayout { standardPlanning?.setActive(false) }
    }
    updateEditorChrome()
    if standardLayout && standardInstalled && !quick {
      layoutStandardWorkspace()
      return
    }
    setTitlebarLibraryVisible(false)
    fullPlanningShell.isHidden = true; auxiliaryShell.isHidden = true; libraryDivider.isHidden = true; auxiliaryDivider.isHidden = true
    main.grip.isHidden = quick
    main.resizeEnabled = !quick; sidebar.resizeEnabled = !quick
    main.header.stablePosition = false; sidebar.header.stablePosition = false
    main.closeButton.isHidden = false; sidebar.closeButton.isHidden = false
    if !standardLayout { setTitlebarGearVisible(true) }
    sidebar.isHidden = quick || !app.menuVisible
    for (id, view) in embedded { view.isHidden = quick || !embeddedVisible.contains(id) }
    if quick {
      _ = layoutBottomMap(in: .zero, allowed: false)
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
        if id == "editor" {
          let area = NSRect(x: f.x, y: host.bounds.height - f.y - f.height, width: f.width, height: f.height)
          let reduced = layoutBottomMap(in: area, allowed: !panel.isHidden)
          applyFrame(WorkspacePanelFrame(x: reduced.minX, y: host.bounds.height - reduced.maxY,
            width: reduced.width, height: reduced.height), to: panel)
        } else { applyFrame(f, to: panel) }
      }
      main.layer?.cornerRadius = 24
      applyCompactChrome()
    }
    if boardOutForWidget { embedded["board"]?.isHidden = true }
    app.sideHandle.isHidden = true
    host.layoutSubtreeIfNeeded()
    app.applyNoteContentWidth()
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
    navigation.isEnabledInWorkspace = true
    navigation.installUnifiedLibrary(in: app.sidebarView)
    if let data = app.defaults.data(forKey: "dockedWorkspaceLayoutV2"),
       let saved = try? JSONDecoder().decode(DockedWorkspaceLayout.self, from: data) { dock = saved }
    standardShowList = dock.libraryVisible
    installDockChrome()
    navigation.onShowFolders = { [weak self] in self?.setVisible("folders", true) }
    navigation.onSectionChange = { [weak self] section in
      guard let self, self.standardLayout, !self.standardRouting else { return }
      switch section {
      case .notes:
        self.standardOverlay = .none
        self.layout()
      case .today: _ = self.showStandardPlanning(.today)
      case .planning: _ = self.showStandardPlanning(.board)
      }
    }
    navigation.onScopeChange = { [weak self] _ in
      guard let self, self.standardLayout else { return }
      self.standardShowList = true
      self.standardFocus = false
      if self.host.bounds.width < 720 { self.standardOverlay = .notes }
      else { self.standardOverlay = .none }
      self.layout()
      self.refreshControls()
    }
    let accessory = NSTitlebarAccessoryViewController()
    accessory.layoutAttribute = .right
    // A single, labelled accessory. A hidden sibling in an NSStackView used
    // to leave a large visual gap before the unexplained list icon.
    let listButton = ModernButton(title: "Библиотека", target: self, action: #selector(toggleStandardList))
    listButton.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)
    listButton.imagePosition = .imageLeading
    listButton.role = .muted
    listButton.controlSize = .small
    listButton.font = .systemFont(ofSize: 13, weight: .medium)
    listButton.compactTitlebar = true
    listButton.identifier = NSUserInterfaceItemIdentifier("standardListToggle")
    listButton.setAccessibilityIdentifier("standardListToggle")
    listButton.setAccessibilityLabel("Библиотека")
    listButton.isBordered = false
    listButton.frame = NSRect(origin: .zero, size: NSSize(width: listButton.intrinsicContentSize.width, height: 26))
    accessory.view = listButton
    app.window.addTitlebarAccessoryViewController(accessory)
    notesToggle = listButton
    detachedInspectorVisible = !toolsPanel.isHidden
    standardInstalled = true
    if standardLayout { app.menuVisible = standardShowList }
    layout(); app.applySearch(); applyCompactChrome()
  }

  func restoreStandardDestination() {
    guard standardLayout else { return }
    restoreDockTabs()
    auxiliaryOverlayRequested = false
    layout()
  }

  @objc func restoreStandardWorkspace() {
    revealWorkAreaIfNeeded()
    setStandardLayout(true)
    dock = DockedWorkspaceLayout()
    reconcileDetachedPanels([:])
    standardShowList = true; standardFocus = false; standardOverlay = .none
    standardPlanningContent = false; standardInspector = false
    persistDock(); layout(); refreshControls()
  }
  @objc func showDetachedWorkspace() { revealWorkAreaIfNeeded(); setStandardLayout(false) }

  func setStandardLayout(_ enabled: Bool) {
    leaveFullPlanning()
    if enabled != standardLayout { cancelPanelTransition(); clearDockPreview() }
    guard standardInstalled else { return }
    app.leaveReadingFocus()
    if app.quickMode { app.expandQuickNote() }
    guard enabled != standardLayout else {
      if enabled {
        standardFocus = false; standardOverlay = .none; recordActiveNote()
      }
      return
    }
    cancelJoin()
    if enabled { detachedInspectorVisible = !toolsPanel.isHidden }
    app.defaults.set(enabled, forKey: "standardWorkspaceLayout")
    app.applyWorkspaceTitleStyle()
    standardNavigation?.isEnabledInWorkspace = true
    standardOverlay = .none; standardFocus = false
    standardPlanningContent = false
    standardPlanning?.setActive(false)
    standardInspector = false
    standardInspectorOverlayRequested = false
    toolsPanel.isHidden = true
    if enabled { app.menuVisible = standardShowList; standardNavigation?.selectSection(.notes); restoreDockTabs() }
    else {
      restoreFloatingDockContents()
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
    standardOverlay = standardOverlay == .places ? .none : .places
    layout()
  }

  @objc private func toggleStandardList() {
    revealWorkAreaIfNeeded()
    beginPanelTransition(); defer { endPanelTransition() }
    guard standardLayout else { return }
    if host.bounds.width < 720 {
      standardOverlay = standardOverlay == .notes ? .none : .notes
      standardFocus = false; layout(); return
    }
    setSidebarVisible(!standardShowList)
  }

  @discardableResult
  func showStandardPlanning(_ section: NativePlanningWorkspace.Section, day: String? = nil) -> Bool {
    if section == .today || section == .board { return showFullPlanning(section, day: day) }
    if fullWorkspaceActive { return openAuxiliaryIndependently("reminders") }
    revealWorkAreaIfNeeded()
    beginPanelTransition(); defer { endPanelTransition() }
    guard standardLayout && standardInstalled else { return false }
    if app.quickMode { app.expandQuickNote() }
    app.leaveReadingFocus()
    // Planning is an auxiliary tab; do not end editing the current note.
    let id = section.rawValue
    // Explicit navigation to an intentionally detached panel activates that
    // existing window; only its redock action may take the live content back.
    if detachedDockTabs.contains(id), let window = detachedWindow(id) {
      if id == "today" { app.dateBoardController?.presentDayPlan(day: day) }
      else if id == "board" { app.dateBoardController?.reloadLibrary() }
      else if id == "reminders" { app.remindersController?.refresh(app.activeReminders()) }
      if window.isMiniaturized { window.deminiaturize(nil) }
      if !windowTabs.showMemberFromWidget(window) { window.makeKeyAndOrderFront(nil) }
      return true
    }
    if !dock.tabs.isEmpty && !dock.tabs.contains(id) { return openAuxiliaryIndependently(id, day: day) }
    if !dock.tabs.contains(id) { dock.tabs.append(id) }
    dock.active = id
    auxiliaryOverlayRequested = true
    _ = ensurePlanningWorkspace()
    standardPlanningContent = true
    app.defaults.set(section.rawValue, forKey: "standardPlanningSection")
    standardFocus = false; standardOverlay = .none
    standardPlanning?.show(section, day: day)
    standardPlanning?.setActive(true)
    persistDock()
    if section == .board { app.dateBoardController?.reloadLibrary() }
    if section == .reminders { app.remindersController?.refresh(app.activeReminders()) }
    app.showWindow()
    layout()
    return true
  }

  private func ensurePlanningWorkspace() -> NativePlanningWorkspace {
    if let standardPlanning { return standardPlanning }
    let planning = NativePlanningWorkspace(app: app)
    planning.identifier = NSUserInterfaceItemIdentifier("standardPlanningWorkspace")
    planning.translatesAutoresizingMaskIntoConstraints = true
    planning.autoresizingMask = []
    planning.onLayoutChange = { [weak self] in self?.layout() }
    host.addSubview(planning); standardPlanning = planning
    return planning
  }
  private func installFullPlanningChrome() {
    guard !fullPlanningChromeInstalled else { return }
    fullPlanningChromeInstalled = true
    fullPlanningShell.wantsLayer = true; fullPlanningShell.layer?.cornerRadius = Self.dockRadius
    fullPlanningShell.layer?.masksToBounds = true
    fullPlanningShell.identifier = NSUserInterfaceItemIdentifier("fullPlanningWorkspace")
    fullPlanningShell.translatesAutoresizingMaskIntoConstraints = true; fullPlanningShell.isHidden = true
    fullPlanningBody.identifier = NSUserInterfaceItemIdentifier("fullPlanningBody")
    fullPlanningBody.translatesAutoresizingMaskIntoConstraints = false
    fullPlanningTitle.font = .systemFont(ofSize: 15, weight: .semibold)
    fullPlanningTitle.identifier = NSUserInterfaceItemIdentifier("fullPlanningTitle")
    fullPlanningTitle.lineBreakMode = .byTruncatingTail
    fullPlanningMenu.target = self; fullPlanningMenu.action = #selector(showFullPlanningMenu(_:))
    fullPlanningMenu.identifier = NSUserInterfaceItemIdentifier("fullPlanningMenu")
    fullGraphReturn.role = .plain; fullGraphReturn.imagePosition = .imageLeading
    fullGraphReturn.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
    fullGraphReturn.target = self; fullGraphReturn.action = #selector(returnFromFullGraph)
    fullGraphReturn.setAccessibilityIdentifier("fullGraphReturnToNote")
    fullGraphReturn.setAccessibilityLabel("Вернуться к заметке")
    fullGraphReturn.isHidden = true
    let header = NSStackView(views: [fullGraphReturn, fullPlanningTitle, NSView(), fullPlanningMenu])
    header.orientation = .horizontal; header.spacing = 8; header.alignment = .centerY
    header.edgeInsets = NSEdgeInsets(top: 0, left: ModernSpacing.panelInset, bottom: 0, right: ModernSpacing.panelInset)
    header.translatesAutoresizingMaskIntoConstraints = false
    fullPlanningShell.addSubview(header); fullPlanningShell.addSubview(fullPlanningBody); host.addSubview(fullPlanningShell)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: fullPlanningShell.topAnchor), header.leadingAnchor.constraint(equalTo: fullPlanningShell.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: fullPlanningShell.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 42),
      fullPlanningBody.topAnchor.constraint(equalTo: header.bottomAnchor), fullPlanningBody.leadingAnchor.constraint(equalTo: fullPlanningShell.leadingAnchor),
      fullPlanningBody.trailingAnchor.constraint(equalTo: fullPlanningShell.trailingAnchor), fullPlanningBody.bottomAnchor.constraint(equalTo: fullPlanningShell.bottomAnchor),
    ])
  }
  /// Explicit Home/menu navigation to a full-size planning surface. No new
  /// model, no alteration of the saved notes/dock arrangement, and no note save.
  @discardableResult
  func showFullPlanning(_ section: NativePlanningWorkspace.Section, day: String? = nil) -> Bool {
    guard standardInstalled, section == .board || section == .today else { return false }
    revealWorkAreaIfNeeded()
    if app.quickMode { app.expandQuickNote() }
    guard !app.quickMode else { return false }
    app.leaveReadingFocus()
    if app.window.attachedSheet != nil { return false }
    if fullGraphController != nil { leaveFullPlanning() }
    cancelPanelTransition(); clearDockPreview(); cancelJoin()
    rememberFullWorkspaceReturn()
    // Explicit opening from Home or a returning window reclaims the original
    // board. A widget-only route never calls this method.
    if section == .board, boardOutForWidget, let window = app.dateBoardController?.window, window.attachedSheet == nil { window.close() }
    if section == .board, embedded["board"] == nil, !boardOutForWidget { _ = embed("board") }
    if let existing = detachedWindow(section.rawValue), existing.attachedSheet == nil { forgetDetachedPanel(section.rawValue) }
    installFullPlanningChrome()
    let planning = ensurePlanningWorkspace()
    planning.setActive(false)
    fullPlanningSection = section
    standardPlanningContent = true
    fullPlanningTitle.stringValue = section == .board ? "Полотно дат" : "План на день"
    fullGraphReturn.isHidden = true; fullPlanningMenu.isHidden = false
    fullPlanningMenu.setAccessibilityLabel("Действия планирования")
    planning.show(section, day: day)
    if section == .board { app.dateBoardController?.reloadLibrary() }
    layout()
    app.showWindow()
    return true
  }
  private func rememberFullWorkspaceReturn() {
    guard !fullWorkspaceActive else { return }
    var views: [NSView] = [main, sidebar, toolsPanel, auxiliaryShell, libraryDivider, auxiliaryDivider, rail, bottomMapShell, bottomMapDivider]
    views.append(contentsOf: embedded.values.map { $0 as NSView })
    if let navigation = standardNavigation, navigation.superview === host { views.append(navigation) }
    prePlanningVisibleViews = views.filter { $0.superview === host && !$0.isHidden }
    let responder = app.window.firstResponder
    // AppKit field editors are reused; retain the actual control rather
    // than an editor that may be reassigned to the utility or Home.
    if let field = [app.titleField, app.searchField, app.noteFindField].first(where: { $0.currentEditor() === responder }) {
      planningReturnResponder = field
    } else { planningReturnResponder = responder }
    prePlanningVisibleViews.forEach { $0.isHidden = true }
    app.window.makeFirstResponder(nil)
  }
  @discardableResult func showFullGraph(_ controller: ConnectionsMapController) -> Bool {
    guard standardInstalled, app.window.attachedSheet == nil, controller.canMountInWorkspace else { return false }
    revealWorkAreaIfNeeded()
    if app.quickMode { app.expandQuickNote() }
    guard !app.quickMode else { return false }
    app.leaveReadingFocus()
    guard app.window.attachedSheet == nil else { return false }
    if fullPlanningSection != nil { leaveFullPlanning() }
    cancelPanelTransition(); clearDockPreview(); cancelJoin()
    rememberFullWorkspaceReturn()
    installFullPlanningChrome()
    guard controller.mountInWorkspace(owner: app.window, target: fullPlanningBody) else {
      prePlanningVisibleViews.forEach { $0.isHidden = false }; prePlanningVisibleViews.removeAll()
      layout()
      if let responder = planningReturnResponder { app.window.makeFirstResponder(responder) }
      planningReturnResponder = nil
      return false
    }
    fullGraphController = controller
    controller.onDetach = { [weak self] in self?.detachFullPlanning() }
    fullPlanningMenu.isHidden = true; fullGraphReturn.isHidden = !bottomMapRequested
    standardPlanning?.setActive(false); standardPlanningContent = false
    fullPlanningTitle.stringValue = "Граф связей"
    fullPlanningMenu.setAccessibilityLabel("Действия графа связей")
    layout()
    app.showWindow(); app.window.makeFirstResponder(controller.canvas)
    return true
  }
  func leaveFullPlanning() {
    guard fullWorkspaceActive else { return }
    if let graph = fullGraphController {
      graph.onDetach = nil
      _ = graph.restoreStandalone(cancelPicker: true)
      fullGraphController = nil
      bottomMapView?.reloadIfNeeded()
    }
    fullPlanningSection = nil
    fullPlanningShell.isHidden = true
    standardPlanning?.setActive(false); standardPlanningContent = false
    prePlanningVisibleViews.forEach { $0.isHidden = false }; prePlanningVisibleViews.removeAll()
    if let planning = standardPlanning, planning.superview === fullPlanningBody { planning.isHidden = true }
    embedded["board"]?.isHidden = true
    if !standardLayout { restoreFloatingDockContents() }
    layout()
    if let responder = planningReturnResponder { app.window.makeFirstResponder(responder) }
    planningReturnResponder = nil
  }
  private func layoutFullPlanning() {
    guard fullWorkspaceActive else { return }
    let gap = Self.dockInset
    fullPlanningShell.frame = host.bounds.insetBy(dx: gap, dy: gap)
    fullPlanningShell.layer?.backgroundColor = ModernPalette.surface.cgColor
    fullPlanningShell.layer?.borderColor = ModernPalette.line.cgColor
    fullPlanningShell.layer?.borderWidth = 0.5
    fullPlanningTitle.textColor = ModernPalette.text
    for view in [main, sidebar, toolsPanel, auxiliaryShell, libraryDivider, auxiliaryDivider, rail, bottomMapShell, bottomMapDivider] as [NSView] { view.isHidden = true }
    if let nav = standardNavigation, nav.superview === host { nav.isHidden = true }
    for (id, panel) in embedded where id != fullPlanningSection?.rawValue { panel.isHidden = true }
    setTitlebarGearVisible(false); setTitlebarLibraryVisible(false)
    app.sideHandle.isHidden = true
    fullPlanningShell.isHidden = false; host.addSubview(fullPlanningShell, positioned: .above, relativeTo: nil)
    fullPlanningShell.layoutSubtreeIfNeeded()
    if let graph = fullGraphController, graph.isHostedInWorkspace {
      standardPlanning?.isHidden = true
      mountDockView(graph.content, in: fullPlanningBody); graph.content.isHidden = false
      graph.refreshHostedLayout()
      return
    }
    guard let section = fullPlanningSection, let planning = standardPlanning else { return }
    mountDockView(planning, in: fullPlanningBody); planning.setActive(true); planning.isHidden = false
    if section == .today {
      planning.refreshDayPlanHost()
    } else {
      let controller = hostedController("board")
      let external = boardOutForWidget || (embedded["board"] == nil && (controller?.window?.isVisible == true || controller?.window?.isMiniaturized == true || controller?.window?.attachedSheet != nil))
      if !external, let panel = embed("board") {
        planning.setExternalPanel(nil)
        app.dateBoardController?.setHostedInWorkspace(true)
        mountDockContent(panel, in: fullPlanningBody); panel.isHidden = false
        fullPlanningBody.addSubview(panel, positioned: .above, relativeTo: planning)
        fullPlanningBody.layoutSubtreeIfNeeded()
        if panel.body.bounds.size != lastBoardHostSize { lastBoardHostSize = panel.body.bounds.size; app.dateBoardController?.refreshHostedLayout() }
      } else {
        embedded["board"]?.isHidden = true; planning.setExternalPanel("board")
      }
    }
    host.layoutSubtreeIfNeeded()
  }
  @objc private func showFullPlanningMenu(_ sender: NSButton) {
    let menu = NSMenu(title: fullGraphController == nil ? "Действия планирования" : "Действия графа связей")
    let item = NSMenuItem(title: "Вынести в отдельное окно", action: #selector(detachFullPlanning), keyEquivalent: "")
    item.target = self; menu.addItem(item)
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc func detachFullPlanning() {
    guard app.window.attachedSheet == nil else { return }
    if let graph = fullGraphController {
      guard graph.restoreStandalone(), let window = graph.window else { return }
      installRedockAccessory(window, action: #selector(returnGraphToWorkspace(_:)))
      if let accessory = window.titlebarAccessoryViewControllers.first(where: { $0.view.identifier?.rawValue == "redockWorkspacePanel" }), let button = accessory.view as? NSButton {
        button.setAccessibilityLabel("Вернуть в основное окно"); button.toolTip = "Вернуть в основное окно"
      }
      app.showHome()
      graph.present(owner: app.window)
      return
    }
    guard let section = fullPlanningSection else { return }
    if section == .today {
      guard let controller = app.dateBoardController?.sharedDayPlanController(), controller.restoreStandalone(), let window = controller.window else { return }
      installStandalonePlanningReturn(.today, window: window)
      app.showHome()
      app.dateBoardController?.presentDayPlan(day: nil)
    } else {
      guard let window = app.dateBoardController?.window else { return }
      if !boardOutForWidget, embedded["board"] != nil { openIndependentPanel("board") }
      guard boardOutForWidget || embedded["board"] == nil else { return }
      installStandalonePlanningReturn(.board, window: window)
      app.showHome(); window.makeKeyAndOrderFront(nil)
    }
  }
  /// Widget routes may ask for a titlebar return action, but never activate or
  /// open the main window on their own. Re-evaluate only an already-open page.
  func installStandalonePlanningReturn(_ section: NativePlanningWorkspace.Section, window: NSWindow) {
    installRedockAccessory(window, action: section == .today ? #selector(returnDayPlanToWorkspace(_:)) : #selector(returnToWorkspace(_:)))
    if let accessory = window.titlebarAccessoryViewControllers.first(where: { $0.view.identifier?.rawValue == "redockWorkspacePanel" }), let button = accessory.view as? NSButton {
      button.setAccessibilityLabel("Вернуть в основное окно"); button.toolTip = "Вернуть в основное окно"
    }
  }
  @objc private func returnGraphToWorkspace(_ sender: NSButton) {
    guard sender.window?.attachedSheet == nil else { return }
    app.showNoteMap()
  }
  func refreshExternalPlanningPage() { if fullPlanningSection != nil && !isHomeVisible { layout() } }
  private var pendingUtilitySheetObserver: NSObjectProtocol?
  /// Don't steal a live editing sheet. Last requested utility opens in its
  /// independent window when the existing sheet safely ends, without revealing main.
  func deferUtilityWidgetUntilSheetEnds(_ action: @escaping () -> Void) {
    if let observer = pendingUtilitySheetObserver { NotificationCenter.default.removeObserver(observer) }
    pendingUtilitySheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification,
      object: app.window, queue: .main) { [weak self] _ in
        guard let self else { return }
        if let observer = self.pendingUtilitySheetObserver { NotificationCenter.default.removeObserver(observer); self.pendingUtilitySheetObserver = nil }
        DispatchQueue.main.async(execute: action)
      }
  }
  private func persistDock() {
    guard standardLayout, !app.quickMode, !restoringDockSnapshot else { return }
    dock.libraryVisible = standardShowList
    var external: [String: WorkspacePanelFrame] = [:]
    for id in detachedDockTabs {
      guard let window = detachedWindow(id) else { continue }
      let frame = window.frame
      external[id] = .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }
    dock.detached = external
    if let data = try? JSONEncoder().encode(dock) { app.defaults.set(data, forKey: "dockedWorkspaceLayoutV2") }
  }
  private func restoreDockTabs() {
    // A graph tab is allowed only after an explicit map opening in this
    // session; saved layouts must not automatically open a graph at startup.
    let allowed = ["reminders", "info", "folders"] + (bottomMapRequested ? ["noteMap"] : [])
    // Older named note layouts may contain full planning windows. Keep their
    // separately autosaved window frames, but don't reopen planning on Notes startup.
    let desired = (dock.detached ?? [:]).filter { allowed.contains($0.key) }
    dock.tabs = dock.tabs.filter { allowed.contains($0) && desired[$0] == nil }
    reconcileDetachedPanels(desired)
    if let id = dock.active, dock.tabs.contains(id) { activateDockTab(id) }
    else if let id = dock.tabs.first { activateDockTab(id) }
    else { dock.active = nil; standardPlanningContent = false; standardInspector = false }
  }
  private func activateDockTab(_ id: String) {
    beginPanelTransition(); defer { endPanelTransition() }
    if id == "today" || id == "board", let section = NativePlanningWorkspace.Section(rawValue: id) { _ = showFullPlanning(section); return }
    if !dock.tabs.isEmpty && !dock.tabs.contains(id) { _ = openAuxiliaryIndependently(id); return }
    standardFocus = false; auxiliaryOverlayRequested = true
    if id == "noteMap" {
      guard bottomMapRequested, bottomMapView != nil else { closeDockTab(id); return }
      dock.active = id; standardPlanningContent = false
      standardPlanning?.setActive(false)
      persistDock(); layout(); refreshControls()
      return
    }
    if id == "info" || id == "folders" {
      if detachedDockTabs.contains(id) {
        let window = id == "info" ? info?.window : detachedFolderWindow
        window?.makeKeyAndOrderFront(nil); return
      }
      if !dock.tabs.contains(id) { dock.tabs.append(id) }
      dock.active = id; standardPlanningContent = false
      standardPlanning?.setActive(false)
      if id == "info" { showTool("info", visible: true) }
      persistDock(); layout(); refreshControls()
    } else if let section = NativePlanningWorkspace.Section(rawValue: id) { _ = showStandardPlanning(section) }
  }
  @discardableResult
  private func openAuxiliaryIndependently(_ id: String, day: String? = nil) -> Bool {
    if let existing = detachedWindow(id), detachedDockTabs.contains(id) {
      if existing.isMiniaturized { existing.deminiaturize(nil) }
      existing.makeKeyAndOrderFront(nil); return true
    }
    switch id {
    case "info": showTool("info", visible: true); detachOutline(); return detachedDockTabs.contains(id)
    case "folders": detachFolderTree(); return detachedDockTabs.contains(id)
    case "today":
      if app.dateBoardController == nil { app.dateBoardController = DateBoardController(app: app) }
      guard let controller = app.dateBoardController?.sharedDayPlanController(), controller.restoreStandalone(), let window = controller.window else { return false }
      installRedockAccessory(window, action: #selector(returnDayPlanToWorkspace(_:)))
      trackDetachedPanel(id, window: window); app.dateBoardController?.presentDayPlan(day: day); persistDock(); return true
    case "board", "reminders":
      guard let window = hostedController(id)?.window, window.attachedSheet == nil else { return false }
      if id == "board" && boardOutForWidget { window.makeKeyAndOrderFront(nil); return true }
      if embedded[id] != nil { openIndependentPanel(id); guard embedded[id] == nil else { return false } }
      else {
        installRedockAccessory(window, action: #selector(returnToWorkspace(_:)))
        if id == "board" { app.dateBoardController?.setHostedInWorkspace(false); app.dateBoardController?.reloadLibrary() }
        else { app.remindersController?.setHostedInWorkspace(false); app.remindersController?.refresh(app.activeReminders()) }
        window.makeKeyAndOrderFront(nil)
      }
      trackDetachedPanel(id, window: window); persistDock(); return true
    default: return false
    }
  }
  private func closeDockTab(_ id: String) {
    beginPanelTransition(); defer { endPanelTransition() }
    if id == "noteMap" {
      bottomMapRequested = false; bottomMapExplicitlyCollapsed = false
      bottomMapView?.isHidden = true
    }
    dock.tabs.removeAll { $0 == id }
    if dock.active == id {
      dock.active = dock.tabs.first
      if let next = dock.active { activateDockTab(next); return }
    }
    persistDock(); layout(); refreshControls()
  }
  private func dockTitle(_ id: String) -> String {
    switch id { case "today": return "План дня"; case "board": return "Даты"; case "reminders": return "Напоминания"; case "folders": return "Папки"; case "noteMap": return "Карта"; default: return "Оглавление" }
  }
  private func installDockChrome() {
    transitionAccessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.refreshTransitionAccessibility() }
    auxiliaryShell.wantsLayer = true; auxiliaryShell.layer?.cornerRadius = Self.dockRadius
    auxiliaryShell.layer?.masksToBounds = true; auxiliaryShell.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelSurface")
    auxiliaryShell.translatesAutoresizingMaskIntoConstraints = true; auxiliaryShell.isHidden = true
    auxiliaryDrag.translatesAutoresizingMaskIntoConstraints = false
    auxiliaryDrag.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelHeader")
    auxiliaryDrag.setAccessibilityLabel("Заголовок панели")
    auxiliaryDrag.wantsLayer = true
    auxiliaryBody.translatesAutoresizingMaskIntoConstraints = false
    auxiliaryBody.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelBody")
    auxiliaryBar.orientation = .horizontal; auxiliaryBar.spacing = ModernSpacing.controlGap; auxiliaryBar.alignment = .centerY
    auxiliaryBar.translatesAutoresizingMaskIntoConstraints = false
    dockTitleLabel.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelTitle")
    dockTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    dockTitleLabel.lineBreakMode = .byTruncatingTail
    dockTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    // One header owns the complete title/tab/actions row. Its unoccupied area
    // is the draggable hit region; no second decorative strip or overlay.
    auxiliaryDrag.addSubview(auxiliaryBar)
    auxiliaryShell.addSubview(auxiliaryDrag); auxiliaryShell.addSubview(auxiliaryBody)
    host.addSubview(auxiliaryShell)
    NSLayoutConstraint.activate([
      auxiliaryDrag.leadingAnchor.constraint(equalTo: auxiliaryShell.leadingAnchor),
      auxiliaryDrag.trailingAnchor.constraint(equalTo: auxiliaryShell.trailingAnchor),
      auxiliaryDrag.topAnchor.constraint(equalTo: auxiliaryShell.topAnchor),
      auxiliaryDrag.heightAnchor.constraint(equalToConstant: Self.dockHeaderHeight),
      auxiliaryBar.leadingAnchor.constraint(equalTo: auxiliaryDrag.leadingAnchor, constant: 12),
      auxiliaryBar.trailingAnchor.constraint(equalTo: auxiliaryDrag.trailingAnchor, constant: -ModernSpacing.md),
      auxiliaryBar.centerYAnchor.constraint(equalTo: auxiliaryDrag.centerYAnchor),
      auxiliaryBar.heightAnchor.constraint(equalToConstant: 30),
      auxiliaryBody.leadingAnchor.constraint(equalTo: auxiliaryShell.leadingAnchor),
      auxiliaryBody.trailingAnchor.constraint(equalTo: auxiliaryShell.trailingAnchor),
      auxiliaryBody.topAnchor.constraint(equalTo: auxiliaryDrag.bottomAnchor),
      auxiliaryBody.bottomAnchor.constraint(equalTo: auxiliaryShell.bottomAnchor),
    ])
    for view in [libraryDivider, auxiliaryDivider] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = true; view.isHidden = true; host.addSubview(view)
    }
    libraryDivider.softLibraryEdge = true; auxiliaryDivider.softLibraryEdge = true
    libraryDivider.setAccessibilityElement(true); libraryDivider.setAccessibilityRole(.splitter)
    libraryDivider.setAccessibilityLabel("Ширина библиотеки")
    auxiliaryDivider.setAccessibilityElement(true); auxiliaryDivider.setAccessibilityRole(.splitter)
    auxiliaryDivider.setAccessibilityLabel("Размер панели")
    libraryDivider.onDrag = { [weak self] delta in
      guard let self, !self.locked else { return }
      self.dock.libraryWidth = min(380, max(210, self.dock.libraryWidth + delta)); self.layout()
    }
    libraryDivider.onFinish = { [weak self] in self?.persistDock() }
    auxiliaryDivider.onDrag = { [weak self] delta in
      guard let self, !self.locked else { return }
      if self.dock.edge == "bottom" { self.dock.bottomHeight = min(620, max(240, self.dock.bottomHeight + delta)) }
      else { self.dock.sideWidth = min(650, max(300, self.dock.sideWidth + (self.dock.edge == "left" ? delta : -delta))) }
      self.layout()
    }
    auxiliaryDivider.onFinish = { [weak self] in self?.persistDock() }
    auxiliaryDrag.onDragLocation = { [weak self] point in self?.updateDockPreview(atWindowPoint: point) }
    auxiliaryDrag.onFinish = { [weak self] in self?.finishDockPreview(apply: true) }
  }
  /// Called by the actual header drag gesture and by synthetic native UI tests.
  func updateDockPreview(atWindowPoint point: NSPoint) {
    guard standardLayout, !locked, !app.quickMode, !isHomeVisible else { clearDockPreview(); return }
    let local = host.convert(point, from: nil), w = host.bounds.width, h = host.bounds.height
    guard host.bounds.contains(local) else { clearDockPreview(); return }
    let layout = dockGeometry(width: w, height: h)
    let left = layout.content.minX
    let available = layout.content.width
    let edge: String? = local.y < h * 0.22 ? "bottom" : local.x < left + available * 0.25 ? "left" : local.x > w * 0.75 ? "right" : nil
    guard let edge else { clearDockPreview(); return }
    let changed = pendingDockEdge != edge || dockGuide == nil
    pendingDockEdge = edge
    let area = auxiliaryArea(in: layout.content, edge: edge)
    let guide = dockGuide ?? WorkspaceTransitionDecoration(frame: area)
    if guide.superview == nil { host.addSubview(guide, positioned: .above, relativeTo: nil) }
    guide.frame = area; dockGuide = guide
    styleDockPreview()
    if changed {
      cancelPanelTransition()
      guide.layer?.removeAnimation(forKey: previewAnimationKey)
      if !reduceMotion && !reduceTransparency { fade(layer: guide.layer, from: 0.35, to: 1, duration: 0.15, key: previewAnimationKey) }
    }
  }
  func finishDockPreview(apply: Bool) {
    beginPanelTransition(); defer { endPanelTransition() }
    let edge = pendingDockEdge
    clearDockPreview()
    if apply, !locked, let edge { dock.edge = edge; persistDock(); layout() }
  }
  private func clearDockPreview() {
    pendingDockEdge = nil; dockGuide?.layer?.removeAllAnimations(); dockGuide?.removeFromSuperview(); dockGuide = nil
  }
  private func styleDockPreview() {
    guard let guide = dockGuide else { return }
    guide.layer?.backgroundColor = reduceTransparency ? NSColor.clear.cgColor : ModernPalette.accent.withAlphaComponent(0.13).cgColor
    guide.layer?.borderColor = ModernPalette.accent.cgColor
    guide.layer?.borderWidth = reduceTransparency ? 3 : 2
    guide.layer?.cornerRadius = Self.dockRadius
  }
  private func refreshTransitionAccessibility() {
    cancelPanelTransition(); dockGuide?.layer?.removeAllAnimations(); styleDockPreview()
    libraryDivider.needsDisplay = true
  }
  private func chromeState() -> WorkspaceChromeState {
    .init(library: sidebar.isHidden ? nil : sidebar.convert(sidebar.bounds, to: host),
      auxiliary: auxiliaryShell.isHidden ? nil : auxiliaryShell.frame,
      tab: dock.active, edge: dock.edge)
  }
  private func beginPanelTransition() {
    transitionDepth += 1
    guard transitionDepth == 1 else { return }
    guard standardInstalled, standardLayout, !app.quickMode, !isHomeVisible, !restoringDockSnapshot, !reduceMotion,
      app.window.isVisible, !app.window.isMiniaturized else { transitionStart = nil; return }
    transitionStart = chromeState()
  }
  private func endPanelTransition() {
    transitionDepth = max(0, transitionDepth - 1)
    guard transitionDepth == 0, let before = transitionStart else { return }
    transitionStart = nil
    guard standardLayout, !app.quickMode, !restoringDockSnapshot, !reduceMotion else { cancelPanelTransition(); return }
    let after = chromeState()
    guard before != after else { return }
    cancelPanelTransition()
    // Layout, focus, selection, and responders are already in their final native
    // state. Only the library's presentation opacity and a border decoration may fade.
    if before.library == nil, after.library != nil, !reduceTransparency {
      fade(layer: sidebar.layer, from: 0.76, to: 1, duration: 0.18, key: transitionAnimationKey)
    }
    let affected: NSRect?
    if before.library != after.library {
      affected = after.library ?? before.library
    } else if before.tab != after.tab || before.edge != after.edge || before.auxiliary != after.auxiliary {
      affected = after.auxiliary ?? before.auxiliary
    } else { affected = nil }
    guard let frame = affected else { return }
    decorateWorkspaceChrome(frame, color: ModernPalette.line, radius: Self.dockRadius)
  }
  private func confirmHomeReturn() {
    guard !reduceMotion, !app.quickMode, app.window.isVisible, !app.window.isMiniaturized else { return }
    // The returned workspace already has its original live views and geometry.
    // A restrained header/panel boundary confirms the route while the document,
    // caret and responder chain remain untouched and immediately usable.
    let frame: NSRect
    let radius: CGFloat
    if !sidebar.isHidden { frame = sidebar.convert(sidebar.bounds, to: host); radius = Self.dockRadius }
    else if !auxiliaryShell.isHidden { frame = auxiliaryDrag.convert(auxiliaryDrag.bounds, to: host); radius = 8 }
    else if !main.header.isHidden { frame = main.header.convert(main.header.bounds, to: host); radius = 8 }
    else { return }
    let color = reduceTransparency ? ModernPalette.line : ModernPalette.line.blended(withFraction: 0.30, of: ModernPalette.accent) ?? ModernPalette.line
    decorateWorkspaceChrome(frame, color: color, radius: radius)
  }
  private func decorateWorkspaceChrome(_ frame: NSRect, color: NSColor, radius: CGFloat) {
    guard !reduceMotion, frame.width > 2, frame.height > 2 else { return }
    // No bitmap snapshot, text animation, or new live editor tree. One transient
    // noninteractive boundary is shared by panel and Home transitions.
    transitionDecoration?.layer?.removeAllAnimations(); transitionDecoration?.removeFromSuperview()
    transitionGeneration &+= 1
    let decoration = WorkspaceTransitionDecoration(frame: frame.insetBy(dx: 1, dy: 1))
    decoration.layer?.borderColor = color.cgColor
    decoration.layer?.borderWidth = reduceTransparency ? 2 : 1.5
    decoration.layer?.cornerRadius = radius
    decoration.layer?.backgroundColor = NSColor.clear.cgColor
    transitionDecoration = decoration
    host.addSubview(decoration, positioned: .above, relativeTo: nil)
    let token = transitionGeneration
    let duration = 0.18
    // With Reduce Transparency, retain an opaque border; no alpha material or
    // dimmed live content. The border is removed after the same brief feedback.
    if !reduceTransparency { fade(layer: decoration.layer, from: 1, to: 0, duration: duration, key: transitionAnimationKey, finalOpacity: 0) }
    DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak decoration] in
      guard let self, self.transitionGeneration == token else { return }
      decoration?.removeFromSuperview(); self.transitionDecoration = nil
    }
  }
  private func fade(layer: CALayer?, from: Float, to: Float, duration: CFTimeInterval, key: String, finalOpacity: Float = 1) {
    guard let layer else { return }
    CATransaction.begin(); CATransaction.setDisableActions(true); layer.opacity = finalOpacity; CATransaction.commit()
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = from; animation.toValue = to; animation.duration = duration
    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
    layer.add(animation, forKey: key)
  }
  private func cancelPanelTransition() {
    transitionGeneration &+= 1
    sidebar.layer?.removeAnimation(forKey: transitionAnimationKey)
    transitionDecoration?.layer?.removeAllAnimations(); transitionDecoration?.removeFromSuperview(); transitionDecoration = nil
  }
  private var renderedDockBar = ""
  private func rebuildDockBar() {
    let key = dock.tabs.joined(separator: ",")
    if key == renderedDockBar {
      for case let tab as ModernButton in auxiliaryBar.arrangedSubviews {
        guard let id = tab.identifier?.rawValue, dock.tabs.contains(id) else { continue }
        tab.state = id == dock.active ? .on : .off
      }
      return
    }
    renderedDockBar = key
    auxiliaryBar.arrangedSubviews.forEach { auxiliaryBar.removeArrangedSubview($0); $0.removeFromSuperview() }
    if dock.tabs.count == 1, let id = dock.tabs.first {
      dockTitleLabel.stringValue = dockLongTitle(id)
      dockTitleLabel.setAccessibilityLabel(dockTitleLabel.stringValue)
      auxiliaryBar.addArrangedSubview(dockTitleLabel)
    } else {
      for id in dock.tabs {
        let tab = ModernButton(title: dockTitle(id), target: self, action: #selector(selectDockTab(_:)))
        tab.role = .plain; tab.showsSelection = true; tab.state = id == dock.active ? .on : .off
        tab.identifier = NSUserInterfaceItemIdentifier(id); tab.font = .systemFont(ofSize: 11)
        tab.setAccessibilityLabel(dockLongTitle(id)); tab.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        auxiliaryBar.addArrangedSubview(tab)
      }
    }
    let dragSpace = NSView(); dragSpace.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelDragHandle")
    dragSpace.widthAnchor.constraint(greaterThanOrEqualToConstant: 6).isActive = true; auxiliaryBar.addArrangedSubview(dragSpace)
    let menu = ModernButton.menuTrigger("Размещение панели", target: self, action: #selector(showDockMenu(_:)))
    menu.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelMenu")
    menu.setContentCompressionResistancePriority(.required, for: .horizontal)
    auxiliaryBar.addArrangedSubview(menu)
    let close = ModernButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Скрыть панель")!, target: self, action: #selector(closeActiveDockTab))
    close.role = .plain; close.identifier = NSUserInterfaceItemIdentifier("auxiliaryPanelClose")
    close.widthAnchor.constraint(equalToConstant: 28).isActive = true; close.heightAnchor.constraint(equalToConstant: 28).isActive = true
    auxiliaryBar.addArrangedSubview(close)
    auxiliaryDrag.layer?.backgroundColor = ModernPalette.surface.cgColor
  }
  private func dockLongTitle(_ id: String) -> String {
    switch id {
    case "today": return "План на день"
    case "board": return "Полотно дат"
    case "reminders": return "Напоминания"
    case "folders": return "Дерево папок"
    case "noteMap": return "Карта заметки"
    default: return "Оглавление"
    }
  }
  @objc private func selectDockTab(_ sender: NSButton) { if let id = sender.identifier?.rawValue { activateDockTab(id) } }
  @objc private func closeActiveDockTab() { if let id = dock.active { closeDockTab(id) } }
  @objc private func showDockMenu(_ sender: NSButton) {
    let menu = NSMenu(title: "Размещение панели")
    for (id, label) in [("left", "Закрепить слева"), ("right", "Закрепить справа"), ("bottom", "Закрепить снизу")] {
      let item = NSMenuItem(title: label, action: #selector(selectDockEdge(_:)), keyEquivalent: ""); item.target = self; item.representedObject = id; item.state = dock.edge == id ? .on : .off; menu.addItem(item)
    }
    if dock.tabs.count > 1 {
      let choose = NSMenuItem(title: "Переключить вкладку", action: nil, keyEquivalent: "")
      let tabs = NSMenu(title: "Вкладки")
      for id in dock.tabs {
        let item = NSMenuItem(title: dockLongTitle(id), action: #selector(selectDockTabFromMenu(_:)), keyEquivalent: "")
        item.target = self; item.representedObject = id; item.state = id == dock.active ? .on : .off; tabs.addItem(item)
      }
      choose.submenu = tabs; menu.addItem(choose)
    }
    let addable = (["reminders", "info", "folders"] + (bottomMapRequested ? ["noteMap"] : [])).filter { !dock.tabs.contains($0) }
    if !addable.isEmpty {
      menu.addItem(.separator())
      let groupItem = NSMenuItem(title: "Добавить вкладку…", action: nil, keyEquivalent: "")
      let groupMenu = NSMenu(title: "Добавить вкладку")
      for id in addable {
        let item = NSMenuItem(title: dockLongTitle(id), action: #selector(addDockTabFromMenu(_:)), keyEquivalent: "")
        item.target = self; item.representedObject = id; groupMenu.addItem(item)
      }
      groupItem.submenu = groupMenu; menu.addItem(groupItem)
    }
    if dock.active != nil {
      menu.addItem(.separator())
      if dock.active == "noteMap" {
        let item = NSMenuItem(title: "Вернуть карту под заметку", action: #selector(returnBottomMapBelowFromDock), keyEquivalent: "")
        item.target = self; menu.addItem(item)
      } else {
        let item = NSMenuItem(title: "Отделить в окно", action: #selector(detachActiveDockTab), keyEquivalent: "")
        item.target = self; menu.addItem(item)
      }
    }
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc private func selectDockTabFromMenu(_ sender: NSMenuItem) {
    if let id = sender.representedObject as? String { activateDockTab(id) }
  }
  @objc private func addDockTabFromMenu(_ sender: NSMenuItem) {
    if let id = sender.representedObject as? String { addDockTab(id) }
  }
  /// Explicit grouping, also used by the titlebar redock accessory. Ordinary
  /// View/Plan commands never append a new panel to an occupied dock.
  func addDockTab(_ id: String) {
    if id == "today" || id == "board", let section = NativePlanningWorkspace.Section(rawValue: id) { _ = showFullPlanning(section); return }
    guard standardLayout, ["reminders", "info", "folders", "noteMap"].contains(id) else { return }
    if id == "noteMap" {
      guard bottomMapRequested, bottomMapView != nil else { return }
      if !dock.tabs.contains(id) { dock.tabs.append(id) }
      activateDockTab(id); return
    }
    revealWorkAreaIfNeeded()
    if detachedDockTabs.contains(id) {
      guard detachedWindow(id)?.attachedSheet == nil else { return }
      if id == "info" || id == "folders" { restoreDetachedPanel(id, reopen: false) }
      else if id == "today" { detachedWindow(id)?.orderOut(nil); forgetDetachedPanel(id) }
      else {
        guard embed(id) != nil else { return }; forgetDetachedPanel(id)
      }
    } else if (id == "board" || id == "reminders"), embedded[id] == nil, hostedController(id)?.window?.isVisible == true {
      guard !(id == "board" && boardOutForWidget), embed(id) != nil else { return }
    }
    if !dock.tabs.contains(id) { dock.tabs.append(id) }
    activateDockTab(id)
  }
  @objc private func selectDockEdge(_ sender: NSMenuItem) {
    beginPanelTransition(); defer { endPanelTransition() }
    guard !locked, let id = sender.representedObject as? String else { return }
    dock.edge = id; persistDock(); layout()
  }
  private func installRedockAccessory(_ window: NSWindow, action: Selector) {
    guard !window.titlebarAccessoryViewControllers.contains(where: { $0.view.identifier?.rawValue == "redockWorkspacePanel" }) else { return }
    let accessory = NSTitlebarAccessoryViewController(); accessory.layoutAttribute = .right
    let button = NSButton(image: NSImage(systemSymbolName: "arrow.down.right.and.arrow.up.left", accessibilityDescription: "Вернуть в основное окно")!, target: self, action: action)
    button.identifier = NSUserInterfaceItemIdentifier("redockWorkspacePanel"); button.isBordered = false
    button.setAccessibilityLabel("Вернуть в основное окно вкладкой"); button.toolTip = "Вернуть в основное окно вкладкой"; button.frame = NSRect(x: 0, y: 0, width: 34, height: 24)
    accessory.view = button; window.addTitlebarAccessoryViewController(accessory)
  }
  @objc private func returnDayPlanToWorkspace(_ sender: NSButton) {
    guard sender.window?.attachedSheet == nil else { return }
    forgetDetachedPanel("today")
    _ = showFullPlanning(.today)
  }
  private func observeDetachedClose(_ id: String, window: NSWindow) {
    if let previous = detachedCloseObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(previous) }
    detachedCloseObservers[id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
      DispatchQueue.main.async {
        guard let self, self.detachedWindow(id) === window, window?.isVisible != true else { return }
        self.restoreDetachedPanel(id, reopen: false)
      }
    }
    if let previous = detachedFrameObservers.removeValue(forKey: id) { previous.forEach { NotificationCenter.default.removeObserver($0) } }
    detachedFrameObservers[id] = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map { name in
      NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.persistDock() }
    }
  }
  private func detachedWindow(_ id: String) -> NSWindow? {
    switch id {
    case "today": return app.dateBoardController?.sharedDayPlanController().window
    case "board": return app.dateBoardController?.window
    case "reminders": return app.remindersController?.window
    case "info": return info?.window
    case "folders": return detachedFolderWindow
    default: return nil
    }
  }
  private func forgetDetachedPanel(_ id: String) {
    detachedDockTabs.remove(id)
    if let observer = detachedCloseObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
    if let observers = detachedFrameObservers.removeValue(forKey: id) { observers.forEach { NotificationCenter.default.removeObserver($0) } }
  }
  private func trackDetachedPanel(_ id: String, window: NSWindow) {
    detachedDockTabs.insert(id)
    observeDetachedClose(id, window: window)
  }
  private func applyDetachedFrame(_ frame: WorkspacePanelFrame, to window: NSWindow) {
    guard [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite), frame.width > 0, frame.height > 0 else { return }
    var rect = NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
    if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) }) ?? app.window.screen ?? NSScreen.main {
      let bounds = screen.visibleFrame
      rect.size.width = min(max(window.minSize.width, rect.width), bounds.width)
      rect.size.height = min(max(window.minSize.height, rect.height), bounds.height)
      rect.origin.x = min(max(bounds.minX, rect.minX), bounds.maxX - rect.width)
      rect.origin.y = min(max(bounds.minY, rect.minY), bounds.maxY - rect.height)
    }
    window.setFrame(rect, display: true)
  }
  /// Restore only explicitly detached auxiliary panels, never the temporary
  /// widget borrow or an unrelated independent window. Reuse existing controllers.
  private func reconcileDetachedPanels(_ desired: [String: WorkspacePanelFrame]) {
    guard !restoringDockSnapshot else { return }
    restoringDockSnapshot = true
    defer { restoringDockSnapshot = false }
    for id in Array(detachedDockTabs) where desired[id] == nil {
      guard detachedWindow(id)?.attachedSheet == nil else { continue }
      if id == "today" || id == "board" || id == "reminders" {
        let window = detachedWindow(id)
        forgetDetachedPanel(id)
        window?.close()
      } else { restoreDetachedPanel(id, reopen: false) }
    }
    for id in ["today", "board", "reminders", "info", "folders"] {
      guard let frame = desired[id] else { continue }
      if detachedDockTabs.contains(id), let window = detachedWindow(id) {
        applyDetachedFrame(frame, to: window); continue
      }
      switch id {
      case "info": showTool("info", visible: true); detachOutline()
      case "folders": detachFolderTree()
      case "today":
        if app.dateBoardController == nil { app.dateBoardController = DateBoardController(app: app) }
        if let controller = app.dateBoardController?.sharedDayPlanController(), controller.restoreStandalone(), let window = controller.window {
          installRedockAccessory(window, action: #selector(returnDayPlanToWorkspace(_:)))
          trackDetachedPanel(id, window: window); app.dateBoardController?.presentDayPlan(day: nil)
        }
      default:
        // If a docked controller exists, detach its actual content. A standalone
        // controller already owns its content and needs no reparenting.
        guard let window = hostedController(id)?.window, window.attachedSheet == nil, !((id == "board") && boardOutForWidget) else { continue }
        if embedded[id] != nil { openIndependentPanel(id) }
        else {
          installRedockAccessory(window, action: #selector(returnToWorkspace(_:)))
          if id == "board" { app.dateBoardController?.setHostedInWorkspace(false); app.dateBoardController?.reloadLibrary() }
          else { app.remindersController?.setHostedInWorkspace(false); app.remindersController?.refresh(app.activeReminders()) }
          window.makeKeyAndOrderFront(nil)
        }
        if embedded[id] == nil { trackDetachedPanel(id, window: window) }
      }
      if let window = detachedWindow(id), detachedDockTabs.contains(id) { applyDetachedFrame(frame, to: window) }
    }
  }
  private func detachOutline() {
    guard let controller = info, let window = controller.window, let item = toolItems["info"], let content = item.view, app.window.attachedSheet == nil else { return }
    item.view = NSView()
    content.removeFromSuperview(); content.translatesAutoresizingMaskIntoConstraints = true
    window.contentView = content
    trackDetachedPanel("info", window: window)
    installRedockAccessory(window, action: #selector(returnOutlineToWorkspace(_:)))
    closeDockTab("info"); controller.refresh(); window.makeKeyAndOrderFront(nil)
  }
  private func detachFolderTree() {
    guard let navigation = standardNavigation, app.window.attachedSheet == nil else { return }
    if detachedDockTabs.contains("folders") { detachedFolderWindow?.makeKeyAndOrderFront(nil); return }
    let window = detachedFolderWindow ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 420), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    detachedFolderWindow = window; window.title = "Папки · knota"; window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 210, height: 240); window.center()
    navigation.removeFromSuperview(); window.contentView = navigation; navigation.isHidden = false
    trackDetachedPanel("folders", window: window)
    installRedockAccessory(window, action: #selector(returnFoldersToWorkspace(_:)))
    if standardLayout { closeDockTab("folders") }
    window.makeKeyAndOrderFront(nil)
  }
  private func restoreDetachedPanel(_ id: String, reopen: Bool) {
    guard detachedDockTabs.contains(id) else { return }
    forgetDetachedPanel(id)
    if id == "info", let window = info?.window, let content = window.contentView {
      window.orderOut(nil); window.contentView = NSView(); content.translatesAutoresizingMaskIntoConstraints = false
      toolItems["info"]?.view = content
    } else if id == "folders", let window = detachedFolderWindow, let navigation = standardNavigation {
      window.orderOut(nil); window.contentView = NSView(); navigation.removeFromSuperview()
      host.addSubview(navigation); navigation.isHidden = true
    }
    if reopen {
      if !standardLayout { setStandardLayout(true) }
      addDockTab(id)
    } else { persistDock(); layout(); refreshControls() }
  }
  @objc private func returnOutlineToWorkspace(_ sender: NSButton) { restoreDetachedPanel("info", reopen: true) }
  @objc private func returnFoldersToWorkspace(_ sender: NSButton) { restoreDetachedPanel("folders", reopen: true) }
  @objc private func detachActiveDockTab() {
    guard !locked, let id = dock.active else { return }
    if id == "info" { detachOutline(); return }
    if id == "folders" { detachFolderTree(); return }
    if id == "today", let controller = app.dateBoardController?.sharedDayPlanController(), controller.restoreStandalone(), let window = controller.window {
      trackDetachedPanel(id, window: window)
      closeDockTab(id)
      installRedockAccessory(window, action: #selector(returnDayPlanToWorkspace(_:)))
      app.dateBoardController?.presentDayPlan(day: nil)
    } else if id == "board" || id == "reminders" {
      guard embedded[id] != nil else { return }; openIndependentPanel(id)
      guard embedded[id] == nil, let window = detachedWindow(id) else { return }
      trackDetachedPanel(id, window: window); closeDockTab(id)
    }
  }

  private func dockGeometry(width: CGFloat, height: CGFloat) -> (outer: NSRect, library: NSRect, content: NSRect, showsList: Bool) {
    let gap = Self.dockInset
    let outer = NSRect(x: gap, y: gap, width: max(1, width - gap * 2), height: max(1, height - gap * 2))
    let shows = !standardFocus && standardShowList && width >= 720
    let libraryWidth = min(max(dock.libraryWidth, 210), min(380, max(210, outer.width - 440 - gap)))
    let library = NSRect(x: outer.minX, y: outer.minY, width: min(libraryWidth, outer.width), height: outer.height)
    let used = shows ? library.width + gap : 0
    return (outer, library, NSRect(x: outer.minX + used, y: outer.minY, width: max(1, outer.width - used), height: outer.height), shows)
  }
  private func auxiliaryArea(in content: NSRect, edge: String) -> NSRect {
    let gap = Self.dockInset
    let side = min(max(dock.sideWidth, 300), max(300, content.width - 420 - gap), content.width)
    let bottom = min(max(dock.bottomHeight, 240), max(240, content.height - 250 - gap), content.height)
    return edge == "bottom" ? NSRect(x: content.minX, y: content.minY, width: content.width, height: bottom)
      : NSRect(x: edge == "left" ? content.minX : content.maxX - side, y: content.minY, width: side, height: content.height)
  }
  private func mountDockContent(_ panel: WorkspacePanelView, in target: NSView? = nil) {
    let body = target ?? auxiliaryBody
    if panel.superview !== body {
      NSLayoutConstraint.deactivate(panel.layoutConstraints)
      panel.removeFromSuperview(); body.addSubview(panel)
      panel.layoutConstraints = [panel.leadingAnchor.constraint(equalTo: body.leadingAnchor),
        panel.topAnchor.constraint(equalTo: body.topAnchor), panel.trailingAnchor.constraint(equalTo: body.trailingAnchor),
        panel.bottomAnchor.constraint(equalTo: body.bottomAnchor)]
      NSLayoutConstraint.activate(panel.layoutConstraints)
    }
    panel.header.isHidden = true; panel.contentTop.constant = 0
    panel.grip.isHidden = true; panel.resizeEnabled = false
    panel.layer?.cornerRadius = 0; panel.layer?.borderWidth = 0
  }
  private func mountDockView(_ view: NSView, in target: NSView? = nil) {
    let body = target ?? auxiliaryBody
    if view.superview !== body { view.removeFromSuperview(); body.addSubview(view) }
    view.translatesAutoresizingMaskIntoConstraints = true
    view.autoresizingMask = [.width, .height]; view.frame = body.bounds
  }
  private func restoreFloatingDockContents() {
    for (_, panel) in panels where panel.superview === auxiliaryBody || panel.superview === fullPlanningBody {
      NSLayoutConstraint.deactivate(panel.layoutConstraints); panel.removeFromSuperview(); host.addSubview(panel)
      panel.layoutConstraints = [panel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
        panel.topAnchor.constraint(equalTo: host.topAnchor), panel.widthAnchor.constraint(equalToConstant: 500),
        panel.heightAnchor.constraint(equalToConstant: 440)]
      NSLayoutConstraint.activate(panel.layoutConstraints)
    }
    for view in [standardNavigation as NSView?, standardPlanning as NSView?].compactMap({ $0 }) where view.superview === auxiliaryBody || view.superview === fullPlanningBody {
      view.removeFromSuperview(); host.addSubview(view); view.autoresizingMask = []; view.isHidden = true
    }
  }
  private func bottomMapPreferenceKey() -> String { app.root.standardizedFileURL.path }
  private func preferredBottomMapID() -> UUID? {
    guard let stored = app.defaults.dictionary(forKey: "bottomGraphMapByLibrary")?[bottomMapPreferenceKey()] as? String else { return nil }
    return UUID(uuidString: stored)
  }
  private func persistBottomMapID(_ id: UUID?) {
    var values = app.defaults.dictionary(forKey: "bottomGraphMapByLibrary") ?? [:]
    values[bottomMapPreferenceKey()] = id?.uuidString
    app.defaults.set(values, forKey: "bottomGraphMapByLibrary")
  }
  private func persistBottomMapHeight() {
    var values = app.defaults.dictionary(forKey: "bottomGraphHeightByLibrary") ?? [:]
    values[bottomMapPreferenceKey()] = bottomMapDesiredHeight.map { Double($0) }
    app.defaults.set(values, forKey: "bottomGraphHeightByLibrary")
  }
  private func ensureBottomMap() -> BottomConnectionsMapView {
    if let view = bottomMapView, bottomMapRoot == app.root { return view }
    resetBottomMapForLibrary()
    let directory = app.root
    let view = BottomConnectionsMapView(root: directory, preferredMapID: preferredBottomMapID(),
      resolve: { [weak app] id in app?.resolveMaterialNote(id, library: directory) },
      openDocument: { [weak app] id in app?.openGraphDocument(id, library: directory) ?? false },
      currentDocument: { [weak app] in app?.currentMapDocumentID() },
      ensureCurrentID: { [weak app] in
        guard let app, app.root == directory, let url = app.currentURL else { throw CocoaError(.fileNoSuchFile) }
        return try app.ensureMaterialNoteID(url, library: directory)
      }, expand: { [weak self] id in self?.expandBottomMap(id) },
      close: { [weak self] in self?.closeBottomMap() })
    bottomMapView = view; bottomMapRoot = directory
    view.onMapChanged = { [weak self] id in
      guard let self, self.app.root == directory else { return }
      self.persistBottomMapID(id)
      self.bottomMapCollapsedTitle.stringValue = "Карта"
    }
    view.onCollapse = { [weak self] in self?.collapseBottomMap() }
    bottomMapDesiredHeight = (app.defaults.dictionary(forKey: "bottomGraphHeightByLibrary")?[bottomMapPreferenceKey()] as? NSNumber).map { CGFloat($0.doubleValue) }
    if bottomMapShell.superview == nil {
      bottomMapShell.wantsLayer = true; bottomMapShell.layer?.cornerRadius = Self.dockRadius
      bottomMapShell.layer?.masksToBounds = true; bottomMapShell.layer?.borderWidth = 0.5
      bottomMapShell.identifier = NSUserInterfaceItemIdentifier("noteBottomMapShell")
      bottomMapShell.translatesAutoresizingMaskIntoConstraints = true
      bottomMapShell.isHidden = true; host.addSubview(bottomMapShell)
      bottomMapDivider.vertical = false; bottomMapDivider.softLibraryEdge = true
      bottomMapDivider.identifier = NSUserInterfaceItemIdentifier("noteBottomMapDivider")
      bottomMapDivider.setAccessibilityElement(true); bottomMapDivider.setAccessibilityRole(.splitter)
      bottomMapDivider.setAccessibilityLabel("Высота карты")
      bottomMapDivider.onDrag = { [weak self] delta in self?.resizeBottomMap(delta: delta) }
      bottomMapDivider.onFinish = { [weak self] in self?.persistBottomMapHeight() }
      bottomMapDivider.isHidden = true; host.addSubview(bottomMapDivider)
      let restore = ModernButton(title: "Развернуть", target: self, action: #selector(restoreBottomMap))
      restore.role = .plain; restore.setAccessibilityIdentifier("noteBottomMapRestore")
      bottomMapRestoreButton = restore
      let full = ModernButton()
      full.role = .plain; full.imagePosition = .imageOnly
      full.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
      full.target = self; full.action = #selector(expandCollapsedBottomMap)
      full.setAccessibilityLabel("Открыть карту полностью"); full.toolTip = "Открыть карту полностью"
      let close = ModernButton()
      close.role = .plain; close.imagePosition = .imageOnly
      close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
      close.target = self; close.action = #selector(closeBottomMapAction)
      close.setAccessibilityLabel("Закрыть карту"); close.toolTip = "Закрыть карту"
      bottomMapCollapsedHeader.orientation = .horizontal
      bottomMapCollapsedHeader.alignment = .centerY; bottomMapCollapsedHeader.spacing = ModernSpacing.sm
      bottomMapCollapsedHeader.edgeInsets = NSEdgeInsets(top: 0, left: ModernSpacing.panelInset, bottom: 0, right: ModernSpacing.panelInset)
      [bottomMapCollapsedTitle, NSView(), restore, full, close].forEach { bottomMapCollapsedHeader.addArrangedSubview($0) }
      bottomMapCollapsedHeader.autoresizingMask = [.width, .height]
      bottomMapShell.addSubview(bottomMapCollapsedHeader)
    }
    bottomMapShell.layer?.backgroundColor = ModernPalette.surface.cgColor
    bottomMapShell.layer?.borderColor = ModernPalette.line.cgColor
    bottomMapCollapsedTitle.textColor = ModernPalette.muted
    view.translatesAutoresizingMaskIntoConstraints = true
    view.autoresizingMask = [.width, .height]; view.frame = bottomMapShell.bounds
    bottomMapShell.addSubview(view, positioned: .below, relativeTo: bottomMapCollapsedHeader)
    return view
  }
  func resetBottomMapForLibrary() {
    bottomMapView?.removeFromSuperview(); bottomMapView = nil; bottomMapRoot = nil
    dock.tabs.removeAll { $0 == "noteMap" }
    if dock.active == "noteMap" { dock.active = dock.tabs.first }
    bottomMapRequested = false; bottomMapExplicitlyCollapsed = false; bottomMapDesiredHeight = nil
    bottomMapShell.isHidden = true; bottomMapDivider.isHidden = true
  }
  func syncBottomMap() {
    if bottomMapRoot != nil && bottomMapRoot != app.root { resetBottomMapForLibrary() }
    if bottomMapRequested { bottomMapView?.sync(currentID: app.currentMapDocumentID()) }
    refreshControls()
  }
  func toggleBottomMap() {
    if bottomMapRequested { closeBottomMap(); return }
    guard !app.quickMode, app.currentURL != nil else { return }
    app.mapNavigationControlsEnabled = true
    let firstOpening = bottomMapView == nil || bottomMapRoot != app.root
    let view = ensureBottomMap()
    bottomMapRequested = true; bottomMapExplicitlyCollapsed = false
    let anchor = app.captureEditorScrollAnchor()
    view.sync(currentID: app.currentMapDocumentID(), chooseInitial: firstOpening)
    layout()
    if let anchor { app.restoreEditorScrollAnchor(anchor) }
    if !reduceMotion && !reduceTransparency {
      bottomMapShell.layer?.removeAnimation(forKey: "bottomMapReveal")
      fade(layer: bottomMapShell.layer, from: 0.35, to: 1, duration: 0.16, key: "bottomMapReveal")
    }
    refreshControls()
  }
  private func collapseBottomMap() {
    bottomMapExplicitlyCollapsed = true
    if isBottomMapGrouped { returnBottomMapBelowFromDock() }
    else { layout() }
  }
  /// User explicitly grouped this already-open graph via the ordinary dock
  /// menu. Moving it back reuses the same view, camera, selected map and data.
  @objc func returnBottomMapBelowFromDock() {
    guard dock.tabs.contains("noteMap") else { return }
    dock.tabs.removeAll { $0 == "noteMap" }
    if dock.active == "noteMap" { dock.active = dock.tabs.first }
    if let next = dock.active { activateDockTab(next) }
    else { persistDock(); layout(); refreshControls() }
  }
  @objc private func restoreBottomMap() {
    bottomMapExplicitlyCollapsed = false
    layout()
  }
  @objc private func closeBottomMapAction() { closeBottomMap() }
  private func closeBottomMap() {
    let hadFocus = (app.window.firstResponder as? NSView).map { responder in
      responder.isDescendant(of: bottomMapShell) || (bottomMapView.map { responder.isDescendant(of: $0) } ?? false)
    } ?? false
    let anchor = app.captureEditorScrollAnchor()
    bottomMapRequested = false; bottomMapExplicitlyCollapsed = false
    bottomMapShell.layer?.removeAnimation(forKey: "bottomMapReveal")
    if dock.tabs.contains("noteMap") { closeDockTab("noteMap") }
    else { layout() }
    if let anchor { app.restoreEditorScrollAnchor(anchor) }
    if hadFocus || app.window.firstResponder === mapButton {
      app.window.makeFirstResponder(app.mode.selectedSegment == 1 ? ((app.preview as NSView?) ?? app.previewContainer) : app.editor)
    }
    refreshControls()
  }
  @objc private func expandCollapsedBottomMap() { expandBottomMap(bottomMapView?.currentMapID) }
  private func expandBottomMap(_ id: UUID?) {
    guard bottomMapRequested else { return }
    let controller = app.ensureConnectionsMapController()
    if showFullGraph(controller), let id { _ = controller.chooseMap(id) }
  }
  @objc private func returnFromFullGraph() { leaveFullPlanning(); syncBottomMap() }
  func resizeBottomMap(delta: CGFloat) {
    guard bottomMapRequested, !locked, !bottomMapDivider.isHidden else { return }
    let current = bottomMapActuallyCollapsed ? 150 : bottomMapShell.bounds.height
    let proposed = current + delta
    if proposed < 110 { bottomMapExplicitlyCollapsed = true }
    else {
      bottomMapExplicitlyCollapsed = false
      bottomMapDesiredHeight = max(150, proposed)
    }
    layout()
  }
  /// Keep an actually usable document viewport, not merely a tall enough
  /// outer panel. The previous native layout supplies measured chrome;
  /// the semantic floor also accounts for title wrapping and find-row
  /// changes before AppKit has finished the next resize/layout pass.
  private func minimumMapEditorHeight(for width: CGFloat) -> CGFloat {
    let documentMinimum: CGFloat = 140
    if main.showingCanvas { return main.contentTop.constant + documentMinimum }
    let reading = app.mode.selectedSegment == 1
    let viewport: NSView = reading ? app.previewContainer : app.editorScroll
    let visibleChrome = !viewport.isHiddenOrHasHiddenAncestor && main.bounds.height > 0
      ? max(0, main.bounds.height - viewport.bounds.height) : 0
    var title: CGFloat = 0
    if !reading {
      let font = app.titleField.font ?? NSFont.systemFont(ofSize: 28)
      let available = max(120, width - 48)
      let textWidth = app.readableNoteWidth ? min(available, 760 * CGFloat(app.noteZoom)) : available
      let value = app.titleField.stringValue.isEmpty ? "Название заметки" : app.titleField.stringValue
      let rect = (value as NSString).boundingRect(with: NSSize(width: textWidth, height: 10000),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
      title = max(app.titleHeight.constant, ceil(rect.height) + 2)
    }
    let findHeight: CGFloat = app.noteFindExpanded ? max(24, app.workspaceFindBar?.bounds.height ?? 24) + ModernSpacing.sm : 0
    // Header, actual title/search controls, and footer containing save/status.
    let top = compact ? (reading ? 4 : ModernSpacing.md + title + 4 + 0.5 + 6) + findHeight
      : max(app.headerHeight.constant, title + ModernSpacing.xxl) + findHeight
    let chromeFloor = main.contentTop.constant + top + 60
    return documentMinimum + max(visibleChrome, chromeFloor)
  }

  private func layoutBottomMap(in area: NSRect, allowed: Bool) -> NSRect {
    guard allowed, bottomMapRequested, !app.quickMode, !isHomeVisible,
      app.currentURL != nil, let view = bottomMapView, area.height > 100 else {
      bottomMapShell.isHidden = true; bottomMapDivider.isHidden = true; return area
    }
    let gap = Self.dockInset
    let editorMinimum = minimumMapEditorHeight(for: area.width)
    lastBottomMapMinimumEditorHeight = editorMinimum
    let maxHeight = max(0, area.height - editorMinimum - gap)
    bottomMapActuallyCollapsed = bottomMapExplicitlyCollapsed || maxHeight < 150
    let height = bottomMapActuallyCollapsed ? min(38, max(24, area.height - 60 - gap))
      : min(maxHeight, max(150, bottomMapDesiredHeight ?? area.height * 0.32))
    bottomMapShell.frame = NSRect(x: area.minX, y: area.minY, width: area.width, height: height)
    bottomMapShell.isHidden = false
    bottomMapDivider.frame = NSRect(x: area.minX, y: area.minY + height, width: area.width, height: gap)
    let autoCollapsed = maxHeight < 150
    bottomMapDivider.isHidden = locked || autoCollapsed
    bottomMapRestoreButton?.isEnabled = !autoCollapsed
    bottomMapRestoreButton?.toolTip = autoCollapsed ? "Увеличить высоту окна или открыть карту полностью" : "Развернуть карту"
    host.addSubview(bottomMapShell, positioned: .above, relativeTo: main)
    if !bottomMapDivider.isHidden { host.addSubview(bottomMapDivider, positioned: .above, relativeTo: bottomMapShell) }
    if view.superview !== bottomMapShell {
      view.removeFromSuperview()
      bottomMapShell.addSubview(view, positioned: .below, relativeTo: bottomMapCollapsedHeader)
      view.autoresizingMask = [.width, .height]
    }
    view.frame = bottomMapShell.bounds
    view.isHidden = bottomMapActuallyCollapsed
    bottomMapCollapsedHeader.frame = bottomMapShell.bounds
    bottomMapCollapsedHeader.isHidden = !bottomMapActuallyCollapsed
    return NSRect(x: area.minX, y: area.minY + height + gap, width: area.width,
      height: max(1, area.height - height - gap))
  }

  private func layoutStandardWorkspace() {
    let width = host.bounds.width, height = host.bounds.height, gap = Self.dockInset
    guard width > 0, height > 0 else { return }
    fullPlanningShell.isHidden = true
    let layout = dockGeometry(width: width, height: height)
    let showsList = layout.showsList
    let listOverlay = !standardFocus && standardOverlay == .notes && !showsList
    let placesOverlay = !standardFocus && standardOverlay == .places
    let hasAux = !standardFocus && !dock.tabs.isEmpty && dock.active != nil
    let side = dock.edge != "bottom", leftAux = dock.edge == "left"
    let canDock = side ? layout.content.width >= 740 + gap : layout.content.height >= 520 + gap
    let auxVisible = hasAux && (canDock || auxiliaryOverlayRequested)
    let docked = auxVisible && canDock
    if docked { auxiliaryOverlayRequested = false }
    let auxArea = auxiliaryArea(in: layout.content, edge: dock.edge)
    var editorArea = layout.content
    if docked {
      if side { editorArea.size.width = max(1, editorArea.width - auxArea.width - gap); if leftAux { editorArea.origin.x += auxArea.width + gap } }
      else { editorArea.size.height = max(1, editorArea.height - auxArea.height - gap); editorArea.origin.y += auxArea.height + gap }
    }
    func place(_ panel: WorkspacePanelView, in rect: NSRect) {
      applyFrame(.init(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height), to: panel)
    }
    sidebar.isHidden = !showsList && !listOverlay
    app.sidebarView.isHidden = sidebar.isHidden; app.menuVisible = !sidebar.isHidden
    sidebar.header.isHidden = true; sidebar.contentTop.constant = 0
    place(sidebar, in: layout.library)
    let editorWithMap = layoutBottomMap(in: editorArea, allowed: !isBottomMapGrouped)
    main.isHidden = false; place(main, in: editorWithMap)
    if !detachedDockTabs.contains("folders") { standardNavigation?.isHidden = true }
    for panel in [main, sidebar, toolsPanel].compactMap({ $0 }) {
      panel.resizeEnabled = false; panel.grip.isHidden = true
      panel.header.stablePosition = true; panel.header.isLocked = false
      panel.closeButton.isHidden = true
      panel.layer?.cornerRadius = panel === toolsPanel ? 0 : Self.dockRadius
      panel.layer?.borderWidth = panel === toolsPanel ? 0 : (libraryDivider.showsRestingBoundary ? 1 : 0.5)
    }
    for (_, panel) in embedded { panel.isHidden = true }
    let outline = auxVisible && dock.active == "info"
    let folders = auxVisible && dock.active == "folders"
    standardInspector = dock.tabs.contains("info")
    toolsPanel.isHidden = !outline
    let mapTab = auxVisible && dock.active == "noteMap" && isBottomMapGrouped
    let planningVisible = auxVisible && !outline && !folders && !mapTab
    if isBottomMapGrouped { bottomMapView?.isHidden = !mapTab }
    standardPlanningContent = planningVisible
    standardPlanning?.setActive(planningVisible); standardPlanning?.isHidden = !planningVisible
    auxiliaryShell.isHidden = !auxVisible
    auxiliaryShell.frame = auxArea
    auxiliaryDrag.isLocked = locked
    libraryDivider.isHidden = !showsList || locked
    libraryDivider.vertical = true
    libraryDivider.frame = NSRect(x: layout.library.maxX, y: layout.outer.minY, width: gap, height: layout.outer.height)
    auxiliaryDivider.isHidden = !docked || locked
    auxiliaryDivider.vertical = side
    auxiliaryDivider.accessibilityDirection = side && !leftAux ? -1 : 1
    auxiliaryDivider.frame = side
      ? NSRect(x: leftAux ? auxArea.maxX : auxArea.minX - gap, y: auxArea.minY, width: gap, height: auxArea.height)
      : NSRect(x: auxArea.minX, y: auxArea.maxY, width: auxArea.width, height: gap)
    auxiliaryShell.layoutSubtreeIfNeeded()
    if outline { mountDockContent(toolsPanel); toolsPanel.isHidden = false }
    if folders, !detachedDockTabs.contains("folders"), let nav = standardNavigation { mountDockView(nav); nav.isHidden = false }
    if mapTab, let view = bottomMapView { mountDockView(view); view.isHidden = false }
    if planningVisible, let planning = standardPlanning { mountDockView(planning); planning.isHidden = false }
    if auxVisible { host.addSubview(auxiliaryShell, positioned: .above, relativeTo: nil); rebuildDockBar() }
    applyCompactChrome(deferTitleMeasurement: true)
    host.layoutSubtreeIfNeeded(); app.applyNoteContentWidth(); refreshControls(); host.layoutSubtreeIfNeeded()
    if planningVisible, let planning = standardPlanning, let id = planning.showingEmbeddedPanelID {
      let controller = hostedController(id)
      let external = (id == "board" && boardOutForWidget)
        || (embedded[id] == nil && (controller?.window?.isVisible == true || controller?.window?.isMiniaturized == true || windowTabs.contains(controller?.window)))
      if !external, let panel = embed(id) {
        planning.setExternalPanel(nil)
        if id == "reminders" { app.remindersController?.setHostedInWorkspace(true) }
        if id == "board" { app.dateBoardController?.setHostedInWorkspace(true) }
        // Both existing live content and planning status use the same owning
        // body; the embedded controller fills the real body, never its header.
        mountDockContent(panel); panel.isHidden = false
        auxiliaryBody.addSubview(panel, positioned: .above, relativeTo: planning)
        host.layoutSubtreeIfNeeded()
        if id == "board", panel.body.bounds.size != lastBoardHostSize { lastBoardHostSize = panel.body.bounds.size; app.dateBoardController?.refreshHostedLayout() }
        else if id == "reminders" { app.remindersController?.refreshHostedLayout() }
      } else { planning.setExternalPanel(id) }
    } else { standardPlanning?.setExternalPanel(nil) }
    if !libraryDivider.isHidden { host.addSubview(libraryDivider, positioned: .above, relativeTo: nil) }
    if !auxiliaryDivider.isHidden { host.addSubview(auxiliaryDivider, positioned: .above, relativeTo: nil) }
    if listOverlay { host.addSubview(sidebar, positioned: .above, relativeTo: nil) }
    if placesOverlay && !folders && !detachedDockTabs.contains("folders"), let nav = standardNavigation {
      if nav.superview !== host { nav.removeFromSuperview(); host.addSubview(nav) }
      nav.autoresizingMask = []; nav.frame = NSRect(x: layout.outer.minX, y: layout.outer.minY, width: min(280, layout.outer.width), height: layout.outer.height)
      nav.isHidden = false; host.addSubview(nav, positioned: .above, relativeTo: nil)
    }
    setTitlebarLibraryVisible(true)
    notesToggle?.setAccessibilityLabel("\(!sidebar.isHidden ? "Скрыть" : "Показать") библиотеку")
    app.sideHandle.isHidden = true
  }

  private func applyFrame(_ frame: WorkspacePanelFrame, to panel: WorkspacePanelView) {
    let c = panel.layoutConstraints
    guard c.count == 4 else { return }
    c[0].constant = frame.x; c[1].constant = frame.y; c[2].constant = frame.width; c[3].constant = frame.height
  }
  func setSidebarVisible(_ visible: Bool) {
    leaveFullPlanning()
    revealWorkAreaIfNeeded()
    beginPanelTransition(); defer { endPanelTransition() }
    if standardLayout && standardInstalled {
      let changingWidth = host.bounds.width >= 720 && standardShowList != visible
      let anchor = changingWidth ? app.captureEditorScrollAnchor() : nil
      standardFocus = false
      standardShowList = visible
      standardOverlay = visible && host.bounds.width < 720 ? .notes : .none
      app.menuVisible = visible
      dock.libraryVisible = visible; persistDock()
      // Commit editor geometry immediately; only the panel's own opacity may
      // animate. A second sizing pass using stale viewport bounds is avoided.
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0; context.allowsImplicitAnimation = false
        layout()
        if let anchor { app.restoreEditorScrollAnchor(anchor) }
      }
      refreshControls()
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
    beginPanelTransition(); defer { endPanelTransition() }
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
    styleDockPreview()
    if locked && dockGuide != nil { clearDockPreview() }
    let background = ModernPalette.dark ? ModernPalette.color("#111114") : ModernPalette.color("#E8E9EF")
    let surface = standardLayout ? ModernPalette.workspaceBackground : background
    host.wantsLayer = true; host.layer?.backgroundColor = surface.cgColor
    app.window.backgroundColor = surface
    app.applyLibrarySurface(standard: standardLayout)
    standardNavigation?.applyStyle()
    contextFormat?.applyStyle()
    standardPlanning?.applyStyle()
    refreshAuxiliaryAppearance("board")
    refreshAuxiliaryAppearance("reminders")
    for (_, panel) in panels {
      panel.applyStyle()
      panel.layer?.cornerRadius = standardLayout ? ((panel === main || panel === sidebar) ? Self.dockRadius : 0) : 24
      panel.layer?.borderWidth = standardLayout ? ((panel === main || panel === sidebar) ? (libraryDivider.showsRestingBoundary ? 1 : 0.5) : 0) : 1
    }
    auxiliaryShell.layer?.backgroundColor = ModernPalette.surface.cgColor
    auxiliaryShell.layer?.borderColor = ModernPalette.line.cgColor
    auxiliaryShell.layer?.borderWidth = libraryDivider.showsRestingBoundary ? 1 : 0.5
    auxiliaryDrag.layer?.backgroundColor = ModernPalette.surface.cgColor
    dockTitleLabel.textColor = ModernPalette.text
    if group != nil { rebuildRail() }
    windowTabs.refreshStrip()
    for (_, panel) in panels {
      panel.header.isLocked = !standardLayout && locked; panel.grip.isLocked = locked
      panel.grip.needsDisplay = true
    }
    read.contentTintColor = ModernPalette.muted
    bottomMapShell.layer?.backgroundColor = ModernPalette.surface.cgColor
    bottomMapShell.layer?.borderColor = ModernPalette.line.cgColor
    bottomMapCollapsedTitle.textColor = ModernPalette.muted
    info?.window?.backgroundColor = ModernPalette.surface
    if fullWorkspaceActive {
      fullPlanningShell.layer?.backgroundColor = ModernPalette.surface.cgColor
      fullPlanningShell.layer?.borderColor = ModernPalette.line.cgColor
      fullPlanningTitle.textColor = ModernPalette.text
    }
  }
  private func restoreEditorLayout(activateLegacy: Bool = true) {
    NSLayoutConstraint.deactivate(compactEditorLayout)
    bodyWithoutSearch?.isActive = false; bodyWithSearch?.isActive = false
    if activateLegacy { NSLayoutConstraint.activate(legacyEditorLayout) }
    titleDivider.isHidden = true
    folderRow?.isHidden = app.quickMode
  }
  func applyCompactChrome(deferTitleMeasurement: Bool = false) {
    guard !app.quickMode, !app.readingFocus.isActive else { return }
    if compact {
      NSLayoutConstraint.deactivate(legacyEditorLayout)
      NSLayoutConstraint.activate(compactEditorLayout)
      bodyWithoutSearch?.isActive = !app.noteFindExpanded
      bodyWithSearch?.isActive = app.noteFindExpanded
      titleDivider.isHidden = false; folderRow?.isHidden = true
      titleDivider.layer?.backgroundColor = ModernPalette.line.withAlphaComponent(0.5).cgColor
      let inset = NSSize(width: standardLayout ? app.editor.textContainerInset.width : 0, height: ModernSpacing.xs)
      if app.editor.textContainerInset != inset { app.editor.textContainerInset = inset }
    } else {
      restoreEditorLayout()
      let inset = NSSize(width: standardLayout ? app.editor.textContainerInset.width : ModernSpacing.md, height: ModernSpacing.md)
      if app.editor.textContainerInset != inset { app.editor.textContainerInset = inset }
    }
    for view in app.workspaceQuietViews { view.isHidden = compact }
    let stable = standardLayout && standardInstalled
    libraryTrashButton?.isHidden = stable
    floatingCanvasButton?.isHidden = true
    setTitlebarGearVisible(!isHomeVisible && !stable)
    app.readingFocusButton.isHidden = compact
    app.workspaceFindBar?.isHidden = compact && !app.noteFindExpanded
    if compact { legacyFindLeading?.isActive = false; compactFindLeading?.isActive = true }
    else { compactFindLeading?.isActive = false; legacyFindLeading?.isActive = true }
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
    applyStyle(); refreshControls(measureTitle: !deferTitleMeasurement)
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
  /// An external widget opens its own window, not a tab that would order the
  /// main window forward or disturb its visible/hidden state.
  func separateForUtilityWidget(_ window: NSWindow) {
    guard contains(window), !changing else { return }
    hideStrip(); members.removeAll { $0 === window }
    if let frame = originals.removeValue(forKey: ObjectIdentifier(window)) { window.setFrame(frame, display: false) }
    if members.count <= 1 {
      for other in members { if let frame = originals.removeValue(forKey: ObjectIdentifier(other)) { other.setFrame(frame, display: false) } }
      members.removeAll(); active = nil
    } else if active === window { active = members.first(where: { $0.isVisible }) }
    refreshStrip()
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
