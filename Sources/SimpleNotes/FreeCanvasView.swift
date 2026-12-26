import Cocoa
import UniformTypeIdentifiers

/// Toolbar and the live board. Nothing in this layer writes to disk.
final class FreeCanvasView: NSView {
  private let surface: FreeCanvasSurface
  private let boardDefaults: UserDefaults
  var onReturnToNote: (() -> Void)?
  var onSaveNote: (() -> Void)?
  var onUnchangedDraftFinished: (() -> Void)?
  private let saveStatus = NSTextField(labelWithString: "")
  var saveStatusText: String { saveStatus.stringValue }

  func showSaveStatus(_ message: String) {
    saveStatus.stringValue = message
    saveStatus.isHidden = message.isEmpty
  }
  private weak var dockScroll: NSScrollView?
  private weak var dockColumn: NSStackView?
  private var dockHasLayout = false
  private var darkTools = false
  private let dockShellWidth: CGFloat = 56
  private let dockPanelInset: CGFloat = 4
  private let tools = NSStackView()
  private var buttons: [FreeCanvasShortcut: NSButton] = [:]
  private weak var moreButton: CanvasToolButton?
  private var currentQuickTool: FreeCanvasShortcut = .select
  private weak var paletteControl: NSButton?
  private let zoomLabel = CanvasToolButton(title: "100%", target: nil, action: nil)
  private weak var returnToNoteButton: NSButton?
  private weak var canvasSaveButton: NSButton?
  /// Pure boards expose no text-return command; legacy hybrid canvases keep it.
  var allowsReturnToNote = true {
    didSet {
      guard oldValue != allowsReturnToNote else { return }
      returnToNoteButton?.isHidden = !allowsReturnToNote
      returnToNoteButton?.isEnabled = allowsReturnToNote
      canvasSaveButton?.setAccessibilityLabel(allowsReturnToNote ? "Сохранить заметку" : "Сохранить доску")
    }
  }
  private var returnToNoteWidth: NSLayoutConstraint?
  var usesNativeNoteNavigation = false {
    didSet {
      guard oldValue != usesNativeNoteNavigation, let button = returnToNoteButton else { return }
      button.title = usesNativeNoteNavigation ? "К тексту" : ""
      button.font = .systemFont(ofSize: 12, weight: .medium)
      button.imagePosition = usesNativeNoteNavigation ? .imageLeading : .imageOnly
      button.setAccessibilityLabel("К тексту")
      returnToNoteWidth?.constant = usesNativeNoteNavigation ? 84 : 31
      tintCaption(button)
    }
  }
  private let lockAction = CanvasToolButton(frame: .zero)
  private weak var widthPreview: CanvasWidthPreview?
  private weak var lockPane: NSView?
  private var shapePopover: NSPopover?
  private var palette: NSPopover?
  private var tablePopover: NSPopover?
  private weak var tableRows: NSTextField?
  private weak var tableColumns: NSTextField?
  private var tableEditID: UUID?

  init(document: FreeCanvasDocument, viewport: FreeCanvasViewport, defaults: UserDefaults,
       onChange: @escaping (FreeCanvasDocument) -> Void,
       onViewport: @escaping (FreeCanvasViewport) -> Void,
       importImage: @escaping (Data) throws -> (id: UUID, size: CGSize) = { _ in
         throw CocoaError(.featureUnsupported)
       }, loadImage: @escaping (UUID) -> NSImage? = { _ in nil },
       loadImageData: @escaping (UUID) -> Data? = { _ in nil }) {
    boardDefaults = defaults
    surface = FreeCanvasSurface(document: document, viewport: viewport, defaults: defaults,
                                onChange: onChange, onViewport: onViewport,
                                importImage: importImage, loadImage: loadImage, loadImageData: loadImageData)
    super.init(frame: .zero)
    let dock = OverlayThumbScrollView()
    dock.drawsBackground = false
    dock.contentView.drawsBackground = false
    dock.hasHorizontalScroller = false
    dock.verticalScrollElasticity = .none

    tools.orientation = .vertical
    tools.spacing = 1
    tools.alignment = .centerX
    let toolsInfo: [(FreeCanvasShortcut, String, String)] = [
      (.select, "cursorarrow", "Выделение"), (.lasso, "lasso", "Лассо"),
      (.pen, "pencil.tip", "Перо"), (.eraser, "eraser", "Точечный ластик"),
      (.text, "textformat", "Текст"), (.shape, "square.on.circle", "Фигуры"),
    ]
    for (tool, icon, title) in toolsInfo {
      let button = iconButton(icon, title, #selector(pickTool(_:)), width: 38, height: 34, glyphSize: 16)
      button.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
      buttons[tool] = button
      tools.addArrangedSubview(button)
    }
    let more = iconButton("ellipsis", "Ещё инструменты", #selector(showMoreTools(_:)), width: 38, height: 34, glyphSize: 16)
    more.identifier = NSUserInterfaceItemIdentifier("canvasMoreTools")
    moreButton = more as? CanvasToolButton
    tools.addArrangedSubview(more)
    let line = CanvasToolDivider(frame: .zero)
    line.widthAnchor.constraint(equalToConstant: 17).isActive = true
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    tools.addArrangedSubview(line)
    let ink = CanvasToolButton(image: swatchImage(surface.ink, chevron: false), target: self, action: #selector(showPalette(_:)))
    ink.identifier = NSUserInterfaceItemIdentifier("canvasPenOptions")
    ink.isBordered = false
    ink.imagePosition = .imageOnly
    ink.setAccessibilityLabel("Цвет и толщина")
    ink.toolTip = "Цвет и толщина"
    ink.widthAnchor.constraint(equalToConstant: 38).isActive = true
    ink.heightAnchor.constraint(equalToConstant: 24).isActive = true
    tools.addArrangedSubview(ink)
    paletteControl = ink

    let historyTools = NSStackView(views: [
      iconButton("arrow.uturn.backward", "Отменить действие на доске", #selector(undoOnCanvas), width: 38, height: 32, glyphSize: 16),
      iconButton("arrow.uturn.forward", "Повторить действие на доске", #selector(redoOnCanvas), width: 38, height: 32, glyphSize: 16),
    ])
    historyTools.orientation = .vertical
    historyTools.spacing = 2
    historyTools.alignment = .centerX
    let toolsPane = floatingPanel(content: tools, xInset: 5, yInset: 5)
    let historyPane = floatingPanel(content: historyTools, xInset: 5, yInset: 4)
    let column = NSStackView(views: [toolsPane, historyPane])
    column.orientation = .vertical
    column.alignment = .centerX
    column.spacing = ModernSpacing.sm
    dock.documentView = column
    dock.installOverlayThumb()
    dockColumn = column
    dockScroll = dock

    let fit = iconButton("arrow.up.left.and.arrow.down.right",
      "Показать всю доску", #selector(zoomToContents), width: 33, height: 33)
    fit.identifier = NSUserInterfaceItemIdentifier("canvasZoomFit")
    let zoomDivider = CanvasToolDivider(frame: .zero)
    zoomDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true
    zoomDivider.heightAnchor.constraint(equalToConstant: 15).isActive = true
    let zoom = NSStackView(views: [
      fit, zoomDivider,
      iconButton("minus", "Уменьшить масштаб", #selector(zoomOut), width: 31, height: 33),
      zoomLabel,
      iconButton("plus", "Увеличить масштаб", #selector(zoomIn), width: 31, height: 33),
    ])
    let returnDivider = CanvasToolDivider(frame: .zero)
    returnDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true
    returnDivider.heightAnchor.constraint(equalToConstant: 15).isActive = true
    let returnToNote = iconButton("doc.text", "К тексту", #selector(returnToRegularNote),
                                  width: 31, height: 33, glyphSize: 13)
    returnToNote.identifier = NSUserInterfaceItemIdentifier("canvasReturnToNote")
    returnToNoteButton = returnToNote
    returnToNoteWidth = returnToNote.constraints.first { $0.firstAttribute == .width }
    zoom.addArrangedSubview(returnDivider)
    let save = iconButton("square.and.arrow.down", "Сохранить заметку", #selector(saveCurrentNote),
                          width: 31, height: 33, glyphSize: 13)
    save.identifier = NSUserInterfaceItemIdentifier("canvasSaveNote")
    canvasSaveButton = save
    zoom.addArrangedSubview(save)
    zoom.addArrangedSubview(returnToNote)
    zoom.orientation = .horizontal
    zoom.detachesHiddenViews = true
    zoom.spacing = ModernSpacing.controlGap
    zoom.alignment = .centerY
    zoomLabel.target = self
    zoomLabel.action = #selector(resetZoom)
    zoomLabel.isBordered = false
    zoomLabel.setAccessibilityLabel("Сбросить масштаб")
    zoomLabel.toolTip = "Сбросить масштаб"
    zoomLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    zoomLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true
    zoomLabel.heightAnchor.constraint(equalToConstant: 33).isActive = true
    let zoomPane = floatingPanel(content: zoom, xInset: ModernSpacing.xs, yInset: ModernSpacing.micro)

    lockAction.target = self
    lockAction.action = #selector(toggleLockSelection(_:))
    lockAction.identifier = NSUserInterfaceItemIdentifier("canvasContextualLock")
    lockAction.isBordered = false
    lockAction.imagePosition = .imageOnly
    lockAction.widthAnchor.constraint(equalToConstant: 26).isActive = true
    lockAction.heightAnchor.constraint(equalToConstant: 26).isActive = true
    let lockPane = NSView(frame: .zero)
    lockAction.translatesAutoresizingMaskIntoConstraints = false
    lockPane.addSubview(lockAction)
    NSLayoutConstraint.activate([
      lockAction.centerXAnchor.constraint(equalTo: lockPane.centerXAnchor),
      lockAction.centerYAnchor.constraint(equalTo: lockPane.centerYAnchor),
    ])
    lockPane.isHidden = true
    self.lockPane = lockPane

    surface.translatesAutoresizingMaskIntoConstraints = false
    addSubview(surface)
    addSubview(dock)
    addSubview(zoomPane)
    saveStatus.translatesAutoresizingMaskIntoConstraints = false
    saveStatus.font = .systemFont(ofSize: 11, weight: .medium)
    saveStatus.lineBreakMode = .byTruncatingTail
    saveStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    saveStatus.identifier = NSUserInterfaceItemIdentifier("canvasSaveStatus")
    saveStatus.isHidden = true
    addSubview(saveStatus)
    addSubview(lockPane)
    NSLayoutConstraint.activate([
      surface.leadingAnchor.constraint(equalTo: leadingAnchor),
      surface.trailingAnchor.constraint(equalTo: trailingAnchor),
      surface.topAnchor.constraint(equalTo: topAnchor),
      surface.bottomAnchor.constraint(equalTo: bottomAnchor),
      zoomPane.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ModernSpacing.canvasInset),
      zoomPane.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ModernSpacing.canvasInset),
      saveStatus.trailingAnchor.constraint(equalTo: zoomPane.leadingAnchor, constant: -ModernSpacing.sm),
      saveStatus.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 64),
      saveStatus.centerYAnchor.constraint(equalTo: zoomPane.centerYAnchor),
    ])
    surface.onUnchangedDraftFinished = { [weak self] in self?.onUnchangedDraftFinished?() }
    surface.onTextDraftChange = { [weak self] in self?.showSaveStatus("Изменено · не сохранено") }
    surface.onTool = { [weak self] tool in self?.showTool(tool) }
    surface.onZoom = { [weak self] factor in self?.showZoom(factor) }
    surface.onLockSelection = { [weak self] state in
      self?.showLockAction(state)
      self?.syncInkUI()
    }
    NotificationCenter.default.addObserver(self, selector: #selector(refreshDockAppearance),
      name: FreeCanvasAppearance.notification, object: nil)
    refreshDockAppearance()
    needsLayout = true
    showTool(.select)
    showZoom(surface.viewport.zoom)
  }

  required init?(coder: NSCoder) { nil }

  deinit { NotificationCenter.default.removeObserver(self) }

  var dockedTabsTopClearance: CGFloat = 0 {
    didSet { if oldValue != dockedTabsTopClearance { needsLayout = true } }
  }

  override func layout() {
    super.layout()
    guard let dock = dockScroll, let column = dockColumn else { return }
    let natural = ceil(column.fittingSize.height)
    let height = min(natural + 6, max(0, bounds.height - dockedTabsTopClearance - 16))
    let top = bounds.maxY - dockedTabsTopClearance - 8
    let centered = (bounds.midY - height / 2).rounded()
    let outer = CGRect(x: bounds.minX + 8, y: max(bounds.minY + 8, min(centered, top - height)),
                       width: dockShellWidth, height: height)
    let documentFrame = CGRect(x: dockPanelInset, y: 3,
                               width: dockShellWidth - dockPanelInset * 2, height: natural)
    let prior = dock.documentVisibleRect
    let toTop = dockHasLayout ? max(0, column.frame.height - prior.maxY) : 0
    if dock.frame != outer || column.frame != documentFrame {
      dock.frame = outer
      column.frame = documentFrame
      // Cocoa scrolls an unflipped document up from its bottom; start at the tools.
      let originY = column.isFlipped ? toTop : max(0, natural - height - toTop)
      dock.contentView.scroll(to: CGPoint(x: documentFrame.minX, y: originY))
      dock.reflectScrolledClipView(dock.contentView)
      dockHasLayout = true
    }
    positionLockAction()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    refreshDockAppearance()
  }

  private var iconInk: NSColor { NSColor(white: darkTools ? 0.83 : 0.22, alpha: 1) }
  private var activeIconInk: NSColor { NSColor(white: darkTools ? 0.97 : 0.10, alpha: 1) }
  private var selectionInk: NSColor {
    darkTools ? NSColor(srgbRed: 0.24, green: 0.25, blue: 0.29, alpha: 1)
      : NSColor(srgbRed: 0.88, green: 0.90, blue: 0.93, alpha: 1)
  }

  @objc private func refreshDockAppearance() {
    // Resolve named colors using this window, not whichever window was last drawing.
    let previous = darkTools
    darkTools = CanvasPopoverStyle(defaults: boardDefaults, windowAppearance: effectiveAppearance).dark
    if previous != darkTools {
      // The popovers own native windows and won't be recolored by walking the dock.
      // Rebuild their controls in the new appearance on the next open.
      closeMoreTools()
      shapePopover?.close()
      palette?.close()
      tablePopover?.close()
    }
    syncInkUI()
    func apply(_ view: NSView) {
      if let panel = view as? CanvasFloatingPanel { panel.apply(dark: darkTools) }
      if let tool = view as? CanvasToolButton {
        tool.contentTintColor = tool.picked ? activeIconInk : iconInk
        tool.selectedFill = selectionInk
      }
      for child in view.subviews { apply(child) }
    }
    subviews.filter { $0 !== surface }.forEach { apply($0) }
    saveStatus.textColor = iconInk
    tintCaption(zoomLabel)
    if usesNativeNoteNavigation, let returnToNoteButton { tintCaption(returnToNoteButton) }
  }

  private func tintCaption(_ button: NSButton) {
    button.attributedTitle = NSAttributedString(string: button.title, attributes: [
      .font: button.font ?? NSFont.systemFont(ofSize: 12),
      .foregroundColor: iconInk.withAlphaComponent(button.isEnabled ? 1 : 0.62),
    ])
  }

  @discardableResult
  func pasteImage(from pasteboard: NSPasteboard) -> Bool { surface.pasteImage(from: pasteboard) }

  @discardableResult
  func applyLockSelection() -> Bool { surface.applyLockSelection() }

  func finishEditing() { surface.finishEditing() }
  /// End active text editing and anchored controls before detaching the board.
  /// Its own undo manager, object selection and viewport are retained.
  func prepareForNavigation() {
    finishEditing()
    closeMoreTools()
    shapePopover?.close()
    palette?.close()
    tablePopover?.close()
  }
  var documentSnapshot: FreeCanvasDocument { surface.documentSnapshot }
  var onBlankDoubleClick: (() -> Void)? {
    get { surface.onBlankDoubleClick }
    set { surface.onBlankDoubleClick = newValue }
  }

  func focusCanvas() { window?.makeFirstResponder(surface) }

  // With the inline text view focused, AppKit must still copy and paste text
  // inside it. Only intercept object clipboard commands on the canvas surface.
  func handleClipboardShortcut(_ event: NSEvent) -> Bool {
    guard window?.firstResponder === surface else { return false }
    return surface.performClipboardShortcut(event)
  }

  @discardableResult
  func copySelection(to pasteboard: NSPasteboard) -> Bool { surface.copySelection(to: pasteboard) }

  @discardableResult
  func pasteContents(from pasteboard: NSPasteboard) -> Bool { surface.pasteContents(from: pasteboard) }

  var hasFocus: Bool {
    guard let view = window?.firstResponder as? NSView else { return false }
    return view === self || view.isDescendant(of: self)
  }

  func dispatchZoom(_ action: String) {
    switch action {
    case "zoomIn": zoomIn()
    case "zoomOut": zoomOut()
    case "zoomReset": resetZoom()
    case "zoomFit": zoomToContents()
    default: break
    }
  }

  private func floatingPanel(content: NSView, xInset: CGFloat, yInset: CGFloat) -> NSView {
    let pane = CanvasFloatingPanel(frame: .zero)
    pane.apply(dark: darkTools)
    pane.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    pane.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: xInset),
      content.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -xInset),
      content.topAnchor.constraint(equalTo: pane.topAnchor, constant: yInset),
      content.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -yInset),
    ])
    return pane
  }

