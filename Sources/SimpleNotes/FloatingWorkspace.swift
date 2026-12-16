import Cocoa

struct WorkspacePanelFrame: Codable, Equatable {
  var x: CGFloat
  var y: CGFloat
  var width: CGFloat
  var height: CGFloat
}

/// The existing editor/sidebar are hosted intact. No second editor or file model.
final class WorkspacePanelHeader: NSView {
  var onMove: ((CGFloat, CGFloat) -> Void)?
  var onFinish: (() -> Void)?
  var onDoubleClick: (() -> Void)?
  var isLocked = false
  override func resetCursorRects() { if !isLocked { addCursorRect(bounds, cursor: .openHand) } }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    if hit is NSButton || hit is NSPopUpButton { return hit }
    return self
  }
  private var gestureStart: NSPoint?
  override func mouseDown(with event: NSEvent) {
    guard !isLocked else { return }
    if event.clickCount == 2 { onDoubleClick?(); return }
    gestureStart = event.locationInWindow
  }
  override func mouseDragged(with event: NSEvent) {
    guard !isLocked, let start = gestureStart else { return }
    onMove?(event.locationInWindow.x - start.x, start.y - event.locationInWindow.y)
  }
  override func mouseUp(with event: NSEvent) {
    guard gestureStart != nil else { return }
    gestureStart = nil; onFinish?()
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
    if contentHit is NSButton || contentHit is NSPopUpButton { return contentHit }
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
      let hit = hitTest(convert(point, to: superview))
      if hit is NSTextView || (hit as? NSTextField)?.isEditable == true { NSCursor.iBeam.set() }
      else if hit === header && !header.isLocked { NSCursor.openHand.set() }
      else { NSCursor.arrow.set() }
    }
  }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .arrow)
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
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.lineBreakMode = .byTruncatingTail
    controls.orientation = .horizontal; controls.spacing = 7
    controls.translatesAutoresizingMaskIntoConstraints = false
    closeButton.setButtonType(.momentaryChange); closeButton.state = .off
    closeButton.role = .plain; closeButton.target = self; closeButton.action = #selector(closePanel)
    closeButton.toolTip = "Скрыть панель · вернуть через меню Вид"
    closeButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
    closeButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
    let line = NSStackView(views: [closeButton, label, NSView(), controls])
    line.spacing = 8; line.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(line)
    addSubview(header); addSubview(body); addSubview(grip)
    contentTop = body.topAnchor.constraint(equalTo: topAnchor, constant: 42)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor), header.leadingAnchor.constraint(equalTo: leadingAnchor),
      header.trailingAnchor.constraint(equalTo: trailingAnchor), header.heightAnchor.constraint(equalToConstant: 42),
      line.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18),
      line.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14),
      line.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      body.leadingAnchor.constraint(equalTo: leadingAnchor), body.trailingAnchor.constraint(equalTo: trailingAnchor),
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
  init(app: NotesApp) {
    self.app = app
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 440),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "Сведения и оглавление"
    panel.minSize = NSSize(width: 260, height: 240)
    panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
    super.init(window: panel)
    let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
    let document = WorkspaceInspectorDocument(); document.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 7
    stack.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack); scroll.documentView = document
    panel.contentView = scroll
    NSLayoutConstraint.activate([
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -22),
      stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
    ])
    panel.center(); panel.setFrameAutosaveName("Workspace.Info")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func close() {
    if let panel = window { panel.parent?.removeChildWindow(panel) }
    super.close()
  }
  func refresh() {
    let source = app.editor.string + app.titleField.stringValue + (app.currentURL?.path ?? "") + String(app.dirty) + app.selectedTopicPath + String(app.calendarIntegrationAvailable)
    guard source != lastSource || stack.arrangedSubviews.isEmpty else { return }
    lastSource = source
    stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
    func label(_ text: String, heading: Bool = false) {
      let view = NSTextField(wrappingLabelWithString: text)
      view.font = .systemFont(ofSize: heading ? 15 : 12, weight: heading ? .medium : .regular)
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
      let group = NSStackView(views: views); group.spacing = 8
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
    label(app.titleField.stringValue.isEmpty ? "Новая заметка" : app.titleField.stringValue, heading: true)
    let status = caption(app.dirty ? "Есть изменения" : app.currentURL == nil ? "Черновик" : "Сохранено")
    status.textColor = app.dirty ? .systemOrange : ModernPalette.muted
    row([caption("Слов  \(words)"), caption("·  Знаков  \(body.count)"), caption("·  Чтение  ≈ \(max(1, (words + 199) / 200)) мин"), NSView(), status])
    typealias Entry = (title: String, offset: Int, line: Int, depth: Int)
    var headings: [Entry] = [], tasks: [Entry] = [], paragraphs: [Entry] = []
    var line = 0, completed = 0
    var fence: String?
    body.enumerateSubstrings(in: body.startIndex..<body.endIndex, options: .byLines) { value, range, _, _ in
      line += 1
      let text = (value ?? "").trimmingCharacters(in: .whitespaces)
      let marker = String(text.prefix(3))
      if marker == "```" || marker == "~~~" {
        if fence == nil { fence = marker } else if fence == marker { fence = nil }
        return
      }
      guard fence == nil, !text.isEmpty else { return }
      let offset = range.lowerBound.utf16Offset(in: body)
      if let prefix = text.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
        headings.append((String(text[prefix.upperBound...]), offset, line, text.prefix { $0 == "#" }.count - 1))
      } else if let prefix = text.range(of: #"^[-*+]\s+\[[ xX]\]\s+"#, options: .regularExpression) {
        if text[prefix].contains("[ ]") { tasks.append((String(text[prefix.upperBound...]), offset, line, 0)) }
        else { completed += 1 }
      } else if paragraphs.count < 12 {
        paragraphs.append((String(text.prefix(90)), offset, line, 0))
      }
    }
    func navigation(_ title: String, _ entries: [Entry], task: Bool = false) {
      guard !entries.isEmpty else { return }
      divider(); label(title, heading: true)
      for entry in entries {
        let button = NSButton(title: entry.title, target: self, action: #selector(jump(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(String(entry.offset))
        button.alignment = .left; button.isBordered = false
        button.font = .systemFont(ofSize: 13, weight: entry.depth == 0 && !task ? .medium : .regular)
        button.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.toolTip = "Перейти к строке \(entry.line) · " + entry.title
        let icon = NSImageView(image: NSImage(systemSymbolName: task ? "square" : "chevron.right", accessibilityDescription: nil)!)
        icon.contentTintColor = ModernPalette.accent
        let indent = NSView()
        indent.widthAnchor.constraint(equalToConstant: CGFloat(entry.depth * 12)).isActive = true
        row([indent, icon, button, NSView(), caption("стр. \(entry.line)")])
      }
    }
    if completed + tasks.count > 0 {
      let progress = NSProgressIndicator()
      progress.isIndeterminate = false; progress.style = .bar; progress.controlSize = .small
      progress.maxValue = Double(completed + tasks.count); progress.doubleValue = Double(completed)
      row([caption("Выполнено  \(completed) из \(completed + tasks.count)"), progress])
      navigation("Осталось сделать", tasks, task: true)
    }
    if headings.isEmpty { navigation("По тексту", paragraphs) }
    else { navigation("Оглавление", headings) }
    divider()
    if let url = app.currentURL {
      let file = ModernButton(title: "Показать в Finder", target: self, action: #selector(revealFile))
      file.controlSize = .small
      let path = caption(app.relativePath(url)); path.toolTip = url.path
      path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      row([path, NSView(), file])
      if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
        label("Изменено  " + DateFormatter.localizedString(from: modified, dateStyle: .medium, timeStyle: .short))
      }
    } else { label("Папка  ·  " + (app.selectedTopicPath.isEmpty ? "Без папки" : app.selectedTopicPath)) }
    let history = ModernButton(title: "История", target: app, action: #selector(NotesApp.showNoteHistory))
    let board = ModernButton(title: "На полотно", target: app, action: #selector(NotesApp.addCurrentNoteToDateBoard))
    let calendar = ModernButton(title: "В календарь", target: app, action: #selector(NotesApp.editCurrentNoteCalendar))
    calendar.isHidden = !app.calendarIntegrationAvailable
    for button in [history, board, calendar] { button.controlSize = .small; button.role = .secondary }
    row([history, board, calendar, NSView()])
    window?.backgroundColor = ModernPalette.surface
  }
  @objc private func revealFile() {
    if let url = app.currentURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }
  @objc private func jump(_ sender: NSButton) {
    guard let value = sender.identifier?.rawValue, let offset = Int(value), offset <= (app.editor.string as NSString).length else { return }
    if app.quickMode { app.expandQuickNote() }
    app.mode.selectedSegment = 0; app.changeMode(); app.showWindow()
    app.editor.setSelectedRange(NSRange(location: offset, length: 0))
    app.editor.scrollRangeToVisible(app.editor.selectedRange())
    app.window.makeFirstResponder(app.editor)
  }
}

final class FloatingWorkspace: NSObject, NSMenuDelegate {
  unowned let app: NotesApp
  let host: NSView
  let main: WorkspacePanelView
  let sidebar: WorkspacePanelView
  let read = ModernButton(title: "Чтение", target: nil, action: nil)
  let more = NSPopUpButton(frame: .zero, pullsDown: true)
  let viewMenu = NSMenu(title: "Вид")
  private(set) var frames: [String: WorkspacePanelFrame] = [:]
  private var dragStart: [String: WorkspacePanelFrame] = [:]
  private var collapsePending: Set<String> = []
  private var maximized: [String: WorkspacePanelFrame] = [:]
  private var timer: Timer?
  private var activationMonitor: Any?
  deinit { if let monitor = activationMonitor { NSEvent.removeMonitor(monitor) }; timer?.invalidate() }
  func activatePanel(containing view: NSView) {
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
  var noteTabs: WorkspaceNoteTabs!
  var contextFormat: ContextFormatBar!
  private var toolsBeforeQuick = false
  private var hasToolsLayout = false
  private var actionsPopover: WorkspaceActionsPopover?
  var settingsChecks: [String: NSSwitch] = [:]
  var compact: Bool { !app.defaults.bool(forKey: "workspaceFullTools") }
  var locked: Bool { app.defaults.bool(forKey: "workspaceLocked") }
  var snap: Bool { app.defaults.object(forKey: "workspaceSnap") as? Bool ?? true }
  private var adjusting = false
  private var isQuick = false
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
    app.window.addTitlebarAccessoryViewController(accessory)
    workspace.installToolsPanel()
    workspace.configureControls()
    workspace.captureCompactConstraints()
    workspace.installNoteTabs()
    workspace.restoreLayout()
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
    toolsPanel.onClose = { [weak self] in self?.hideTools() }
  }
  @objc private func hideTools() { toolsPanel.isHidden = true; refreshControls() }
  private func rebuildToolSwitches() {
    toolSwitches.arrangedSubviews.forEach { toolSwitches.removeArrangedSubview($0); $0.removeFromSuperview() }
    toolSwitches.addArrangedSubview(NSTextField(labelWithString: "Сведения и оглавление"))
  }
  private func showTool(_ id: String, visible: Bool) {
    if !visible { hideTools(); return }
    if info == nil {
      let controller = WorkspaceTextPanel(app: app)
      info = controller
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
    if !hasToolsLayout, let editor = frames["editor"] {
      let width = min(660, max(420, editor.width - 32))
      frames["tools"] = WorkspacePanelFrame(x: editor.x + max(16, editor.width - width - 16),
        y: editor.y + 64, width: width, height: 400)
      hasToolsLayout = true
    }
    host.addSubview(toolsPanel, positioned: .above, relativeTo: nil)
    layout(); saveLayout()
  }
  private func installNoteTabs() {
    noteTabs = WorkspaceNoteTabs(app: app)
    let tabs = noteTabs!; tabs.translatesAutoresizingMaskIntoConstraints = false
    tabs.record(app.currentURL)
    main.body.addSubview(tabs)
    NSLayoutConstraint.activate([tabs.leadingAnchor.constraint(equalTo: main.body.leadingAnchor, constant: 24),
      tabs.trailingAnchor.constraint(equalTo: main.body.trailingAnchor, constant: -24),
      tabs.topAnchor.constraint(equalTo: main.body.topAnchor, constant: 8), tabs.heightAnchor.constraint(equalToConstant: 28)])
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
  func recordActiveNote() { noteTabs?.record(app.currentURL); refreshControls() }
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
    compactEditorLayout = [
      app.titleField.topAnchor.constraint(equalTo: body.topAnchor, constant: 12),
      titleDivider.leadingAnchor.constraint(equalTo: app.titleField.leadingAnchor),
      titleDivider.trailingAnchor.constraint(equalTo: app.titleField.trailingAnchor),
      titleDivider.topAnchor.constraint(equalTo: app.titleField.bottomAnchor, constant: 4),
      titleDivider.heightAnchor.constraint(equalToConstant: 0.5)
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
    add("В календарь…", #selector(NotesApp.editCurrentNoteCalendar))
    let inspector = ModernButton(image: NSImage(systemSymbolName: "list.bullet.rectangle", accessibilityDescription: "Сведения и оглавление")!, target: self, action: #selector(toggleInspector))
    inspector.imagePosition = .imageOnly
    inspector.toolTip = "Сведения, задачи и оглавление"
    inspector.widthAnchor.constraint(equalToConstant: 28).isActive = true
    main.controls.addArrangedSubview(inspector)

    more.menu?.addItem(.separator())
    add("История изменений…", #selector(NotesApp.showNoteHistory))
    add("Экспорт PDF…", #selector(NotesApp.showPDFSettings))


    main.controls.addArrangedSubview(read); let actions = ModernButton(title: "Действия", target: self, action: #selector(noteActions(_:)))
    actions.role = .plain; main.controls.addArrangedSubview(actions)
    let sideMore = NSPopUpButton(frame: .zero, pullsDown: true)
    sideMore.addItem(withTitle: "Действия"); sideMore.isBordered = false
    for (title, action) in [("Новая тема…", #selector(NotesApp.addTopic)),
      ("Группировать по смыслу", #selector(NotesApp.groupNotesByMeaning)),
      ("Настройки…", #selector(NotesApp.showSettings))] {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = app; sideMore.menu?.addItem(item)
    }

    sideMore.setAccessibilityLabel("Действия библиотеки")
    let wheel = ModernButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Обновить список")!, target: app, action: #selector(NotesApp.refreshLibrary))
    wheel.role = .plain; wheel.wantsLayer = true; wheel.toolTip = "Обновить список"
    wheel.widthAnchor.constraint(equalToConstant: 24).isActive = true
    refreshWheel = wheel; wheel.translatesAutoresizingMaskIntoConstraints = false; sidebar.body.addSubview(wheel)
    let libraryActionButton = ModernButton(title: "Действия", target: self, action: #selector(libraryActions(_:)))
    libraryActionButton.role = .plain; libraryActionsMenu = sideMore.menu
    sidebar.controls.addArrangedSubview(libraryActionButton)
    app.settingsButton.isHidden = true
    let library = NSButton(title: "Все", target: app, action: #selector(NotesApp.showNotesLibrary))
    library.isBordered = false
    library.font = .systemFont(ofSize: 11, weight: .regular)
    library.contentTintColor = .secondaryLabelColor
    library.setAccessibilityLabel("Все заметки")
    library.heightAnchor.constraint(equalToConstant: 26).isActive = true
    library.widthAnchor.constraint(equalToConstant: 56).isActive = true
    library.controlSize = .small
    library.image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
    library.imagePosition = .imageLeading
    library.toolTip = "Открыть библиотеку, недавние заметки и задачи"
    library.translatesAutoresizingMaskIntoConstraints = false
    sidebar.body.addSubview(library)
    library.trailingAnchor.constraint(equalTo: sidebar.body.trailingAnchor, constant: -12).isActive = true
    library.centerYAnchor.constraint(equalTo: wheel.centerYAnchor).isActive = true
    let label = NSTextField(labelWithString: ""); label.font = .systemFont(ofSize: 10); label.textColor = ModernPalette.muted
    label.translatesAutoresizingMaskIntoConstraints = false; sidebar.body.addSubview(label)
    NSLayoutConstraint.activate([wheel.leadingAnchor.constraint(equalTo: sidebar.body.leadingAnchor, constant: 20),
      wheel.centerYAnchor.constraint(equalTo: app.refreshButton.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: wheel.trailingAnchor, constant: 8),
      label.trailingAnchor.constraint(lessThanOrEqualTo: library.leadingAnchor),
      label.centerYAnchor.constraint(equalTo: wheel.centerYAnchor)])
    refreshStatus = label
  }
  private func menuItem(_ title: String, _ id: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(togglePanel(_:)), keyEquivalent: "")
    item.target = self; item.representedObject = id
    return item
  }
  private func installViewMenu() {
    viewMenu.delegate = self
    for (id, title) in panelChoices { viewMenu.addItem(menuItem(title, id)) }
    viewMenu.addItem(.separator())
    let reading = NSMenuItem(title: "Чтение / редактирование", action: #selector(toggleReading), keyEquivalent: "")
    reading.target = self; viewMenu.addItem(reading)
    viewMenu.addItem(menuItem("Рендер на всё окно", "readingFocus"))
    viewMenu.addItem(.separator())
    let layouts = NSMenuItem(title: "Рабочее пространство", action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: "Рабочее пространство")
    for (id, title) in [("calm", "Спокойно"), ("dates", "Работа с датами"), ("reading", "Чтение"), ("reset", "Сбросить расположение")] {
      let item = NSMenuItem(title: title, action: #selector(selectLayout(_:)), keyEquivalent: "")
      item.target = self; item.representedObject = id; submenu.addItem(item)
    }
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
    ("reminders", "Все напоминания"), ("library", "Большая библиотека"),
    ("fullTools", "Полная панель редактора")] }
  func isVisible(_ id: String) -> Bool {
    switch id {
    case "sidebar": return app.menuVisible && !sidebar.isHidden
    case "editor": return !main.isHidden
    case "info": return !toolsPanel.isHidden && toolItems["info"] != nil
    case "board": return app.dateBoardController?.window?.isVisible == true
    case "reminders": return app.remindersController?.window?.isVisible == true
    case "library": return app.libraryController?.window?.isVisible == true
    case "fullTools": return !compact
    case "lock": return locked
    case "readingFocus": return app.readingFocus.isActive
    default: return false
    }
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    for item in menu.items {
      if let id = item.representedObject as? String { item.state = isVisible(id) ? .on : .off }
    }
  }
  func refreshControls() {
    read.title = app.mode.selectedSegment == 1 ? "Редактировать" : "Чтение"
    read.image = NSImage(systemSymbolName: app.mode.selectedSegment == 1 ? "square.and.pencil" : "book", accessibilityDescription: nil)
    main.label.stringValue = app.selectedTopicPath.isEmpty ? "Заметка" : app.selectedTopicPath
    if let tabs = noteTabs {
      tabs.isHidden = app.quickMode || !compact || tabs.urls.count < 2
      if let top = compactEditorLayout.first { top.constant = tabs.isHidden ? 12 : 44 }
    }
    if compact, !app.quickMode {
      let width = max(120, main.body.bounds.width - 48)
      let title = app.titleField.stringValue.isEmpty ? "Название заметки" : app.titleField.stringValue
      let rect = (title as NSString).boundingRect(with: NSSize(width: width, height: 10000),
        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: app.titleField.font ?? NSFont.systemFont(ofSize: 28)])
      app.titleHeight.constant = max(ceil((app.titleField.font?.ascender ?? 26) - (app.titleField.font?.descender ?? -7)) + 2, ceil(rect.height) + 2)
    }
    app.refreshButton.isHidden = true
    refreshStatus?.stringValue = app.manualRefreshStarted != nil ? "Обновление…" : app.refreshButton.title == "✓ Обновлено" ? "Список обновлён" : ""
    refreshWheel?.isEnabled = app.manualRefreshStarted == nil
    if app.manualRefreshStarted != nil {
      if refreshWheel?.layer?.animation(forKey: "refresh") == nil {
        let spin = CABasicAnimation(keyPath: "transform.rotation.z"); spin.toValue = Double.pi * 2; spin.duration = 0.8; spin.repeatCount = .infinity
        refreshWheel?.layer?.add(spin, forKey: "refresh")
      }
    } else { refreshWheel?.layer?.removeAnimation(forKey: "refresh") }
    contextFormat?.update()
    for (id, control) in settingsChecks { control.state = isVisible(id) ? .on : .off }
  }
  @objc func toggleReading() {
    if app.quickMode { app.expandQuickNote() }
    app.leaveReadingFocus()
    app.mode.selectedSegment = app.mode.selectedSegment == 1 ? 0 : 1
    app.changeMode(); refreshControls()
  }
  @objc private func noteActions(_ sender: NSButton) { showActions(more.menu!, from: sender) }
  @objc private func libraryActions(_ sender: NSButton) { if let menu = libraryActionsMenu { showActions(menu, from: sender) } }
  private func showActions(_ menu: NSMenu, from button: NSButton) {
    menuNeedsUpdate(menu)
    actionsPopover = WorkspaceActionsPopover(menu: menu)
    actionsPopover?.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
  }
  @objc private func toggleInspector() { setVisible("info", !isVisible("info")) }
  @objc func togglePanel(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    setVisible(id, !isVisible(id))
  }
  func setVisible(_ id: String, _ visible: Bool) {
    if app.quickMode { app.expandQuickNote() }
    if app.readingFocus.isActive { app.leaveReadingFocus() }
    switch id {
    case "sidebar": app.setMenuVisible(visible)
    case "tools": toolsPanel.isHidden = !visible
    case "editor": main.isHidden = !visible; app.defaults.set(!visible, forKey: "workspaceEditorHidden")
    case "info", "outline": showTool(id, visible: visible)
    case "board": if visible { app.showDateBoard() } else { app.dateBoardController?.close() }
    case "reminders": if visible { app.showAllReminders() } else { app.remindersController?.close() }
    case "library": if visible { app.showNotesLibrary() } else { app.libraryController?.close() }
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
    let hint = NSTextField(wrappingLabelWithString: "Панели перемещаются за заголовок и меняют размер за края и углы. Для форматирования выделите текст.")
    hint.textColor = .secondaryLabelColor; stack.addArrangedSubview(hint)
    let presets = NSStackView(); presets.spacing = 8
    for (id, title) in [("calm", "Спокойно"), ("dates", "С датами"), ("reading", "Чтение")] {
      let b = ModernButton(title: title, target: self, action: #selector(presetButton(_:)))
      b.identifier = NSUserInterfaceItemIdentifier(id); presets.addArrangedSubview(b)
    }
    stack.addArrangedSubview(presets)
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
  @objc private func presetButton(_ sender: NSButton) { preset(sender.identifier?.rawValue ?? "calm") }
  @objc private func selectLayout(_ sender: NSMenuItem) { preset(sender.representedObject as? String ?? "calm") }
  @objc func resetLayout() { preset("calm") }
  func preset(_ id: String) {
    app.leaveReadingFocus()
    if app.quickMode { app.expandQuickNote() }
    frames = defaultFrames(); app.defaults.set(false, forKey: "workspaceEditorHidden")
    main.isHidden = false
    app.setMenuVisible(id != "reading" && id != "dates")
    if id == "reading" { app.mode.selectedSegment = 1; app.changeMode(); frames["editor"] = WorkspacePanelFrame(x: 24, y: 24, width: host.bounds.width - 48, height: host.bounds.height - 48) }
    else { app.mode.selectedSegment = 0; app.changeMode() }
    if id == "dates" {
      frames["editor"] = WorkspacePanelFrame(x: 24, y: 24, width: max(560, host.bounds.width - 48), height: host.bounds.height - 48)
      app.showDateBoard()
    }
    if id == "calm" { toolsPanel.isHidden = true }
    layout(); saveLayout()
  }
  func defaultFrames() -> [String: WorkspacePanelFrame] {
    let h = max(410, host.bounds.height - 48), w = host.bounds.width
    return ["sidebar": WorkspacePanelFrame(x: 24, y: 24, width: 256, height: h),
      "editor": WorkspacePanelFrame(x: 296, y: 24, width: max(560, w - 320), height: h),
      "tools": WorkspacePanelFrame(x: max(24, w - 700), y: 120, width: 660, height: 400)]
  }
  private func restoreLayout() {
    frames = defaultFrames()
    if let data = app.defaults.data(forKey: "floatingWorkspaceLayout"),
      let saved = try? JSONDecoder().decode([String: WorkspacePanelFrame].self, from: data) {
      hasToolsLayout = (saved["tools"]?.height ?? 0) >= 200
      for id in ["editor", "sidebar", "tools"] {
        if let frame = saved[id], [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite), frame.width >= 200, frame.height >= 200 { frames[id] = frame }
      }
    }
    main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden")
    layout(); applyCompactChrome()
  }
  func saveLayout() {
    guard !app.quickMode else { return }
    if let data = try? JSONEncoder().encode(frames) { app.defaults.set(data, forKey: "floatingWorkspaceLayout") }
  }
  func layout() {
    guard !adjusting, !app.readingFocus.isActive else { return }
    adjusting = true; defer { adjusting = false }
    let quick = app.quickMode
    if quick && !isQuick { main.isHidden = false; toolsBeforeQuick = !toolsPanel.isHidden; toolsPanel.isHidden = true }
    if !quick && isQuick { main.isHidden = app.defaults.bool(forKey: "workspaceEditorHidden"); toolsPanel.isHidden = !toolsBeforeQuick }
    isQuick = quick
    if quick { restoreEditorLayout(activateLegacy: false) }
    main.header.isHidden = quick; main.grip.isHidden = quick
    main.resizeEnabled = !quick; sidebar.resizeEnabled = !quick
    main.contentTop.constant = quick ? 0 : 42
    sidebar.isHidden = quick || !app.menuVisible
    if quick {
      applyFrame(WorkspacePanelFrame(x: 0, y: 0, width: host.bounds.width, height: host.bounds.height), to: main)
      main.layer?.cornerRadius = 0
    } else {
      for (id, panel) in [("editor", main), ("sidebar", sidebar), ("tools", toolsPanel!)] {
        guard var f = frames[id] else { continue }
        let minW: CGFloat = id == "editor" ? 560 : id == "tools" ? 420 : 220
        f.width = max(minW, min(f.width, max(minW, host.bounds.width - 32)))
        let minH: CGFloat = id == "tools" ? 140 : 360
        f.height = max(minH, min(f.height, max(minH, host.bounds.height - 32)))
        f.x = max(16, min(f.x, max(16, host.bounds.width - f.width - 16)))
        f.y = max(16, min(f.y, max(16, host.bounds.height - f.height - 16)))
        applyFrame(f, to: panel)
      }
      main.layer?.cornerRadius = 24
      applyCompactChrome()
    }
    app.sideHandle.isHidden = true
    host.layoutSubtreeIfNeeded()
  }
  private func applyFrame(_ frame: WorkspacePanelFrame, to panel: WorkspacePanelView) {
    let c = panel.layoutConstraints
    guard c.count == 4 else { return }
    c[0].constant = frame.x; c[1].constant = frame.y; c[2].constant = frame.width; c[3].constant = frame.height
  }
  func setSidebarVisible(_ visible: Bool) {
    app.menuVisible = visible
    app.defaults.set(!visible, forKey: "sidebarHidden")
    sidebar.isHidden = !visible || app.quickMode
    app.sidebarView.isHidden = !visible || app.quickMode
    app.sideHandle.isHidden = true
    app.mainTrailing.constant = visible ? -(frames["sidebar"]?.width ?? 256) : 0
    app.menuToggle.setAccessibilityLabel(visible ? "Скрыть меню" : "Показать меню")
    refreshControls()
  }
  func move(_ id: String, dx: CGFloat, dy: CGFloat) {
    guard !locked, let original = frames[id] else { return }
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
    guard !locked, let original = frames[id] else { return }
    if dragStart[id] == nil { dragStart[id] = original }
    guard let start = dragStart[id] else { return }
    var f = start
    let minW: CGFloat = id == "editor" ? 560 : id == "tools" ? 420 : 220
    let rawW = start.width + (edges.contains(.left) ? -dx : edges.contains(.right) ? dx : 0)
    let rawH = start.height + (edges.contains(.top) ? -dy : edges.contains(.bottom) ? dy : 0)
    let shouldCollapse = rawW < minW * 0.55 || rawH < 120
    if shouldCollapse { collapsePending.insert(id) } else { collapsePending.remove(id) }
    f.width = max(minW, rawW); f.height = max(id == "tools" ? 140 : 360, rawH)
    if edges.contains(.left) { f.x = start.x + start.width - f.width }
    if edges.contains(.top) { f.y = start.y + start.height - f.height }
    frames[id] = f; layout()
    let panel = id == "editor" ? main : id == "tools" ? toolsPanel! : sidebar
    panel.alphaValue = shouldCollapse ? 0.45 : 1
    panel.toolTip = shouldCollapse ? "Отпусти, чтобы скрыть. Вернуть: меню Вид." : "Потяни край для изменения размера. Сильно уменьши, чтобы скрыть."
  }
  func finishGesture() {
    let collapsed = collapsePending
    for id in collapsed {
      if let original = dragStart[id] { frames[id] = original }
      setVisible(id, false)
    }
    collapsePending.removeAll(); dragStart.removeAll()
    main.alphaValue = 1; sidebar.alphaValue = 1; toolsPanel.alphaValue = 1
    layout(); saveLayout()
  }
  func maximize(_ id: String) {
    guard !locked, let frame = frames[id] else { return }
    if let previous = maximized.removeValue(forKey: id) { frames[id] = previous }
    else { maximized[id] = frame; frames[id] = WorkspacePanelFrame(x: 16, y: 16, width: host.bounds.width - 32, height: host.bounds.height - 32) }
    layout(); saveLayout()
  }
  func applyStyle() {
    let background = ModernPalette.dark ? ModernPalette.color("#111114") : ModernPalette.color("#E8E9EF")
    host.wantsLayer = true; host.layer?.backgroundColor = background.cgColor
    app.window.backgroundColor = background
    main.applyStyle(); sidebar.applyStyle(); toolsPanel?.applyStyle()
    for panel in [main, sidebar, toolsPanel!] {
      panel.header.isLocked = locked; panel.grip.isLocked = locked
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
    app.libraryButton.isHidden = compact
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
      (app.saveNoteButton as? ModernButton)?.role = .secondary
    } else {
      NSLayoutConstraint.deactivate(compactStatusConstraints)
      statusLeading?.isActive = true; statusBottom?.isActive = true
      app.headerHeight.constant = 148 * max(0.7, app.defaults.double(forKey: "headerScale") == 0 ? 1 : app.defaults.double(forKey: "headerScale"))
      (app.saveNoteButton as? ModernButton)?.role = .primary
    }
    main.header.isHidden = false
    applyStyle(); refreshControls()
  }
}