  private func iconButton(_ symbol: String, _ title: String, _ action: Selector,
                          width: CGFloat = 24, height: CGFloat = 26, glyphSize: CGFloat = 13) -> NSButton {
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
      .withSymbolConfiguration(.init(pointSize: glyphSize, weight: .medium)) ?? NSImage()
    image.isTemplate = true
    let button = CanvasToolButton(image: image, target: self, action: action)
    button.isBordered = false
    button.contentTintColor = iconInk
    button.selectedFill = selectionInk
    button.imagePosition = .imageOnly
    button.setAccessibilityLabel(title)
    button.toolTip = title
    button.widthAnchor.constraint(equalToConstant: width).isActive = true
    button.heightAnchor.constraint(equalToConstant: height).isActive = true
    return button
  }

  private func showTool(_ tool: FreeCanvasShortcut) {
    currentQuickTool = tool
    if tool != .lock && tool != .select { lockPane?.isHidden = true }
    for (key, button) in buttons {
      let picked = key == tool
      (button as? CanvasToolButton)?.picked = picked
      button.contentTintColor = picked ? activeIconInk : iconInk
      button.setAccessibilityValue(picked ? "Выбран" : "Не выбран")
    }
    let secondary = tool == .hand || tool == .lock
    moreButton?.picked = secondary
    moreButton?.contentTintColor = secondary ? activeIconInk : iconInk
    moreButton?.setAccessibilityValue(secondary ? tool.title : "Не выбран")
  }

  private func showLockAction(_ state: CanvasLockSelection) {
    let title: String, symbol: String
    switch state {
    case .unlocked: (title, symbol) = ("Закрепить", "lock")
    case .locked: (title, symbol) = ("Снять замок", "lock.open")
    case .empty, .mixed:
      lockPane?.isHidden = true
      return
    }
    let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
      .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
    glyph?.isTemplate = true
    lockAction.image = glyph
    lockAction.setAccessibilityLabel(title)
    lockAction.toolTip = title
    lockAction.contentTintColor = iconInk
    positionLockAction()
  }

  private func positionLockAction() {
    guard let pane = lockPane, let anchor = surface.contextualLockFrame else {
      lockPane?.isHidden = true
      return
    }
    let rect = convert(anchor, from: surface)
    let visible = rect.intersection(bounds)
    guard !visible.isNull, bounds.width >= 38, bounds.height >= 38 else { pane.isHidden = true; return }
    let size: CGFloat = 26, inset: CGFloat = 6
    let x = min(bounds.maxX - size - inset, max(bounds.minX + inset, visible.midX - size / 2))
    let above = visible.maxY + inset
    let y = above + size + inset <= bounds.maxY ? above
      : max(bounds.minY + inset, visible.minY - inset - size)
    pane.frame = CGRect(x: x, y: y, width: size, height: size)
    pane.isHidden = false
  }

  @objc private func toggleLockSelection(_ sender: NSButton) {
    _ = applyLockSelection()
  }

  private func showZoom(_ factor: Double) {
    zoomLabel.title = "\(Int((factor * 100).rounded()))%"
    tintCaption(zoomLabel)
  }

  @objc private func pickTool(_ sender: NSButton) {
    guard let raw = sender.identifier?.rawValue, let tool = FreeCanvasShortcut(rawValue: raw) else { return }
    if tool == .shape {
      surface.pick(tool)
      showShapes(sender)
      return
    }
    if tool == .text {
      // In selection mode, Aa formats the selected text without moving it into
      // editing mode. With no text selected it activates the insertion tool.
      if surface.hasEditableTextSelection { surface.finishEditing() }
      else { surface.pick(.text) }
      showTextOptions(sender)
      return
    }
    palette?.performClose(sender)
    shapePopover?.performClose(sender)
    closeMoreTools()
    surface.pick(tool)
  }

  private func closeMoreTools() {
    if let moreButton { ModernDropdown.dismiss(anchoredAt: moreButton) }
    if let textButton = buttons[.text] { ModernDropdown.dismiss(anchoredAt: textButton) }
  }

  @objc private func showMoreTools(_ sender: NSButton) {
    shapePopover?.performClose(sender)
    palette?.performClose(sender)
    let menu = NSMenu(title: "Ещё инструменты")
    menu.autoenablesItems = false
    let choices: [(FreeCanvasShortcut, String, String)] = [
      (.hand, "hand.raised", "Ладонь"), (.lock, "lock", "Замок"),
    ]
    for (tool, symbol, label) in choices {
      let item = NSMenuItem(title: label, action: #selector(chooseMode(_:)), keyEquivalent: "")
      item.representedObject = tool.rawValue
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      item.target = self
      item.state = tool == currentQuickTool ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let table = NSMenuItem(title: surface.selectedTable == nil ? "Таблица…" : "Настроить таблицу…",
      action: #selector(showTableOptions(_:)), keyEquivalent: "")
    table.image = NSImage(systemSymbolName: "tablecells", accessibilityDescription: nil)
    table.target = self
    menu.addItem(table)
    ModernDropdown.present(menu: menu, anchor: sender,
      appearance: NSAppearance(named: darkTools ? .darkAqua : .aqua), preferredEdge: .maxX)
  }

  @objc private func showTableOptions(_ sender: Any?) {
    guard let anchor = moreButton else { return }
    surface.finishEditing()
    closeMoreTools()
    tablePopover?.close()
    let selected = surface.selectedTable
    tableEditID = selected?.id
    let style = CanvasPopoverStyle(dark: darkTools)
    let (panel, content) = style.makePanel(width: 210, height: 136)
    let title = NSTextField(labelWithString: selected == nil ? "Таблица" : "Размер таблицы")
    title.font = .systemFont(ofSize: 12, weight: .semibold)
    title.textColor = style.titleInk
    let formatter = NumberFormatter()
    formatter.numberStyle = .none
    formatter.minimum = 1
    formatter.maximum = NSNumber(value: FreeCanvasTable.maximum)
    formatter.allowsFloats = false
    func control(_ label: String, _ value: Int) -> (NSStackView, NSTextField) {
      let name = NSTextField(labelWithString: label)
      name.textColor = style.titleInk
      name.font = .systemFont(ofSize: 12)
      let field = NSTextField(string: String(value))
      field.formatter = formatter
      field.alignment = .center
      field.setAccessibilityLabel(label)
      field.identifier = NSUserInterfaceItemIdentifier(label == "Строки" ? "canvasTableRows" : "canvasTableColumns")
      field.target = self
      field.action = #selector(syncTableStepper(_:))
      field.cell?.sendsActionOnEndEditing = true
      field.widthAnchor.constraint(equalToConstant: 40).isActive = true
      let stepper = NSStepper()
      stepper.minValue = 1
      stepper.maxValue = Double(FreeCanvasTable.maximum)
      stepper.increment = 1
      stepper.integerValue = value
      stepper.target = self
      stepper.action = #selector(stepTableCount(_:))
      stepper.identifier = NSUserInterfaceItemIdentifier(label)
      stepper.setAccessibilityLabel(label)
      let spacer = NSView()
      spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
      let row = NSStackView(views: [name, spacer, field, stepper])
      row.orientation = .horizontal
      row.spacing = 4
      row.alignment = .centerY
      return (row, field)
    }
    let (rows, rowField) = control("Строки", selected?.table?.rows ?? 3)
    let (columns, columnField) = control("Столбцы", selected?.table?.columns ?? 3)
    tableRows = rowField
    tableColumns = columnField
    let apply = ModernButton(title: selected == nil ? "Добавить" : "Применить", target: self,
                         action: #selector(applyTableOptions(_:)))
    apply.role = .primary
    apply.controlSize = .small
    apply.identifier = NSUserInterfaceItemIdentifier("canvasApplyTable")
    let stack = NSStackView(views: [title, rows, columns, apply])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = ModernSpacing.sm
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
      stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
      rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
      columns.widthAnchor.constraint(equalTo: stack.widthAnchor),
      apply.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    tablePopover = panel
    panel.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
  }

  @objc private func syncTableStepper(_ sender: NSTextField) {
    guard let content = tablePopover?.contentViewController?.view else { return }
    let label = sender.identifier?.rawValue == "canvasTableRows" ? "Строки" : "Столбцы"
    func sync(_ view: NSView) {
      if let stepper = view as? NSStepper, stepper.identifier?.rawValue == label {
        stepper.integerValue = sender.integerValue
      }
      for child in view.subviews { sync(child) }
    }
    sync(content)
  }

  @objc private func stepTableCount(_ sender: NSStepper) {
    let field = sender.identifier?.rawValue == "Строки" ? tableRows : tableColumns
    field?.integerValue = sender.integerValue
  }

  @objc private func applyTableOptions(_ sender: NSButton) {
    sender.window?.makeFirstResponder(nil)
    guard let rows = tableRows?.integerValue, let columns = tableColumns?.integerValue,
          (1...FreeCanvasTable.maximum).contains(rows), (1...FreeCanvasTable.maximum).contains(columns) else {
      NSSound.beep()
      return
    }
    let id = tableEditID
    tablePopover?.close()
    if let id, surface.selectedTable?.id == id,
       surface.selectedTable?.table?.wouldDiscard(rows: rows, columns: columns) == true {
      let alert = NSAlert()
      alert.messageText = "Удалить заполненные ячейки?"
      alert.informativeText = "Уменьшение таблицы удалит содержимое части ячеек. Действие можно отменить."
      alert.addButton(withTitle: "Отмена")
      alert.addButton(withTitle: "Удалить")
      guard alert.runModal() == .alertSecondButtonReturn else { return }
    }
    surface.applyTable(rows: rows, columns: columns, editingID: id)
    focusCanvas()
  }

  @objc private func chooseMode(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let tool = FreeCanvasShortcut(rawValue: raw) else { return }
    surface.pick(tool)
  }

  private func showTextOptions(_ sender: NSButton) {
    palette?.performClose(sender)
    shapePopover?.performClose(sender)
    if let moreButton { ModernDropdown.dismiss(anchoredAt: moreButton) }
    let style = surface.currentTextStyle
    let size = surface.currentTextSize
    let menu = NSMenu(title: "Текст")
    menu.autoenablesItems = false
    func command(_ title: String, _ action: Selector, value: Any? = nil, checked: Bool = false,
                 symbol: String? = nil) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = self
      item.representedObject = value
      item.state = checked ? .on : .off
      if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
      return item
    }
    func submenu(_ title: String, symbol: String, choices: [NSMenuItem]) {
      let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      parent.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      let child = NSMenu(title: title)
      child.autoenablesItems = false
      choices.forEach(child.addItem)
      parent.submenu = child
      menu.addItem(parent)
    }
    let systemFontTitle = "Системный"
    let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    let selectedFamily = style.family ?? ""
    var fonts = [command(systemFontTitle, #selector(chooseTextFamily(_:)), value: "", checked: selectedFamily.isEmpty)]
    if !selectedFamily.isEmpty, !families.contains(selectedFamily) {
      fonts.append(command(selectedFamily + " (недоступен)", #selector(chooseTextFamily(_:)),
                           value: selectedFamily, checked: true))
    }
    fonts.append(.separator())
    fonts += families.map { command($0, #selector(chooseTextFamily(_:)), value: $0, checked: selectedFamily == $0) }
    submenu("Шрифт · \(selectedFamily.isEmpty ? systemFontTitle : selectedFamily)", symbol: "textformat", choices: fonts)
    let displayedSize = Int(size.rounded())
    let sizes = Set([6, 8, 10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 80, 96, 128, 150, 192, 256, 300, displayedSize]).sorted()
    submenu("Размер · \(displayedSize)", symbol: "textformat.size", choices: sizes.map {
      command("\($0) pt", #selector(chooseTextSize(_:)), value: Double($0), checked: displayedSize == $0)
    })
    menu.addItem(command("Полужирный", #selector(toggleTextBold(_:)), checked: style.bold == true, symbol: "bold"))
    menu.addItem(command("Курсив", #selector(toggleTextItalic(_:)), checked: style.italic == true, symbol: "italic"))
    submenu("Выравнивание", symbol: "text.alignleft", choices: FreeCanvasTextStyle.Alignment.allCases.map {
      command($0.title, #selector(chooseTextAlignment(_:)), value: $0.rawValue,
              checked: (style.alignment ?? .leading) == $0)
    })
    menu.addItem(.separator())
    var colors = [command("По теме", #selector(useThemeTextColor(_:)), checked: style.usesObjectInk != true)]
    for (index, preset) in CanvasPopoverStyle.suggestedInks.enumerated() {
      let item = command(preset.title, #selector(chooseTextPreset(_:)), value: index,
        checked: style.usesObjectInk == true && FreeCanvasInk.rgba(surface.currentTextInk) == FreeCanvasInk.rgba(preset.color))
      item.image = swatchImage(preset.color, chevron: false)
      colors.append(item)
    }
    colors.append(command("Свой цвет…", #selector(showCustomTextColor(_:))))
    submenu("Цвет текста", symbol: "paintpalette", choices: colors)
    ModernDropdown.present(menu: menu, anchor: sender,
      appearance: NSAppearance(named: darkTools ? .darkAqua : .aqua), preferredEdge: .maxX)
  }

  @objc private func chooseTextFamily(_ sender: NSMenuItem) {
    guard let name = sender.representedObject as? String else { return }
    surface.formatText { $0.family = name.isEmpty ? nil : name }
  }

  @objc private func chooseTextSize(_ sender: NSMenuItem) {
    guard let size = sender.representedObject as? Double else { return }
    surface.formatText(size: size) { _ in }
  }

  @objc private func toggleTextBold(_ sender: NSMenuItem) {
    surface.formatText { $0.bold = sender.state != .on }
  }

  @objc private func toggleTextItalic(_ sender: NSMenuItem) {
    surface.formatText { $0.italic = sender.state != .on }
  }

  @objc private func chooseTextAlignment(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String,
          let alignment = FreeCanvasTextStyle.Alignment(rawValue: raw) else { return }
    surface.formatText { $0.alignment = alignment }
  }

  @objc private func useThemeTextColor(_ sender: NSMenuItem) {
    surface.useThemeTextColor()
    syncInkUI()
  }

  @objc private func chooseTextPreset(_ sender: NSMenuItem) {
    guard let index = sender.representedObject as? Int,
          CanvasPopoverStyle.suggestedInks.indices.contains(index) else { return }
    surface.chooseInk(CanvasPopoverStyle.suggestedInks[index].color, textOnly: true)
    syncInkUI()
  }

  @objc private func showCustomTextColor(_ sender: NSMenuItem) { openCustomColor(textOnly: true) }

  private func showShapes(_ sender: NSButton) {
    if let current = shapePopover, current.isShown { current.performClose(sender); return }
    palette?.performClose(sender)
    closeMoreTools()
    let style = CanvasPopoverStyle(dark: darkTools)
    let (panel, content) = style.makePanel(width: 154, height: 128)
    let title = NSTextField(labelWithString: "Фигуры")
    title.font = .systemFont(ofSize: 11, weight: .semibold)
    title.textColor = style.titleInk

    let rows = NSStackView()
    rows.orientation = .vertical
    rows.spacing = 3
    for (index, shape) in FreeCanvasShape.allCases.enumerated() {
      if index % 3 == 0 {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        rows.addArrangedSubview(row)
      }
      let tile = iconButton(shape.symbol, shape.title, #selector(chooseShape(_:)), width: 40)
      tile.identifier = NSUserInterfaceItemIdentifier(shape.rawValue)
      (tile as? CanvasToolButton)?.picked = shape == surface.activeShape
      (rows.arrangedSubviews.last as? NSStackView)?.addArrangedSubview(tile)
    }

    let fill = ModernSegmentedControl(labels: ["Контур", "Заливка"], trackingMode: .selectOne, target: self,
                                  action: #selector(chooseShapeFill(_:)))
    fill.controlSize = .small
    fill.selectedSegment = surface.shapeFilled ? 1 : 0
    fill.setAccessibilityLabel("Контур или заливка")
    let stack = NSStackView(views: [title, rows, fill])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = ModernSpacing.sm
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: ModernSpacing.md),
      stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
    ])
    shapePopover = panel
    panel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxX)
  }

  @objc private func chooseShape(_ sender: NSButton) {
    guard let raw = sender.identifier?.rawValue, let kind = FreeCanvasShape(rawValue: raw) else { return }
    surface.activeShape = kind
    shapePopover?.performClose(sender)
    shapePopover = nil
    surface.pick(.shape)
  }

  @objc private func chooseShapeFill(_ sender: NSSegmentedControl) {
    surface.shapeFilled = sender.selectedSegment == 1
  }

  @objc private func showPalette(_ sender: NSButton) {
    if let current = palette, current.isShown { current.performClose(sender); return }
    shapePopover?.performClose(sender)
    closeMoreTools()
    let style = CanvasPopoverStyle(dark: darkTools)
    let (panel, backing) = style.makePanel(width: 264, height: 100)
    let colors = NSStackView()
    colors.alignment = .centerY
    colors.spacing = 2
    for (index, preset) in CanvasPopoverStyle.suggestedInks.enumerated() {
      let item = CanvasToolButton(image: swatchImage(preset.color, chevron: false), target: self,
                          action: #selector(choosePreset(_:)))
      item.tag = index
      item.isBordered = false
      item.widthAnchor.constraint(equalToConstant: 22).isActive = true
      item.heightAnchor.constraint(equalToConstant: 23).isActive = true
      item.setAccessibilityLabel(preset.title)
      item.toolTip = preset.title
      colors.addArrangedSubview(item)
    }
    let custom = ModernButton(title: "Свой цвет…", target: self, action: #selector(showCustomColor))
    custom.role = .plain
    custom.controlSize = .small
    let width = NSSlider(value: surface.penWidth, minValue: 1, maxValue: 14, target: self,
                         action: #selector(changeWidth(_:)))
    width.controlSize = .small
    width.isContinuous = true
    width.setAccessibilityLabel("Толщина пера")
    width.widthAnchor.constraint(equalToConstant: 94).isActive = true
    let widthLabel = NSTextField(labelWithString: "Толщина")
    widthLabel.font = .systemFont(ofSize: 11)
    widthLabel.textColor = style.titleInk
    let preview = CanvasWidthPreview(frame: .zero)
    preview.widthAnchor.constraint(equalToConstant: 25).isActive = true
    preview.heightAnchor.constraint(equalToConstant: 23).isActive = true
    widthPreview = preview
    syncInkUI()
    let stroke = NSStackView(views: [widthLabel, width, preview])
    stroke.orientation = .horizontal
    stroke.alignment = .centerY
    stroke.spacing = 6
    let stack = NSStackView(views: [colors, stroke, custom])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    backing.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: backing.leadingAnchor, constant: 12),
      stack.centerYAnchor.constraint(equalTo: backing.centerYAnchor),
    ])
    palette = panel
    panel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxX)
  }

  @objc private func choosePreset(_ sender: NSButton) {
    let presets = CanvasPopoverStyle.suggestedInks
    guard presets.indices.contains(sender.tag) else { return }
    surface.chooseInk(presets[sender.tag].color)
    syncInkUI()
  }

  @objc private func showCustomColor() { openCustomColor(textOnly: false) }

  private var customColorEditsTextOnly = false
  private func openCustomColor(textOnly: Bool) {
    palette?.performClose(nil)
    palette = nil
    customColorEditsTextOnly = textOnly
    let panel = NSColorPanel.shared
    panel.color = textOnly ? surface.currentTextInk : surface.displayedInk
    panel.setTarget(self)
    panel.setAction(#selector(readCustomColor(_:)))
    // One undo event per chosen color instead of every intermediate RGB value.
    panel.isContinuous = false
    panel.orderFront(nil)
  }

  @objc private func readCustomColor(_ panel: NSColorPanel) {
    surface.chooseInk(panel.color, textOnly: customColorEditsTextOnly)
    syncInkUI()
  }

  private func swatchImage(_ color: NSColor, chevron: Bool) -> NSImage {
    NSImage(size: CGSize(width: chevron ? 23 : 18, height: 18), flipped: false) { _ in
      let dot = NSBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 14, height: 14))
      color.setFill()
      dot.fill()
      CanvasPopoverStyle.swatchOutline(color).setStroke()
      dot.lineWidth = 1
      dot.stroke()
      if chevron {
        let v = NSBezierPath()
        v.move(to: CGPoint(x: 17.5, y: 10))
        v.line(to: CGPoint(x: 20, y: 7.5))
        v.line(to: CGPoint(x: 22.5, y: 10))
        v.lineWidth = 1
        NSColor.secondaryLabelColor.setStroke()
        v.stroke()
      }
      return true
    }
  }

  private func syncInkUI() {
    paletteControl?.image = swatchImage(surface.displayedInk, chevron: false)
    paletteControl?.setAccessibilityLabel(surface.hasEditableInkSelection ? "Цвет выделения" : "Цвет и толщина")
    widthPreview?.ink = surface.displayedInk
    widthPreview?.thickness = surface.penWidth
    widthPreview?.needsDisplay = true
  }

  @objc private func changeWidth(_ sender: NSSlider) {
    surface.penWidth = sender.doubleValue
    syncInkUI()
  }
  @objc private func undoOnCanvas() {
    surface.finishEditing()
    surface.undo(nil)
    focusCanvas()
  }
  @objc private func redoOnCanvas() {
    surface.finishEditing()
    surface.redo(nil)
    focusCanvas()
  }
  @objc private func zoomOut() { surface.zoomBy(1 / 1.2) }
  @objc private func zoomIn() { surface.zoomBy(1.2) }
  @objc private func saveCurrentNote() { onSaveNote?() }
  @objc private func returnToRegularNote() { if allowsReturnToNote { onReturnToNote?() } }
  @objc private func resetZoom() { surface.zoomBy(1 / surface.viewport.zoom) }
  @objc private func zoomToContents() { surface.fitContents() }
}

/// A native canvas popover inherits the canvas contrast, not the application's theme.
struct CanvasPopoverStyle {
  let dark: Bool

  init(dark: Bool) { self.dark = dark }

  init(defaults: UserDefaults, windowAppearance: NSAppearance) {
    var resolvedDark = false
    windowAppearance.performAsCurrentDrawingAppearance {
      let ink = FreeCanvasAppearance.foreground(defaults).usingColorSpace(.sRGB)
      resolvedDark = (ink?.redComponent ?? 0) > 0.5
    }
    dark = resolvedDark
  }

  var titleInk: NSColor { NSColor(white: dark ? 0.88 : 0.23, alpha: 1) }
  var panelBackground: NSColor {
    dark ? NSColor(srgbRed: 0.135, green: 0.135, blue: 0.145, alpha: 1)
      : NSColor(srgbRed: 0.98, green: 0.98, blue: 0.985, alpha: 1)
  }

  func makePanel(width: CGFloat, height: CGFloat) -> (NSPopover, NSView) {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let panel = NSPopover()
    panel.behavior = .transient
    panel.appearance = appearance
    let backing = NSView(frame: CGRect(x: 0, y: 0, width: width, height: height))
    backing.appearance = appearance
    backing.wantsLayer = true
    backing.layer?.backgroundColor = panelBackground.cgColor
    let controller = NSViewController()
    controller.view = backing
    panel.contentViewController = controller
    panel.contentSize = backing.frame.size
    return (panel, backing)
  }

  static let suggestedInks: [(title: String, color: NSColor)] = [
    ("Белый", .white), ("Чёрный", .black),
    ("Фиолетовый", .systemPurple), ("Синий", .systemBlue), ("Бирюзовый", .systemTeal),
    ("Зелёный", .systemGreen), ("Оранжевый", .systemOrange), ("Красный", .systemRed), ("Розовый", .systemPink)
  ]

  static func swatchOutline(_ color: NSColor) -> NSColor {
    guard let rgb = color.usingColorSpace(.sRGB) else { return NSColor(white: 0.52, alpha: 1) }
    let luminosity = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    return NSColor(white: luminosity > 0.5 ? 0.56 : 0.64, alpha: 1)
  }
}

private final class CanvasFloatingPanel: NSView {
  func apply(dark: Bool) {
    wantsLayer = true
    appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    layer?.backgroundColor = (dark
      ? NSColor(srgbRed: 0.135, green: 0.135, blue: 0.145, alpha: 1)
      : NSColor(srgbRed: 0.98, green: 0.98, blue: 0.985, alpha: 1)).cgColor
    layer?.borderColor = (dark
      ? NSColor(white: 1, alpha: 0.09)
      : NSColor(white: 0, alpha: 0.10)).cgColor
    layer?.borderWidth = 0.5
    layer?.cornerRadius = 11
    layer?.shadowColor = NSColor.black.cgColor
    layer?.shadowOpacity = dark ? 0.10 : 0.07
    layer?.shadowRadius = 2
    layer?.shadowOffset = CGSize(width: 0, height: -1)
  }
}

private final class CanvasToolButton: NSButton {
  var selectedFill = NSColor.controlAccentColor.withAlphaComponent(0.20) { didSet { needsDisplay = true } }
  var picked = false { didSet { needsDisplay = true } }
  private var hovering = false
  private var hoverTracking: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTracking { removeTrackingArea(hoverTracking) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    hoverTracking = area; addTrackingArea(area)
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let look = ModernControlColors(self)
    let hover = hovering && window?.isKeyWindow == true && NSApp.isActive
    let background = picked ? selectedFill : isEnabled && isHighlighted ? look.pressed : isEnabled && hover ? look.hover : .clear
    if background.alphaComponent > 0 {
      (ModernPalette.reduceTransparency ? ModernPalette.opaqueTint(background, over: look.surface) : background).setFill()
      let width = min(max(0, bounds.width - 4), max(28, title.isEmpty ? 28 : bounds.width - 4))
      let height = min(28, bounds.height - 4)
      NSBezierPath(roundedRect: NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height), xRadius: 7, yRadius: 7).fill()
    }
    super.draw(dirtyRect)
  }
}

private final class CanvasToolDivider: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    bounds.fill()
  }
}

private final class CanvasWidthPreview: NSView {
  var ink = NSColor.labelColor
  var thickness = 3.0

  override func draw(_ dirtyRect: NSRect) {
    let mark = NSBezierPath()
    mark.move(to: CGPoint(x: 4, y: bounds.midY))
    mark.line(to: CGPoint(x: bounds.width - 4, y: bounds.midY))
    mark.lineCapStyle = .round
    mark.lineWidth = min(9, max(1, thickness * 0.65))
    ink.setStroke()
    mark.stroke()
  }
}

private enum CanvasLockSelection { case empty, unlocked, locked, mixed }

// AppKit coalesces native text edits in groups opened by the event loop.
// Canvas object undo uses manual groups, so an inline editor must not inherit it.
private final class FreeCanvasTextEditor: NSTextView {
  private let textHistory = UndoManager()
  override var undoManager: UndoManager? { textHistory }
}

/// A text object's world geometry is derived from its real content, not a
/// fixed editor rectangle. Font, paragraph style and padding are shared by the
/// live NSTextView, selection/hit-testing and the persisted drawing.
enum FreeCanvasTextLayout {
  static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
  static let minSize = 6.0
  static let maxSize = 300.0

  static func pointSize(_ row: FreeCanvasObject) -> Double {
    row.width.isFinite ? min(maxSize, max(minSize, row.width)) : 16
  }

  static func font(_ row: FreeCanvasObject, factor: Double = 1) -> NSFont {
    let style = row.textStyle ?? FreeCanvasTextStyle()
    let size = max(0.1, pointSize(row) * factor)
    let manager = NSFontManager.shared
    var traits: NSFontTraitMask = []
    if style.bold == true { traits.insert(.boldFontMask) }
    if style.italic == true { traits.insert(.italicFontMask) }
    if let family = style.family, let font = manager.font(withFamily: family, traits: traits,
                                                          weight: style.bold == true ? 9 : 5, size: size) {
      return font
    }
    let system = NSFont.systemFont(ofSize: size, weight: style.bold == true ? .bold : .regular)
    return style.italic == true ? manager.convert(system, toHaveTrait: .italicFontMask) : system
  }

  static func alignment(_ row: FreeCanvasObject) -> NSTextAlignment {
    switch row.textStyle?.alignment ?? .leading {
    case .leading: return .left
    case .center: return .center
    case .trailing: return .right
    }
  }

  static func padding(_ row: FreeCanvasObject, factor: Double = 1) -> CGSize {
    let scale = pointSize(row) / 16 * factor
    return CGSize(width: 4 * scale, height: 3 * scale)
  }

  static func color(_ row: FreeCanvasObject, defaults: UserDefaults) -> NSColor {
    if row.textStyle?.usesObjectInk == true, let color = FreeCanvasInk.color(row.rgba) { return color }
    return FreeCanvasAppearance.foreground(defaults)
  }

  static func attributes(_ row: FreeCanvasObject, defaults: UserDefaults, factor: Double = 1) -> [NSAttributedString.Key: Any] {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment(row)
    return [.font: font(row, factor: factor), .foregroundColor: color(row, defaults: defaults), .paragraphStyle: paragraph]
  }

  static func bounds(_ row: FreeCanvasObject, editing: Bool = false) -> CGRect {
    let rowFont = font(row)
    let padding = padding(row)
    let scale = pointSize(row) / 16
    // Preserve explicit line breaks; cap excessively long unbroken lines at
    // a generous world-width that scales with the font. No minimum 240pt box.
    let widest = row.text.components(separatedBy: .newlines).reduce(CGFloat.zero) {
      max($0, ($1 as NSString).size(withAttributes: [.font: rowFont]).width)
    }
    let width = min(1200 * scale, max((editing ? 36 : 1) * scale,
                                      ceil(widest + (editing ? 3 : 1) * scale)))
    let content = row.text.isEmpty ? " " : row.text + (row.text.hasSuffix("\n") ? " " : "")
    let measured = (content as NSString).boundingRect(with: CGSize(width: width, height: 1_000_000),
      options: options, attributes: [.font: rowFont]).height
    let lineHeight = rowFont.ascender - rowFont.descender + rowFont.leading
    return CGRect(origin: row.frame.origin,
      size: CGSize(width: width + 2 * padding.width,
                   height: ceil(max(lineHeight, measured)) + 2 * padding.height))
  }
}

private final class FreeCanvasSurface: NSView, NSTextViewDelegate {
  private enum Gesture {
    case ink
    case erase(FreeCanvasDocument)
    case lasso(Set<UUID>)
    case move(FreeCanvasDocument, CGPoint)
    case moveFromInterior(FreeCanvasDocument, CGPoint, clickTarget: UUID?)
    case resize(FreeCanvasDocument, CGRect, CGPoint)
    case pan(CGPoint, CGPoint, deselectOnClick: Bool)
    case panFromBlank(CGPoint, CGPoint)
  }

  private var document: FreeCanvasDocument
  var documentSnapshot: FreeCanvasDocument { document }
  private(set) var viewport: FreeCanvasViewport
  private let defaults: UserDefaults
  private let onChange: (FreeCanvasDocument) -> Void
  private let onViewport: (FreeCanvasViewport) -> Void
  private let importImage: (Data) throws -> (id: UUID, size: CGSize)
  private let loadImage: (UUID) -> NSImage?
  private let loadImageData: (UUID) -> Data?
  private let cachedImages = NSCache<NSUUID, NSImage>()
  private let dragTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .init("public.jpeg")]
  private let imageSizeLimit = 64 * 1024 * 1024
  private let promiseQueue = OperationQueue()
  var onTool: ((FreeCanvasShortcut) -> Void)?
  var onZoom: ((Double) -> Void)?
  var onLockSelection: ((CanvasLockSelection) -> Void)?
  var onTextDraftChange: (() -> Void)?
  var onUnchangedDraftFinished: (() -> Void)?
  var ink: NSColor { FreeCanvasInk.color(FreeCanvasInk.remembered(defaults) ?? FreeCanvasInk.initial) ?? .systemPurple }
  private var defaultTextStyle = FreeCanvasTextStyle()
  private var defaultTextSize = 16.0
  private var editableTextSelection: [FreeCanvasObject] {
    document.objects.filter { selected.contains($0.id) && !$0.isLocked && $0.kind == .text }
  }
  private var editableInkSelection: [FreeCanvasObject] {
    document.objects.filter { selected.contains($0.id) && !$0.isLocked && $0.kind != .image }
  }
  var hasEditableTextSelection: Bool { !editableTextSelection.isEmpty || editing != nil }
  var hasEditableInkSelection: Bool { !editableInkSelection.isEmpty || editing != nil }
  var currentTextSize: Double { (editableTextSelection.first ?? editing).map(FreeCanvasTextLayout.pointSize) ?? defaultTextSize }
  var currentTextStyle: FreeCanvasTextStyle {
    if let row = editableTextSelection.first ?? editing { return row.textStyle ?? FreeCanvasTextStyle() }
    var style = defaultTextStyle
    style.usesObjectInk = !FreeCanvasInk.textUsesTheme(defaults)
    return style
  }
  var currentTextInk: NSColor {
    if let row = editableTextSelection.first ?? editing { return FreeCanvasTextLayout.color(row, defaults: defaults) }
    return FreeCanvasInk.textUsesTheme(defaults) ? FreeCanvasAppearance.foreground(defaults) : ink
  }
  var displayedInk: NSColor {
    guard let first = editableInkSelection.first ?? editing else { return ink }
    if first.kind == .text { return FreeCanvasTextLayout.color(first, defaults: defaults) }
    return FreeCanvasInk.color(first.rgba) ?? ink
  }

  func chooseInk(_ color: NSColor, textOnly: Bool = false) {
    guard let values = FreeCanvasInk.rgba(color) else { return }
    finishEditing()
    defaults.set(values, forKey: FreeCanvasInk.lastKey)
    defaults.set(false, forKey: FreeCanvasInk.themeTextKey)
    let previous = document
    for i in document.objects.indices where selected.contains(document.objects[i].id) && !document.objects[i].isLocked {
      let kind = document.objects[i].kind
      guard kind != .image, !textOnly || kind == .text else { continue }
      document.objects[i].rgba = values
      if kind == .text {
        var style = document.objects[i].textStyle ?? FreeCanvasTextStyle()
        style.usesObjectInk = true
        document.objects[i].textStyle = style
      }
    }
    commit(previous)
  }

  func useThemeTextColor() {
    defaults.set(true, forKey: FreeCanvasInk.themeTextKey)
    formatText { $0.usesObjectInk = false }
  }

  func formatText(size: Double? = nil, _ mutate: (inout FreeCanvasTextStyle) -> Void) {
    finishEditing()
    mutate(&defaultTextStyle)
    let validSize = size.flatMap { $0.isFinite ? min(FreeCanvasTextLayout.maxSize, max(FreeCanvasTextLayout.minSize, $0)) : nil }
    if let validSize { defaultTextSize = validSize }
    let previous = document
    for i in document.objects.indices where selected.contains(document.objects[i].id)
      && document.objects[i].kind == .text && !document.objects[i].isLocked {
      var row = document.objects[i]
      var style = row.textStyle ?? FreeCanvasTextStyle()
      mutate(&style)
      row.textStyle = style
      if let validSize { row.width = validSize }
      row.frame.size = FreeCanvasTextLayout.bounds(row).size
      document.objects[i] = row
    }
    commit(previous)
  }

  private func newText(at origin: CGPoint, text: String = "") -> FreeCanvasObject {
    var row = FreeCanvasObject(kind: .text)
    row.frame.origin = origin
    row.width = defaultTextSize
    row.text = text
    var style = defaultTextStyle
    style.usesObjectInk = !FreeCanvasInk.textUsesTheme(defaults)
    row.textStyle = style
    row.rgba = FreeCanvasInk.remembered(defaults) ?? FreeCanvasInk.initial
    row.frame.size = FreeCanvasTextLayout.bounds(row).size
    return row
  }

  var selectedTable: FreeCanvasObject? {
    guard selected.count == 1 else { return nil }
    return document.objects.first { selected.contains($0.id) && $0.kind == .table && !$0.isLocked }
  }

  func applyTable(rows: Int, columns: Int, editingID: UUID?) {
    finishEditing()
    let previous = document
    if let editingID {
      guard let index = document.objects.firstIndex(where: { $0.id == editingID && !$0.isLocked }),
            let old = document.objects[index].table else { return }
      document.objects[index].table = old.resizing(rows: rows, columns: columns)
      document.objects[index].frame.size.width = max(document.objects[index].frame.width,
        FreeCanvasTable.minimumCellWidth * CGFloat(columns))
      document.objects[index].frame.size.height = max(document.objects[index].frame.height,
        FreeCanvasTable.minimumCellHeight * CGFloat(rows))
      selected = [editingID]
    } else {
      var row = FreeCanvasObject(kind: .table)
      row.table = FreeCanvasTable(rows: rows, columns: columns)
      row.rgba = FreeCanvasInk.remembered(defaults) ?? FreeCanvasInk.initial
      let center = world(CGPoint(x: bounds.midX, y: bounds.midY))
      let size = CGSize(width: max(CGFloat(columns) * FreeCanvasTable.minimumCellWidth,
                                   min(CGFloat(columns) * 112, bounds.width * 0.65 / viewport.zoom)),
                        height: max(CGFloat(rows) * FreeCanvasTable.minimumCellHeight,
                                    min(CGFloat(rows) * 44, bounds.height * 0.65 / viewport.zoom)))
      row.frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                         width: max(1, size.width), height: max(1, size.height))
      document.objects.append(row)
      document.version = 3
      selected = [row.id]
    }
    pick(.select)
    commit(previous)
  }

  var penWidth = 3.0
  var activeShape: FreeCanvasShape = .rectangle
  var shapeFilled = false
  private var tool: FreeCanvasShortcut = .select
  private var selected = Set<UUID>() {
    didSet { if selected != oldValue { updateLockAction() } }
  }

  private var lockSelection: CanvasLockSelection {
    var hasLocked = false, hasUnlocked = false
    for row in document.objects where selected.contains(row.id) {
      if row.isLocked { hasLocked = true } else { hasUnlocked = true }
      if hasLocked && hasUnlocked { return .mixed }
    }
    return hasLocked ? .locked : hasUnlocked ? .unlocked : .empty
  }

  var contextualLockFrame: CGRect? {
    guard contextualLockState != .empty else { return nil }
    return selectionBounds().map { screen($0) }
  }

  private var contextualLockState: CanvasLockSelection {
    let state = lockSelection
    if tool == .lock && (state == .unlocked || state == .locked) { return state }
    return tool == .select && state == .locked ? .locked : .empty
  }

  private func updateLockAction() {
    onLockSelection?(contextualLockState)
  }

  private var gesture: Gesture?
  private var draggedSelectionInterior = false
  private var draggedBlankCanvas = false
  private var draftStroke: FreeCanvasObject?
  private var polygon: [CGPoint] = []
  private var lastErasePoint: CGPoint?
  private var editor: NSTextView?
  private var editing: FreeCanvasObject?
  private var editingTableCell: Int?
  private let history = UndoManager()
  private let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override var undoManager: UndoManager? { history }
  var onBlankDoubleClick: (() -> Void)?
  private let minZoom = 0.01
  private let maxZoom = 5.0

  init(document: FreeCanvasDocument, viewport: FreeCanvasViewport, defaults: UserDefaults,
       onChange: @escaping (FreeCanvasDocument) -> Void,
       onViewport: @escaping (FreeCanvasViewport) -> Void,
       importImage: @escaping (Data) throws -> (id: UUID, size: CGSize) = { _ in
         throw CocoaError(.featureUnsupported)
       }, loadImage: @escaping (UUID) -> NSImage? = { _ in nil },
       loadImageData: @escaping (UUID) -> Data? = { _ in nil }) {
    self.document = document
    self.viewport = viewport
    self.defaults = defaults
    self.onChange = onChange
    self.onViewport = onViewport
    self.importImage = importImage
    self.loadImage = loadImage
    self.loadImageData = loadImageData
    super.init(frame: .zero)
    registerForDraggedTypes(dragTypes + NSFilePromiseReceiver.readableDraggedTypes.map {
      NSPasteboard.PasteboardType(rawValue: $0)
    })
    promiseQueue.maxConcurrentOperationCount = 1
    cachedImages.countLimit = 24
    cachedImages.totalCostLimit = 64 * 1024 * 1024
    self.viewport.zoom = viewport.zoom.isFinite ? min(max(viewport.zoom, minZoom), maxZoom) : 1
    if !viewport.offset.x.isFinite || !viewport.offset.y.isFinite { self.viewport.offset = .zero }
    history.groupsByEvent = false
    history.levelsOfUndo = 40
    setAccessibilityElement(true)
    setAccessibilityLabel("Доска")
    NotificationCenter.default.addObserver(self, selector: #selector(canvasAppearanceChanged),
      name: FreeCanvasAppearance.notification, object: nil)
  }

  required init?(coder: NSCoder) { nil }

  @objc private func canvasAppearanceChanged() {
    editor?.backgroundColor = FreeCanvasAppearance.background(defaults)
    if let editing { editor?.textColor = editing.kind == .table ? FreeCanvasAppearance.foreground(defaults) : FreeCanvasTextLayout.color(editing, defaults: defaults) }
    needsDisplay = true
  }

  private func world(_ p: CGPoint) -> CGPoint {
    CGPoint(x: (p.x - viewport.offset.x) / viewport.zoom,
            y: (p.y - viewport.offset.y) / viewport.zoom)
  }
  private func screen(_ p: CGPoint) -> CGPoint {
    CGPoint(x: p.x * viewport.zoom + viewport.offset.x,
            y: p.y * viewport.zoom + viewport.offset.y)
  }
  private func screen(_ rect: CGRect) -> CGRect {
    CGRect(origin: screen(rect.origin),
           size: CGSize(width: rect.width * viewport.zoom, height: rect.height * viewport.zoom))
  }

  func pick(_ newTool: FreeCanvasShortcut) {
    heldTool = nil
    pendingToolRestore = nil
    finishEditing()
    showTool(newTool, focusCanvas: true)
  }

  private func showTool(_ newTool: FreeCanvasShortcut, focusCanvas: Bool) {
    tool = newTool
    if tool != .lock {
      selected.subtract(document.objects.lazy.filter(\.isLocked).map(\.id))
    }
    onTool?(tool)
    updateLockAction()
    if focusCanvas { window?.makeFirstResponder(self) }
    window?.invalidateCursorRects(for: self)
    if let window, let content = window.contentView {
      let point = window.mouseLocationOutsideOfEventStream
      let inParent = content.superview?.convert(point, from: nil) ?? point
      if content.hitTest(inParent) === self { activeCursor.set() }
    }
    needsDisplay = true
  }

  private var spacePanHeld = false
  private enum ToolInput: Equatable {
    case key(UInt16), mouse(Int)
  }
  private var heldTool: (input: ToolInput, previous: FreeCanvasShortcut)?
  private var pendingToolRestore: FreeCanvasShortcut?

  private func beginToolShortcut(_ newTool: FreeCanvasShortcut, input: ToolInput) {
    guard editing == nil, gesture == nil, !spacePanHeld else { return }
    switch FreeCanvasShortcutMode.current(defaults) {
    case .toggle:
      pick(newTool)
    case .hold:
      guard heldTool == nil else { return }
      heldTool = (input, tool)
      showTool(newTool, focusCanvas: true)
    }
  }

  @discardableResult
  private func endToolShortcut(_ input: ToolInput? = nil) -> Bool {
    guard let heldTool, input == nil || heldTool.input == input else { return false }
    self.heldTool = nil
    pendingToolRestore = heldTool.previous
    restoreToolAfterGesture()
    return true
  }

  private func restoreToolAfterGesture() {
    guard gesture == nil, let previous = pendingToolRestore else { return }
    pendingToolRestore = nil
    // Release must not steal focus or commit text if the held tool opened an editor.
    showTool(previous, focusCanvas: false)
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if let window {
      NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
    }
    resetHeldInputs()
    super.viewWillMove(toWindow: newWindow)
    if let newWindow {
      NotificationCenter.default.addObserver(self, selector: #selector(canvasWindowResignedKey(_:)),
        name: NSWindow.didResignKeyNotification, object: newWindow)
    }
  }

  @objc private func canvasWindowResignedKey(_ notification: Notification) {
    resetHeldInputs()
  }

  private func resetHeldInputs() {
    setSpacePan(false)
    // Focus can leave before mouseUp arrives; never leave a temporary tool stuck.
    endToolShortcut()
    if let previous = pendingToolRestore {
      pendingToolRestore = nil
      showTool(previous, focusCanvas: false)
    }
  }

  private var boardTracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = boardTracking { removeTrackingArea(old) }
    let area = NSTrackingArea(rect: .zero,
      options: [.inVisibleRect, .activeInKeyWindow, .cursorUpdate, .mouseEnteredAndExited, .mouseMoved],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    boardTracking = area
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    addCursorRect(visibleRect, cursor: activeCursor)
  }

  override func cursorUpdate(with event: NSEvent) { updateCanvasCursor(for: event) }
  override func mouseEntered(with event: NSEvent) { updateCanvasCursor(for: event) }
  override func mouseMoved(with event: NSEvent) { updateCanvasCursor(for: event) }

  private func updateCanvasCursor(for event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    guard visibleRect.contains(point), let window, let content = window.contentView else { return }
    let inParent = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
    guard let hit = content.hitTest(inParent) else { return }
    if let editor, hit === editor || hit.isDescendant(of: editor) {
      NSCursor.iBeam.set()
    } else if hit === self {
      if tool == .select, lockSelection == .unlocked, !spacePanHeld, let rect = selectionBounds(), isResizeHandle(rect, near: point),
         #available(macOS 15.0, *) {
        NSCursor.frameResize(position: .bottomRight, directions: .all).set()
      } else {
        activeCursor.set()
      }
    }
  }

  private var activeCursor: NSCursor {
    if case .pan = gesture { return .closedHand }
    if case .panFromBlank = gesture, draggedBlankCanvas { return .closedHand }
    if spacePanHeld { return .openHand }
    switch tool {
    case .select: return .arrow
    case .hand: return .openHand
    case .eraser: return Self.eraserCursor
    default: return Self.targetCursor
    }
  }

  private static let targetCursor = makeTargetCursor(eraser: false)
  private static let eraserCursor = makeTargetCursor(eraser: true)

  private static func makeTargetCursor(eraser: Bool) -> NSCursor {
    let image = NSImage(size: CGSize(width: 15, height: 15), flipped: true) { _ in
      let targeting = NSBezierPath()
      if eraser {
        targeting.appendOval(in: CGRect(x: 2, y: 2, width: 10, height: 10))
      } else {
        for (a, b) in [(CGPoint(x: 1.5, y: 7), CGPoint(x: 4.5, y: 7)),
                       (CGPoint(x: 9.5, y: 7), CGPoint(x: 12.5, y: 7)),
                       (CGPoint(x: 7, y: 1.5), CGPoint(x: 7, y: 4.5)),
                       (CGPoint(x: 7, y: 9.5), CGPoint(x: 7, y: 12.5))] {
          targeting.move(to: a); targeting.line(to: b)
        }
      }
      targeting.lineCapStyle = .round
      NSColor.white.setStroke(); targeting.lineWidth = 2.7; targeting.stroke()
      NSColor.black.setStroke(); targeting.lineWidth = 1.15; targeting.stroke()
      NSColor.black.setFill()
      NSBezierPath(ovalIn: CGRect(x: 6.35, y: 6.35, width: 1.3, height: 1.3)).fill()
      return true
    }
    return NSCursor(image: image, hotSpot: CGPoint(x: 7, y: 7))
  }

  func zoomBy(_ factor: Double, around anchor: CGPoint? = nil) {
    let pivot = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
    let position = world(pivot)
    viewport.zoom = min(maxZoom, max(minZoom, viewport.zoom * factor))
    viewport.offset = CGPoint(x: pivot.x - position.x * viewport.zoom,
                              y: pivot.y - position.y * viewport.zoom)
    onZoom?(viewport.zoom)
    viewportMoved()
  }

  func fitContents() {
    finishEditing()
    var combined = CGRect.null
    for object in document.objects { combined = combined.union(objectBounds(object)) }
    guard !combined.isNull, combined.midX.isFinite, combined.midY.isFinite else {
      viewport = FreeCanvasViewport()
      viewportMoved()
      return
    }
    // Reserve room beside the tools and below the artwork for the zoom controls.
    let available = CGRect(x: 80, y: 28, width: max(1, bounds.width - 105),
                           height: max(1, bounds.height - 89))
    viewport.zoom = max(minZoom, min(2, available.width / max(1, combined.width),
                                    available.height / max(1, combined.height)))
    viewport.offset = CGPoint(x: available.midX - combined.midX * viewport.zoom,
                              y: available.midY - combined.midY * viewport.zoom)
    viewportMoved()
  }

  private func viewportMoved() {
    positionEditor()
    needsDisplay = true
    onViewport(viewport)
    updateLockAction()
  }

  override func scrollWheel(with event: NSEvent) {
    if event.modifierFlags.contains(.command) {
      zoomBy(exp(event.scrollingDeltaY * 0.018), around: convert(event.locationInWindow, from: nil))
    } else {
      viewport.offset.x += event.scrollingDeltaX
      viewport.offset.y += event.scrollingDeltaY
      viewportMoved()
    }
  }

  override func magnify(with event: NSEvent) {
    zoomBy(max(0.1, 1 + event.magnification), around: convert(event.locationInWindow, from: nil))
  }

  override func keyDown(with event: NSEvent) {
    if performClipboardShortcut(event) { return }
    let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
    let key = NotesApp.shortcutCharacter(keyCode: UInt32(event.keyCode)) ?? typed
    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
    if mods == .command {
      if key == "=" || key == "+" { zoomBy(1.2); return }
      if key == "-" { zoomBy(1 / 1.2); return }
      if key == "0" { zoomBy(1 / viewport.zoom); return }
      if key == "z" { history.undo(); return }
    }
    if mods == [.command, .shift] && key == "z" { history.redo(); return }
    if mods.isEmpty {
      if event.keyCode == 49 || key == " " {
        if gesture == nil { setSpacePan(true) }
        return
      }
      if event.keyCode == 51 || event.keyCode == 117 { deleteSelection(); return }
      if event.keyCode == 53 { selected = []; needsDisplay = true; return }
      // Honor explicitly recorded letters on the active layout, then try the
      // physical key on the Latin layout (e.g. the Russian letter on the P key).
      let shortcuts = FreeCanvasShortcut.allCases
      let match = shortcuts.first { !typed.isEmpty && $0.binding(defaults) == typed }
        ?? shortcuts.first { !key.isEmpty && $0.binding(defaults) == key }
      if let match {
        if !event.isARepeat { beginToolShortcut(match, input: .key(event.keyCode)) }
        return
      }
    }
    super.keyDown(with: event)
  }

  override func keyUp(with event: NSEvent) {
    if endToolShortcut(.key(event.keyCode)) { return }
    if event.keyCode == 49 || event.charactersIgnoringModifiers == " " {
      setSpacePan(false)
      return
    }
    super.keyUp(with: event)
  }

  override func resignFirstResponder() -> Bool {
    guard super.resignFirstResponder() else { return false }
    resetHeldInputs()
    return true
  }

  private func setSpacePan(_ enabled: Bool) {
    guard spacePanHeld != enabled else { return }
    spacePanHeld = enabled
    window?.invalidateCursorRects(for: self)
    if let window, let content = window.contentView {
      let point = window.mouseLocationOutsideOfEventStream
      let inParent = content.superview?.convert(point, from: nil) ?? point
      if content.hitTest(inParent) === self { activeCursor.set() }
    }
  }

  override func otherMouseDown(with event: NSEvent) {
    guard editing == nil, gesture == nil, !spacePanHeld,
      let binding = FreeCanvasShortcut.mouseBinding(for: event),
      let match = FreeCanvasShortcut.allCases.first(where: { $0.binding(defaults) == binding })
    else {
      super.otherMouseDown(with: event)
      return
    }
    beginToolShortcut(match, input: .mouse(event.buttonNumber))
  }

  override func otherMouseUp(with event: NSEvent) {
    if endToolShortcut(.mouse(event.buttonNumber)) { return }
    super.otherMouseUp(with: event)
  }

  override func deleteBackward(_ sender: Any?) { deleteSelection() }
  override func deleteForward(_ sender: Any?) { deleteSelection() }
  @objc func undo(_ sender: Any?) { history.undo() }
  @objc func redo(_ sender: Any?) { history.redo() }
  override func selectAll(_ sender: Any?) {
    selected = Set(document.objects.lazy.filter { !$0.isLocked }.map(\.id))
    pick(.select)
  }

  private struct ClipboardSelection: Codable {
    let version: Int
    let objects: [FreeCanvasObject]
    let images: [String: Data]
  }
  private static let clipboardType = NSPasteboard.PasteboardType("io.github.kip0vv.simplenotes.canvas-selection")
  private static let clipboardLimit = 64 * 1024 * 1024

  func performClipboardShortcut(_ event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
    guard mods == .command else { return false }
    let key = NotesApp.shortcutCharacter(keyCode: UInt32(event.keyCode))
      ?? event.charactersIgnoringModifiers?.lowercased()
    switch key {
    case "c": copy(nil)
    case "x": cut(nil)
    case "v": paste(nil)
    default: return false
    }
    return true
  }

  @objc func copy(_ sender: Any?) { _ = copySelection(to: .general) }
  @objc func cut(_ sender: Any?) {
    guard copySelection(to: .general) else { return }
    deleteSelection()
  }
  @objc func paste(_ sender: Any?) { _ = pasteContents(from: .general) }

  @discardableResult
  func copySelection(to pasteboard: NSPasteboard) -> Bool {
    let rows = document.objects.filter { selected.contains($0.id) && !$0.isLocked }
    guard !rows.isEmpty, rows.count <= 4096 else { return false }
    var assets: [String: Data] = [:]
    var byteCount = 0
    for row in rows where row.kind == .image {
      guard let id = row.imageID else { return false }
      if assets[id.uuidString] != nil { continue }
      guard let data = loadImageData(id), data.count <= Self.clipboardLimit / 2 - byteCount else { return false }
      byteCount += data.count
      assets[id.uuidString] = data
    }
    guard let data = try? JSONEncoder().encode(ClipboardSelection(version: 1, objects: rows, images: assets)),
          data.count <= Self.clipboardLimit else { return false }
    let item = NSPasteboardItem()
    guard item.setData(data, forType: Self.clipboardType) else { return false }
    let text = rows.compactMap { row -> String? in
      if row.kind == .text { return row.text }
      if let table = row.table, row.kind == .table {
        return (0..<table.rows).map { r in
          table.cells[(r * table.columns)..<((r + 1) * table.columns)].joined(separator: "\t")
        }.joined(separator: "\n")
      }
      return nil
    }.joined(separator: "\n")
    if !text.isEmpty { item.setString(text, forType: .string) }
    if rows.count == 1, let id = rows.first?.imageID, let data = assets[id.uuidString] {
      item.setData(data, forType: .png)
    }
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }

  private var pastePosition: CGPoint {
    let point = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    return point.flatMap { bounds.contains($0) ? $0 : nil } ?? CGPoint(x: bounds.midX, y: bounds.midY)
  }

  @discardableResult
  func pasteContents(from pasteboard: NSPasteboard) -> Bool {
    let point = pastePosition
    if let data = pasteboard.data(forType: Self.clipboardType) {
      return pasteSelection(data, at: point)
    }
    // A Finder app/file can advertise its icon as TIFF. Never treat a file
    // item's auxiliary bitmap or path label as the user's clipboard contents.
    if pasteboard.availableType(from: [.fileURL]) != nil {
      return acceptImages(from: pasteboard, at: point)
    }
    if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       text.utf8.count <= 1024 * 1024 {
      let origin = world(point)
      insertPastedObjects([newText(at: origin, text: text)])
      return true
    }
    return acceptImages(from: pasteboard, at: point)
  }

  private func pasteSelection(_ data: Data, at point: CGPoint) -> Bool {
    guard data.count <= Self.clipboardLimit,
      let payload = try? JSONDecoder().decode(ClipboardSelection.self, from: data), payload.version == 1,
      (1...4096).contains(payload.objects.count),
      payload.objects.allSatisfy({ row in
        row.kind != .table || (row.table != nil && row.frame.width > 0 && row.frame.height > 0 &&
          [row.frame.minX, row.frame.minY, row.frame.width, row.frame.height].allSatisfy(\.isFinite))
      }) else { return false }
    let bounds = payload.objects.reduce(CGRect.null) { $0.union(objectBounds($1)) }
    guard !bounds.isNull, [bounds.midX, bounds.midY, bounds.width, bounds.height].allSatisfy(\.isFinite) else { return false }
    let origin = world(point)
    let dx = origin.x - bounds.midX, dy = origin.y - bounds.midY
    let translate: (CGPoint) -> CGPoint = { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    var imported: [UUID: UUID] = [:]
    var rows: [FreeCanvasObject] = []
    do {
      for var row in payload.objects {
        row.id = UUID()
        row.locked = nil
        if row.kind == .image {
          guard let old = row.imageID, let bytes = payload.images[old.uuidString] else { return false }
          if let reusable = imported[old] { row.imageID = reusable }
          else if loadImage(old) != nil { row.imageID = old; imported[old] = old }
          else {
            let fresh = try importImage(bytes).id
            row.imageID = fresh
            imported[old] = fresh
          }
        }
        if row.kind == .text || row.kind == .image || row.kind == .table { row.frame.origin = translate(row.frame.origin) }
        else { row.points = row.points.map(translate); row.transformContour(translate) }
        rows.append(row)
      }
    } catch { showImportError(error); return false }
    insertPastedObjects(rows)
    return true
  }

  private func insertPastedObjects(_ rows: [FreeCanvasObject]) {
    finishEditing()
    let previous = document
    document.objects.append(contentsOf: rows)
    if rows.contains(where: { $0.kind == .table }) { document.version = 3 }
    else if rows.contains(where: { $0.cutContour != nil }) { document.version = max(2, document.version) }
    selected = Set(rows.map(\.id))
    pick(.select)
    commit(previous)
  }

  @discardableResult
  func pasteImage(from pasteboard: NSPasteboard) -> Bool {
    acceptImages(from: pasteboard, at: pastePosition)
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    canImport(sender.draggingPasteboard) ? [.copy] : []
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    canImport(sender.draggingPasteboard) ? [.copy] : []
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    let point = convert(sender.draggingLocation, from: nil)
    if acceptImages(from: sender.draggingPasteboard, at: point) { return true }
    return receivePromisedImages(from: sender.draggingPasteboard, at: point)
  }

  private func imageFileURLs(_ board: NSPasteboard) -> [URL] {
    let files = board.readObjects(forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return files.filter { url in
      url.isFileURL && (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true)
    }
  }

  private func imagePromises(_ board: NSPasteboard) -> [NSFilePromiseReceiver] {
    guard board.availableType(from: NSFilePromiseReceiver.readableDraggedTypes.map({
      NSPasteboard.PasteboardType(rawValue: $0)
    })) != nil else { return [] }
    let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
      as? [NSFilePromiseReceiver] ?? []
    return promises.filter { receiver in
      !receiver.fileTypes.isEmpty && receiver.fileTypes.allSatisfy { UTType($0)?.conforms(to: .image) == true }
    }
  }

  private func canImport(_ board: NSPasteboard) -> Bool {
    !imageFileURLs(board).isEmpty || board.availableType(from: Array(dragTypes.dropFirst())) != nil
      || !imagePromises(board).isEmpty
  }

  private func receivePromisedImages(from board: NSPasteboard, at point: CGPoint) -> Bool {
    let promises = imagePromises(board)
    guard !promises.isEmpty else { return false }
    let folder: CanvasPromisedImageFolder
    do { folder = try CanvasPromisedImageFolder() }
    catch { showImportError(error); return false }
    let center = world(point)
    let limit = imageSizeLimit
    for (index, receiver) in promises.enumerated() {
      let delta = Double(index) * 16 / viewport.zoom
      let placement = CGPoint(x: center.x + delta, y: center.y + delta)
      receiver.receivePromisedFiles(atDestination: folder.url, options: [:], operationQueue: promiseQueue) {
        [weak self, folder] url, error in
        // Keep the staging folder alive until AppKit has finished its coordinated read.
        let result: Result<Data, Error> = Result {
          if let error { throw error }
          let target = url.standardizedFileURL.resolvingSymlinksInPath()
          guard target.deletingLastPathComponent() == folder.url.resolvingSymlinksInPath(),
                UTType(filenameExtension: target.pathExtension)?.conforms(to: .image) == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
          }
          let values = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
          guard values.isRegularFile == true, let count = values.fileSize, count > 0 else {
            throw CocoaError(.fileReadCorruptFile)
          }
          guard count <= limit else { throw Self.tooLargeImageError() }
          return try Data(contentsOf: target)
        }
        DispatchQueue.main.async { [weak self] in
          guard let self, self.window != nil else { return }
          do {
            self.finishEditing()
            let row = try self.importedObject(result.get(), centeredAt: placement)
            let before = self.document
            self.document.objects.append(row)
            self.selected = [row.id]
            self.pick(.select)
            self.commit(before)
          } catch { self.showImportError(error) }
        }
      }
    }
    return true
  }

  private static func tooLargeImageError() -> NSError {
    NSError(domain: "SimpleNotes.Canvas", code: 4, userInfo: [
      NSLocalizedDescriptionKey: "Размер исходного изображения должен быть не больше 64 МБ."
    ])
  }

  private func showImportError(_ error: Error) {
    if let window, window.attachedSheet == nil { NSAlert(error: error).beginSheetModal(for: window) }
  }

  private func importedObject(_ bytes: Data, centeredAt worldPoint: CGPoint) throws -> FreeCanvasObject {
    guard !bytes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    guard bytes.count <= imageSizeLimit else { throw Self.tooLargeImageError() }
    let asset = try importImage(bytes)
    guard asset.size.width.isFinite, asset.size.height.isFinite,
          asset.size.width > 0, asset.size.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
    let maxWidth = min(420, max(80, bounds.width * 0.62)) / viewport.zoom
    let maxHeight = min(340, max(80, bounds.height * 0.62)) / viewport.zoom
    let scale = min(1, maxWidth / asset.size.width, maxHeight / asset.size.height)
    let size = CGSize(width: asset.size.width * scale, height: asset.size.height * scale)
    var row = FreeCanvasObject(kind: .image)
    row.imageID = asset.id
    row.frame = CGRect(x: worldPoint.x - size.width / 2, y: worldPoint.y - size.height / 2,
                       width: size.width, height: size.height)
    return row
  }

  @discardableResult
  private func acceptImages(from board: NSPasteboard, at point: CGPoint) -> Bool {
    let files = imageFileURLs(board)
    let binary = board.availableType(from: [.fileURL]) == nil
      ? board.availableType(from: Array(dragTypes.dropFirst())) : nil
    guard !files.isEmpty || binary != nil else { return false }
    finishEditing()
    let previous = document
    var placed = Set<UUID>()
    var firstError: Error?

    func place(_ bytes: Data) throws {
      let center = world(CGPoint(x: point.x + Double(placed.count) * 16, y: point.y + Double(placed.count) * 16))
      let row = try importedObject(bytes, centeredAt: center)
      document.objects.append(row)
      placed.insert(row.id)
    }

    for url in files {
      do {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else { continue }
        guard size <= imageSizeLimit else { throw Self.tooLargeImageError() }
        try place(Data(contentsOf: url, options: [.mappedIfSafe]))
      } catch { if firstError == nil { firstError = error } }
    }
    if placed.isEmpty, let type = binary, let bytes = board.data(forType: type) {
      do { try place(bytes) } catch { if firstError == nil { firstError = error } }
    }
    guard !placed.isEmpty else {
      if let error = firstError { showImportError(error) }
      return false
    }
    selected = placed
    pick(.select)
    commit(previous)
    return true
  }

  @discardableResult
  func applyLockSelection() -> Bool {
    let lock: Bool
    switch contextualLockState {
    case .unlocked: lock = true
    case .locked: lock = false
    case .empty, .mixed: return false
    }
    let previous = document
    for i in document.objects.indices where selected.contains(document.objects[i].id) {
      document.objects[i].locked = lock ? true : nil
    }
    commit(previous)
    window?.makeFirstResponder(self)
    return true
  }

  private func deleteSelection() {
    guard !selected.isEmpty else { return }
    let editable = Set(document.objects.lazy.filter { !$0.isLocked && self.selected.contains($0.id) }.map(\.id))
    guard !editable.isEmpty else { return }
    let previous = document
    document.objects.removeAll { editable.contains($0.id) }
    selected.subtract(editable)
    commit(previous)
  }

  private func commit(_ previous: FreeCanvasDocument) {
    needsDisplay = true
    updateLockAction()
    guard previous != document else { return }
    registerUndo(previous)
    onChange(document)
  }

  private func registerUndo(_ previous: FreeCanvasDocument) {
    let isReplay = history.isUndoing || history.isRedoing
    if !isReplay { history.beginUndoGrouping() }
    history.registerUndo(withTarget: self) { target in
      let current = target.document
      target.document = previous
      let selectable = previous.objects.lazy.filter { target.tool == .lock || !$0.isLocked }.map(\.id)
      target.selected.formIntersection(Set(selectable))
      target.updateLockAction()
      target.registerUndo(current)
      target.onChange(previous)
      target.needsDisplay = true
    }
    if !isReplay { history.endUndoGrouping() }
  }

  override func mouseDown(with event: NSEvent) {
    let local = convert(event.locationInWindow, from: nil)
    let p = world(local)
    finishEditing()
    window?.makeFirstResponder(self)
    let additive = event.modifierFlags.contains(.shift)
    let outsideSelection = !selected.isEmpty && (selectionBounds().map {
      !screen($0).insetBy(dx: -4, dy: -4).contains(local)
    } ?? true)
    if spacePanHeld || tool == .hand {
      // A click dismisses the selection. Moving the viewport does not.
      draggedBlankCanvas = false
      gesture = .pan(local, viewport.offset, deselectOnClick: outsideSelection && !additive)
      NSCursor.closedHand.set()
      return
    }
    switch tool {
    case .hand: break // Hand and Space use the same path above.
    case .pen, .shape:
      if outsideSelection && !additive { selected = [] }
      var stroke = FreeCanvasObject(kind: tool == .shape ? .shape : .stroke)
      stroke.points = tool == .shape ? [p, p] : [p]
      if tool == .shape {
        stroke.shape = activeShape
        stroke.filled = activeShape.supportsFill && shapeFilled
      }
      stroke.rgba = FreeCanvasInk.remembered(defaults) ?? FreeCanvasInk.initial
      stroke.width = penWidth
      draftStroke = stroke
      gesture = .ink
    case .text:
      if let row = hit(p, textOnly: true) { edit(row) }
      else { edit(newText(at: p)) }
    case .eraser:
      if outsideSelection && !additive { selected = [] }
      gesture = .erase(document)
      lastErasePoint = p
      erase(from: p, to: p)
    case .lasso:
      gesture = .lasso(additive ? selected : [])
      if !additive { selected = [] }
      polygon = [p]
    case .lock:
      if let row = hit(p, includeLocked: true) {
        if additive {
          if selected.contains(row.id) { selected.remove(row.id) } else { selected.insert(row.id) }
        } else { selected = [row.id] }
      } else if !additive { selected = [] }
    case .select:
      let clicked = hit(p)
      if clicked == nil, !additive, let row = hit(p, includeLocked: true), row.isLocked,
         selected.count < 2 || selectionBounds()?.contains(p) != true {
        selected = [row.id]
        gesture = nil
        break
      }
      if event.clickCount == 2, !additive, clicked == nil,
        !(lockSelection == .unlocked && (selectionBounds().map { isResizeHandle($0, near: local) } ?? false)) {
        gesture = nil
        selected = []
        onBlankDoubleClick?()
        break
      }
      if lockSelection == .locked && clicked != nil { selected = [] }
      if lockSelection == .unlocked, let rect = selectionBounds(), isResizeHandle(rect, near: local) {
        gesture = .resize(document, rect, p)
      } else if !additive, let rect = selectionBounds(), rect.contains(p),
                clicked == nil || (selected.count > 1 && clicked.map { !selected.contains($0.id) } == true) {
        // A short click still selects/deselects normally. A drag from the gap grabs the group.
        draggedSelectionInterior = false
        gesture = .moveFromInterior(document, p, clickTarget: clicked?.id)
      } else if let row = clicked {
        if row.kind == .text && event.clickCount == 2 { edit(row); break }
        if row.kind == .table && event.clickCount == 2,
           let cell = row.table?.cell(at: p, in: row.frame) { edit(row, tableCell: cell); break }
        if additive {
          if selected.contains(row.id) { selected.remove(row.id) } else { selected.insert(row.id) }
        } else if !selected.contains(row.id) { selected = [row.id] }
        if !selected.isEmpty { gesture = .move(document, p) }
      } else if !additive {
        if hit(p, includeLocked: true)?.isLocked == true {
          // A locked object cannot be selected, but it is not blank background.
          selected = []
          gesture = nil
        } else {
          draggedBlankCanvas = false
          gesture = .panFromBlank(local, viewport.offset)
        }
      }
    }
    needsDisplay = true
  }

  override func mouseDragged(with event: NSEvent) {
    let local = convert(event.locationInWindow, from: nil)
    let p = world(local)
    switch gesture {
    case .ink:
      if let shape = draftStroke?.shape, let first = draftStroke?.points.first {
        draftStroke?.points = [first, shape.end(from: first, to: p)]
      } else if let last = draftStroke?.points.last, hypot(last.x - p.x, last.y - p.y) >= 0.8 / viewport.zoom {
        draftStroke?.points.append(p)
      }
    case .erase:
      erase(from: lastErasePoint ?? p, to: p)
      lastErasePoint = p
    case .lasso:
      if let last = polygon.last, hypot(last.x - p.x, last.y - p.y) >= 2 / viewport.zoom {
        polygon.append(p)
      }
    case .move(let previous, let start):
      translateSelection(previous, dx: p.x - start.x, dy: p.y - start.y)
    case .moveFromInterior(let previous, let start, _):
      let dx = p.x - start.x, dy = p.y - start.y
      if draggedSelectionInterior || hypot(dx, dy) * viewport.zoom >= 3 {
        draggedSelectionInterior = true
        translateSelection(previous, dx: dx, dy: dy)
      }
    case .resize(let previous, let rect, let start):
      let delta = CGPoint(x: p.x - start.x, y: p.y - start.y)
      let w = max(rect.width, 3), h = max(rect.height, 3)
      var sx = min(20, max(0.08, 1 + delta.x / w))
      var sy = min(20, max(0.08, 1 + delta.y / h))
      let textScale = min(20, max(0.08, 1 + (delta.x * w + delta.y * h) / (w * w + h * h)))
      let proportional = event.modifierFlags.contains(.shift) || onlyTextSelected
      if proportional { sx = textScale; sy = textScale }
      func scaled(_ point: CGPoint) -> CGPoint {
        CGPoint(x: rect.minX + (point.x - rect.minX) * sx,
                y: rect.minY + (point.y - rect.minY) * sy)
      }
      transform(previous) { row in
        if row.kind != .text && row.kind != .image && row.kind != .table {
          row.points = row.points.map(scaled)
          row.transformContour(scaled)
          if abs(sx - sy) > 0.0001 {
            if row.shape == .square { row.shape = .rectangle }
            if row.shape == .circle { row.shape = .ellipse }
          }
          if proportional { row.width = max(0.15, row.width * sx) }
        } else if row.kind == .image || row.kind == .table {
          row.frame = CGRect(origin: scaled(row.frame.origin),
                             size: CGSize(width: max(row.table.map { FreeCanvasTable.minimumCellWidth * CGFloat($0.columns) } ?? 1, row.frame.width * sx),
                                          height: max(row.table.map { FreeCanvasTable.minimumCellHeight * CGFloat($0.rows) } ?? 1, row.frame.height * sy)))
        } else {
          row.frame.origin = scaled(row.frame.origin)
          // Text always scales its font proportionally; do not stretch glyphs
          // or leave a mostly-empty rectangle. A mixed selection can still
          // resize shapes/images independently along both axes.
          row.width = min(FreeCanvasTextLayout.maxSize,
                          max(FreeCanvasTextLayout.minSize, FreeCanvasTextLayout.pointSize(row) * textScale))
          row.frame.size = FreeCanvasTextLayout.bounds(row).size
        }
      }
    case .pan(let start, let origin, _):
      let dx = local.x - start.x, dy = local.y - start.y
      if hypot(dx, dy) >= 3 { draggedBlankCanvas = true }
      viewport.offset = CGPoint(x: origin.x + dx, y: origin.y + dy)
      viewportMoved()
    case .panFromBlank(let start, let origin):
      let dx = local.x - start.x, dy = local.y - start.y
      guard draggedBlankCanvas || hypot(dx, dy) >= 3 else { return }
      draggedBlankCanvas = true
      viewport.offset = CGPoint(x: origin.x + dx, y: origin.y + dy)
      viewportMoved()
      NSCursor.closedHand.set()
    case nil: break
    }
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    defer { restoreToolAfterGesture() }
    if gesture != nil { mouseDragged(with: event) }
    switch gesture {
    case .ink:
      if let stroke = draftStroke {
        let start = stroke.points.first ?? .zero, end = stroke.points.last ?? .zero
        if stroke.kind != .shape || hypot(start.x - end.x, start.y - end.y) >= 3 / viewport.zoom {
          let previous = document
          document.objects.append(stroke)
          commit(previous)
        }
      }
      draftStroke = nil
    case .erase(let previous):
      lastErasePoint = nil
      commit(previous)
    case .move(let previous, _), .resize(let previous, _, _):
      commit(previous)
    case .moveFromInterior(let previous, _, let clickTarget):
      if draggedSelectionInterior { commit(previous) }
      else { selected = clickTarget.map { [$0] } ?? [] }
      draggedSelectionInterior = false
    case .lasso(let initial):
      selected = initial
      guard polygon.count >= 3 else { polygon = []; gesture = nil; needsDisplay = true; return }
      let shape = CGMutablePath()
      shape.addLines(between: polygon)
      shape.closeSubpath()
      let enclosed = shape.normalized(using: .evenOdd)
      for row in document.objects where !row.isLocked && intersects(row, lasso: enclosed) {
        selected.insert(row.id)
      }
      if !selected.isEmpty, heldTool == nil, pendingToolRestore == nil { pick(.select) }
      polygon = []
    case .pan(_, _, let deselectOnClick):
      if deselectOnClick && !draggedBlankCanvas { selected = [] }
      draggedBlankCanvas = false
      gesture = nil
      activeCursor.set()
    case .panFromBlank:
      if !draggedBlankCanvas { selected = [] }
      draggedBlankCanvas = false
      gesture = nil
      activeCursor.set()
    case nil: break
    }
    gesture = nil
    needsDisplay = true
  }

  private func translateSelection(_ previous: FreeCanvasDocument, dx: CGFloat, dy: CGFloat) {
    transform(previous) { row in
      if row.kind == .text || row.kind == .image || row.kind == .table {
        row.frame.origin.x += dx
        row.frame.origin.y += dy
      } else {
        let move: (CGPoint) -> CGPoint = { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        row.points = row.points.map(move)
        row.transformContour(move)
      }
    }
  }

  private func transform(_ previous: FreeCanvasDocument, _ change: (inout FreeCanvasObject) -> Void) {
    document = previous
    for i in document.objects.indices where !document.objects[i].isLocked && selected.contains(document.objects[i].id) {
      change(&document.objects[i])
    }
  }

  private func erase(from: CGPoint, to: CGPoint) {
    let radius = 5 / viewport.zoom
    let mask: CGPath
    if hypot(to.x - from.x, to.y - from.y) < 0.0001 {
      mask = CGPath(ellipseIn: CGRect(x: from.x - radius, y: from.y - radius,
                                     width: 2 * radius, height: 2 * radius), transform: nil)
    } else {
      let trail = CGMutablePath()
      trail.move(to: from)
      trail.addLine(to: to)
      mask = trail.copy(strokingWithWidth: 2 * radius, lineCap: .round, lineJoin: .round,
                        miterLimit: 10, transform: .identity)
    }
    let swept = mask.boundingBoxOfPath
    var changed = false
    document.objects = document.objects.compactMap { original in
      guard !original.isLocked, original.kind == .stroke || original.kind == .shape,
            swept.intersects(objectBounds(original)), let area = original.inkArea(),
            !area.intersection(mask).isEmpty else { return original }
      changed = true
      let remainder = area.subtracting(mask)
      guard !remainder.isEmpty else { return nil }
      var row = original
      row.cutContour = CanvasPathCommand.extract(remainder)
      return row
    }
    if changed, document.objects.contains(where: { $0.cutContour != nil }) {
      document.version = max(2, document.version)
    }
    selected.formIntersection(Set(document.objects.map(\.id)))
  }

  private func hit(_ point: CGPoint, textOnly: Bool = false, includeLocked: Bool = false) -> FreeCanvasObject? {
    document.objects.reversed().first { row in
      guard includeLocked || !row.isLocked else { return false }
      if row.kind == .text { return objectBounds(row).contains(point) }
      if row.kind == .image || row.kind == .table { return !textOnly && objectBounds(row).contains(point) }
      guard !textOnly, objectBounds(row).insetBy(dx: -5 / viewport.zoom, dy: -5 / viewport.zoom).contains(point) else { return false }
      if row.cutContour != nil {
        return row.inkArea()?.contains(point) == true
      }
      if let path = shapePath(row) {
        if row.filled == true && path.contains(point) { return true }
        return path.copy(strokingWithWidth: row.width + 10 / viewport.zoom, lineCap: .round,
          lineJoin: .round, miterLimit: 10, transform: .identity).contains(point)
      }
      return segments(row.points).contains { distance(point, $0) <= row.width / 2 + 5 / viewport.zoom }
    }
  }

  private func selectionBounds() -> CGRect? {
    var rect = CGRect.null
    for row in document.objects where selected.contains(row.id) { rect = rect.union(objectBounds(row)) }
    return rect.isNull ? nil : rect
  }

  private var onlyTextSelected: Bool {
    !selected.isEmpty && document.objects.filter { selected.contains($0.id) }.allSatisfy { $0.kind == .text }
  }

  private func resizeHandlePoint(_ rect: CGRect) -> CGPoint {
    let outline = screen(rect).insetBy(dx: -4, dy: -4)
    return CGPoint(x: outline.maxX, y: outline.maxY)
  }

  private func isResizeHandle(_ rect: CGRect, near p: CGPoint) -> Bool {
    let handle = resizeHandlePoint(rect)
    return hypot(handle.x - p.x, handle.y - p.y) <= 10
  }

  private func shapePath(_ row: FreeCanvasObject) -> CGPath? {
    guard row.kind == .shape, let shape = row.shape, row.points.count == 2 else { return nil }
    return shape.path(from: row.points[0], to: row.points[1])
  }

  private func objectBounds(_ row: FreeCanvasObject) -> CGRect {
    if let contour = row.cutContour { return CanvasPathCommand.path(contour).boundingBoxOfPath }
    if row.kind == .image || row.kind == .table { return row.frame }
    if row.kind == .text { return FreeCanvasTextLayout.bounds(row) }
    if let path = shapePath(row) {
      return path.boundingBoxOfPath.insetBy(dx: -max(0.5, row.width / 2), dy: -max(0.5, row.width / 2))
    }
    guard let first = row.points.first else { return .null }
    var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
    for p in row.points { x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y) }
    let inset = max(0.5, row.width / 2)
    return CGRect(x: x0 - inset, y: y0 - inset, width: x1 - x0 + 2 * inset, height: y1 - y0 + 2 * inset)
  }

  private func edit(_ row: FreeCanvasObject, tableCell: Int? = nil) {
    selected = [row.id]
    editing = row
    editingTableCell = tableCell
    let view = FreeCanvasTextEditor(frame: .zero)
    view.delegate = self
    view.isRichText = false
    view.isEditable = true
    view.isSelectable = true
    view.drawsBackground = true
    view.backgroundColor = FreeCanvasAppearance.background(defaults)
    view.textColor = FreeCanvasTextLayout.color(row, defaults: defaults)
    view.alignment = FreeCanvasTextLayout.alignment(row)
    view.textContainerInset = FreeCanvasTextLayout.padding(row, factor: viewport.zoom)
    view.textContainer?.lineFragmentPadding = 0
    view.textContainer?.widthTracksTextView = true
    view.textContainer?.heightTracksTextView = false
    view.isVerticallyResizable = false
    view.isHorizontallyResizable = false
    view.allowsUndo = true
    view.font = FreeCanvasTextLayout.font(row, factor: viewport.zoom)
    let text = tableCell.flatMap { row.table?.cells[$0] } ?? row.text
    view.string = text
    if tableCell != nil { view.textColor = FreeCanvasAppearance.foreground(defaults); view.alignment = .left }
    view.setAccessibilityLabel(tableCell == nil ? "Текст на доске" : "Ячейка таблицы")
    view.setAccessibilityIdentifier("canvasInlineText")
    editor = view
    addSubview(view)
    positionEditor()
    window?.makeFirstResponder(view)
    view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    needsDisplay = true
  }

  func textDidChange(_ notification: Notification) {
    positionEditor()
    onTextDraftChange?()
  }

  func textDidEndEditing(_ notification: Notification) { finishEditing() }

  private func positionEditor() {
    guard var row = editing, let editor = editor else { return }
    if let index = editingTableCell, let table = row.table {
      let rect = screen(table.cellFrame(index, in: row.frame))
      let padding = min(5 * viewport.zoom, max(0, min(rect.width, rect.height) / 8))
      editor.frame = rect.insetBy(dx: min(1, rect.width / 4), dy: min(1, rect.height / 4))
      editor.font = .systemFont(ofSize: max(1, table.fontSize(in: row.frame) * viewport.zoom))
      editor.textContainerInset = CGSize(width: padding, height: padding)
      return
    }
    row.text = editor.string
    let wantedFont = FreeCanvasTextLayout.font(row, factor: viewport.zoom)
    if editor.font != wantedFont { editor.font = wantedFont }
    editor.textContainerInset = FreeCanvasTextLayout.padding(row, factor: viewport.zoom)
    let rect = screen(FreeCanvasTextLayout.bounds(row, editing: true))
    editor.frame = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(4, rect.height + 2))
  }

  func finishEditing() {
    guard let editor = editor, var row = editing else { return }
    self.editor = nil
    editing = nil
    let cell = editingTableCell
    editingTableCell = nil
    editor.delegate = nil
    if let cell {
      let previous = document
      if let index = document.objects.firstIndex(where: { $0.id == row.id && !$0.isLocked }) {
        document.objects[index].table?.setText(editor.string, at: cell)
      }
      editor.removeFromSuperview()
      if previous == document { onUnchangedDraftFinished?() }
      commit(previous)
      return
    }
    row.text = editor.string
    row.frame.size = FreeCanvasTextLayout.bounds(row).size
    let previous = document
    if let index = document.objects.firstIndex(where: { $0.id == row.id }) {
      if row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        document.objects.remove(at: index)
        selected.remove(row.id)
      } else { document.objects[index] = row }
    } else if !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { document.objects.append(row) }
    else { selected.remove(row.id) }
    editor.removeFromSuperview()
    if previous == document { onUnchangedDraftFinished?() }
    commit(previous)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    FreeCanvasAppearance.background(defaults).setFill()
    dirtyRect.fill()
    if let cell = FreeCanvasAppearance.squareSpacing(defaults, zoom: viewport.zoom) {
      drawSquares(dirtyRect, cell: cell)
    } else {
      drawDots(dirtyRect)
    }
    for row in document.objects where row.id != editing?.id || editingTableCell != nil {
      drawObject(row, in: dirtyRect)
    }
    if let draftStroke = draftStroke { drawObject(draftStroke, in: dirtyRect) }
    let accent = NSColor.controlAccentColor
    if let rect = selectionBounds(), editing == nil, gestureIsNotLasso {
      accent.setStroke()
      accent.setFill()
      let contour = NSBezierPath(roundedRect: screen(rect).insetBy(dx: -4, dy: -4), xRadius: 4, yRadius: 4)
      contour.lineWidth = 1
      contour.stroke()
      if tool != .lock && lockSelection == .unlocked {
        let point = resizeHandlePoint(rect)
        NSBezierPath(ovalIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)).fill()
      }
    }
    if let first = polygon.first {
      let line = NSBezierPath()
      line.move(to: screen(first))
      for p in polygon.dropFirst() { line.line(to: screen(p)) }
      if polygon.count > 2 {
        line.close()
        accent.withAlphaComponent(0.09).setFill()
        line.fill()
      }
      accent.setStroke()
      line.lineWidth = 1.1
      line.setLineDash([5, 4], count: 2, phase: 0)
      line.stroke()
    }
  }

  private var gestureIsNotLasso: Bool {
    if case .lasso = gesture { return false }
    return true
  }

  private func drawSquares(_ dirty: CGRect, cell: CGFloat) {
    let tint = FreeCanvasAppearance.foreground(defaults)
    let scale = max(1, window?.backingScaleFactor ?? 1)
    let pixel = 1 / scale
    let dirty = dirty.insetBy(dx: -pixel, dy: -pixel)
    func drawLines(spacing: CGFloat, opacity: CGFloat) {
      let lines = NSBezierPath()
      lines.lineWidth = pixel
      let x = viewport.offset.x.truncatingRemainder(dividingBy: spacing)
      let y = viewport.offset.y.truncatingRemainder(dividingBy: spacing)
      let firstX = x + floor((dirty.minX - x) / spacing) * spacing
      let firstY = y + floor((dirty.minY - y) / spacing) * spacing
      for candidate in stride(from: firstX, through: dirty.maxX, by: spacing) {
        let v = (floor(candidate * scale) + 0.5) / scale
        lines.move(to: CGPoint(x: v, y: dirty.minY))
        lines.line(to: CGPoint(x: v, y: dirty.maxY))
      }
      for candidate in stride(from: firstY, through: dirty.maxY, by: spacing) {
        let v = (floor(candidate * scale) + 0.5) / scale
        lines.move(to: CGPoint(x: dirty.minX, y: v))
        lines.line(to: CGPoint(x: dirty.maxX, y: v))
      }
      tint.withAlphaComponent(opacity).setStroke()
      lines.stroke()
    }
    drawLines(spacing: cell, opacity: 0.065)
    drawLines(spacing: cell * 5, opacity: 0.14)
  }

  private func drawDots(_ dirty: CGRect) {
    guard let spacing = FreeCanvasAppearance.dotSpacing(defaults, zoom: viewport.zoom) else { return }
    let dots = NSBezierPath()
    let insetDirty = dirty.insetBy(dx: -1, dy: -1)
    let baseX = viewport.offset.x.truncatingRemainder(dividingBy: spacing)
    let baseY = viewport.offset.y.truncatingRemainder(dividingBy: spacing)
    let startX = baseX + floor((insetDirty.minX - baseX) / spacing) * spacing
    let startY = baseY + floor((insetDirty.minY - baseY) / spacing) * spacing
    for x in stride(from: startX, through: insetDirty.maxX, by: spacing) {
      for y in stride(from: startY, through: insetDirty.maxY, by: spacing) {
        dots.appendOval(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
      }
    }
    FreeCanvasAppearance.foreground(defaults).withAlphaComponent(0.19).setFill()
    dots.fill()
  }

  private func drawObject(_ row: FreeCanvasObject, in dirty: CGRect) {
    let rect = screen(objectBounds(row))
    guard rect.intersects(dirty.insetBy(dx: -2, dy: -2)) else { return }
    if row.kind == .table, let table = row.table {
      drawTable(row, table: table, rect: rect, dirty: dirty)
    } else if row.kind == .image {
      if let id = row.imageID, let image = resolvedImage(id) {
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
      } else {
        NSColor.secondaryLabelColor.withAlphaComponent(0.12).setFill()
        rect.fill()
        let label = "Изображение недоступно" as NSString
        label.draw(with: rect.insetBy(dx: 6, dy: 6), options: drawingOptions,
                   attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
      }
    } else if row.kind == .text {
      let padding = FreeCanvasTextLayout.padding(row, factor: viewport.zoom)
      (row.text as NSString).draw(with: rect.insetBy(dx: padding.width, dy: padding.height),
        options: FreeCanvasTextLayout.options,
        attributes: FreeCanvasTextLayout.attributes(row, defaults: defaults, factor: viewport.zoom))
    } else if let first = row.points.first {
      let color = FreeCanvasInk.color(row.rgba) ?? ink
      let lineWidth = max(0.35, row.width * viewport.zoom)
      if let contour = row.cutContour, let context = NSGraphicsContext.current?.cgContext {
        var transform = CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom,
                                          tx: viewport.offset.x, ty: viewport.offset.y)
        if let position = CanvasPathCommand.path(contour).copy(using: &transform) {
          context.saveGState()
          context.setFillColor(color.cgColor)
          context.addPath(position)
          context.fillPath()
          context.restoreGState()
        }
      } else if let path = shapePath(row), let context = NSGraphicsContext.current?.cgContext {
        var transform = CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom,
                                          tx: viewport.offset.x, ty: viewport.offset.y)
        if let position = path.copy(using: &transform) {
          context.saveGState()
          context.setFillColor(color.cgColor)
          context.setStrokeColor(color.cgColor)
          context.setLineWidth(lineWidth)
          context.setLineCap(.round)
          context.setLineJoin(.round)
          context.addPath(position)
          context.drawPath(using: row.filled == true ? .fillStroke : .stroke)
          context.restoreGState()
        }
      } else if row.points.count == 1 {
        color.setFill()
        let p = screen(first)
        NSBezierPath(ovalIn: CGRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2,
                                    width: lineWidth, height: lineWidth)).fill()
      } else {
        color.setStroke()
        let line = NSBezierPath()
        line.lineWidth = lineWidth
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.move(to: screen(first))
        for p in row.points.dropFirst() { line.line(to: screen(p)) }
        line.stroke()
      }
    }
  }

  private func drawTable(_ row: FreeCanvasObject, table: FreeCanvasTable, rect: CGRect, dirty: CGRect) {
    let foreground = FreeCanvasAppearance.foreground(defaults)
    let background = FreeCanvasAppearance.background(defaults)
    guard rect.width > 0, rect.height > 0 else { return }
    background.setFill()
    rect.fill()
    let grid = NSBezierPath(rect: rect)
    let cellWidth = rect.width / CGFloat(table.columns), cellHeight = rect.height / CGFloat(table.rows)
    for c in 1..<table.columns {
      let x = rect.minX + CGFloat(c) * cellWidth
      grid.move(to: CGPoint(x: x, y: rect.minY)); grid.line(to: CGPoint(x: x, y: rect.maxY))
    }
    for r in 1..<table.rows {
      let y = rect.minY + CGFloat(r) * cellHeight
      grid.move(to: CGPoint(x: rect.minX, y: y)); grid.line(to: CGPoint(x: rect.maxX, y: y))
    }
    (FreeCanvasInk.color(row.rgba) ?? foreground).withAlphaComponent(0.75).setStroke()
    grid.lineWidth = min(3, max(0.5, viewport.zoom))
    grid.stroke()
    let fontSize = table.fontSize(in: row.frame) * viewport.zoom
    guard fontSize >= 2 else { return }
    for (index, text) in table.cells.enumerated() where !text.isEmpty {
      guard row.id != editing?.id || editingTableCell != index else { continue }
      let cell = table.cellFrame(index, in: rect)
      guard cell.intersects(dirty) else { continue }
      let padding = min(5 * viewport.zoom, max(0, min(cell.width, cell.height) / 8))
      let textRect = cell.insetBy(dx: padding, dy: padding)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: textRect).addClip()
      (text as NSString).draw(with: textRect, options: drawingOptions,
        attributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: foreground])
      NSGraphicsContext.restoreGraphicsState()
    }
  }

  private func resolvedImage(_ id: UUID) -> NSImage? {
    let key = id as NSUUID
    if let cached = cachedImages.object(forKey: key) { return cached }
    guard let image = loadImage(id) else { return nil }
    let cost = min(Double(Int.max / 2), max(1, image.size.width * image.size.height * 4))
    if cost.isFinite { cachedImages.setObject(image, forKey: key, cost: Int(cost)) }
    return image
  }

  private typealias Edge = (CGPoint, CGPoint)
  private func segments(_ points: [CGPoint]) -> [Edge] {
    if points.count == 1 { return [(points[0], points[0])] }
    return Array(zip(points, points.dropFirst()))
  }

  private func distance(_ p: CGPoint, _ edge: Edge) -> Double {
    let (a, b) = edge
    let dx = b.x - a.x, dy = b.y - a.y
    let length2 = dx * dx + dy * dy
    if length2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
    let s = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2))
    return hypot(p.x - (a.x + s * dx), p.y - (a.y + s * dy))
  }

  private func intersects(_ row: FreeCanvasObject, lasso: CGPath) -> Bool {
    let bounds = objectBounds(row)
    guard bounds.intersects(lasso.boundingBoxOfPath) else { return false }
    if let ink = row.inkArea() {
      return !ink.intersection(lasso).isEmpty
    }
    let area = CGPath(rect: bounds, transform: nil)
    return !area.intersection(lasso).isEmpty
  }

}


/// AppKit owns the asynchronous provider; this token removes only its private staging directory.
private final class CanvasPromisedImageFolder {
  let url: URL

  init() throws {
    url = FileManager.default.temporaryDirectory.appendingPathComponent("SimpleNotes-Image-Drop-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
  }

  deinit { try? FileManager.default.removeItem(at: url) }
}
