import Cocoa

/// Original AppKit implementation inspired by Notesnook's quiet, flat workspace.
/// No third-party code, artwork, fonts or brand assets are embedded.
enum ModernPalette {
  static var dark: Bool { (NSApp.appearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
  static var canvas: NSColor { dark ? GraphitePalette.canvas : color("#FFFFFF") }
  static var surface: NSColor { dark ? GraphitePalette.surface : color("#F7F8FA") }
  static var sidebar: NSColor { dark ? GraphitePalette.sidebar : color("#F0F1F4") }
  static var line: NSColor { dark ? color("#35353A") : color("#E3E5EA") }
  static var text: NSColor { dark ? color("#EEEEF0") : color("#242630") }
  static var muted: NSColor { dark ? color("#A0A0AA") : color("#656973") }
  static var accent: NSColor { UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? GraphitePalette.accent : color(dark ? "#9A85E8" : "#497FE0") }
  // All supported accent fills are bright enough for a dark foreground in either theme.
  static var accentForeground: NSColor { color("#141414") }
  static var selection: NSColor { accent.withAlphaComponent(dark ? 0.19 : 0.12) }
  static var hover: NSColor { dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.04) }
  static var canvasHex: String { dark ? (UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? "#211C18" : "#1C1C1F") : "#FFFFFF" }
  static var textHex: String { dark ? "#EEEEF0" : "#242630" }
  static func color(_ hex: String) -> NSColor { EditorStyle.color(hex)! }
}

final class ModernButton: NSButton {
  enum Role { case plain, muted, secondary, primary, danger, menu }
  var role = Role.plain { didSet { needsDisplay = true } }
  var showsSelection = false { didSet { needsDisplay = true } }
  private var hovering = false

  // The button draws its own chrome, so supply AppKit with the matching focus
  // silhouette. AppKit controls when a keyboard focus ring is shown.
  override class var defaultFocusRingType: NSFocusRingType { .default }
  override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
  override func drawFocusRingMask() {
    NSColor.black.setFill()
    NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 6, yRadius: 6).fill()
  }

  static func menuTrigger(_ label: String, target: AnyObject?, action: Selector?) -> ModernButton {
    let button = ModernButton(title: "", target: target, action: action)
    button.role = .menu
    button.setButtonType(.momentaryChange)
    button.isBordered = false
    button.focusRingType = .default
    button.setAccessibilityLabel(label)
    button.toolTip = label
    return button
  }

  var hasTransientHighlight: Bool {
    guard role != .menu, isEnabled, let window = window, window.isKeyWindow, NSApp.isActive else { return false }
    let pointer = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    return (hovering || isHighlighted) && visibleRect.contains(pointer)
  }
  func resetTransientHighlight() {
    hovering = false
    highlight(false)
    needsDisplay = true
  }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    super.viewWillMove(toWindow: newWindow)
    resetTransientHighlight()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window = window {
      NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
        name: NSWindow.didResignKeyNotification, object: window)
    }
  }
  @objc private func windowResignedKey(_ notification: Notification) { resetTransientHighlight() }
  override func mouseDown(with event: NSEvent) {
    defer { highlight(false); needsDisplay = true }
    super.mouseDown(with: event)
  }
  private var displayTitle: String { imagePosition == .imageOnly || (image != nil && title == "Button") ? "" : title }
  override var intrinsicContentSize: NSSize {
    let height: CGFloat = controlSize == .small ? 28 : 32
    let textWidth = (displayTitle as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium)]).width
    return NSSize(width: displayTitle.isEmpty ? height : ceil(textWidth) + 24 + (image == nil ? 0 : 24), height: height)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    if role == .menu {
      // Draw the icon at its natural size; SF Symbol scaling can flatten the dots.
      // Commands have no selected/pressed background, even while AppKit tracks a menu.
      (isEnabled ? ModernPalette.text : ModernPalette.muted.withAlphaComponent(0.5)).setFill()
      let diameter: CGFloat = 3
      for offset in [-5.0, 0.0, 5.0] {
        let x = bounds.midX + CGFloat(offset) - diameter / 2
        let y = bounds.midY - diameter / 2
        NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter)).fill()
      }
      return
    }
    let background: NSColor
    if role == .primary { background = ModernPalette.accent.withAlphaComponent(isEnabled ? 1 : 0.4) }
    else if showsSelection && state == .on { background = ModernPalette.selection }
    else if hasTransientHighlight { background = ModernPalette.hover }
    else { background = role == .secondary ? ModernPalette.hover : .clear }
    background.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    let color: NSColor = !isEnabled ? ModernPalette.muted.withAlphaComponent(0.5)
      : role == .primary ? ModernPalette.accentForeground : role == .danger ? .systemRed
      : role == .muted && !hasTransientHighlight ? ModernPalette.muted : ModernPalette.text
    let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color]
    let textSize = (displayTitle as NSString).size(withAttributes: attributes)
    let iconWidth: CGFloat = image == nil ? 0 : 16
    let gap: CGFloat = iconWidth > 0 && !displayTitle.isEmpty ? 8 : 0
    let total = textSize.width + iconWidth + gap
    var x = alignment == .left ? 12 : max(6, (bounds.width - total) / 2)
    if let image = image {
      let iconRect = NSRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16)
      let tinted = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        image.draw(in: rect)
        color.setFill()
        rect.fill(using: .sourceAtop)
        return true
      }
      tinted.draw(in: iconRect)
      x += iconWidth + gap
    }
    if !displayTitle.isEmpty {
      (displayTitle as NSString).draw(in: NSRect(x: x, y: (bounds.height - textSize.height) / 2,
        width: max(0, bounds.width - x - 6), height: textSize.height), withAttributes: attributes)
    }

  }
}

final class ModernRowView: NSTableRowView {
  override func drawSelection(in dirtyRect: NSRect) {
    guard selectionHighlightStyle != .none else { return }
    ModernPalette.selection.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 3), xRadius: 7, yRadius: 7).fill()
    ModernPalette.accent.setFill()
    NSBezierPath(roundedRect: NSRect(x: 5, y: 8, width: 3, height: max(4, bounds.height - 16)), xRadius: 1.5, yRadius: 1.5).fill()
  }
}

extension NotesApp {
  func applyModernChrome() {
    guard let window = window else { return }
    window.backgroundColor = ModernPalette.surface
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    let outer = window.contentView
    outer?.wantsLayer = true
    outer?.layer?.backgroundColor = ModernPalette.surface.cgColor
    let main = editorScroll?.superview
    main?.wantsLayer = true
    main?.layer?.backgroundColor = ModernPalette.canvas.cgColor
    sidebarView?.wantsLayer = true
    sidebarView?.layer?.backgroundColor = ModernPalette.sidebar.cgColor
    sidebarView?.layer?.borderWidth = 0
    outline.backgroundColor = ModernPalette.sidebar
    outline.intercellSpacing = NSSize(width: 0, height: 3)
    outline.rowHeight = 36
    titleField.isBordered = false
    titleField.drawsBackground = false
    titleField.focusRingType = .default
    titleField.layer?.borderWidth = 0
    titleField.textColor = ModernPalette.text
    editorScroll?.borderType = .noBorder
    if editorStyle == nil {
      editor.backgroundColor = ModernPalette.canvas
      editor.textColor = ModernPalette.text
      editor.insertionPointColor = ModernPalette.accent
    }
    previewContainer.wantsLayer = true
    previewContainer.layer?.backgroundColor = editor.backgroundColor.cgColor
    preview?.underPageBackgroundColor = editor.backgroundColor
    searchField.focusRingType = .default
    searchField.bezelStyle = .roundedBezel
    searchField.backgroundColor = ModernPalette.surface
    searchField.textColor = ModernPalette.text
    status.textColor = ModernPalette.muted
    quickStatus.textColor = ModernPalette.muted
    searchStatus.textColor = ModernPalette.muted
    groupingStatus.textColor = ModernPalette.muted
    mode.selectedSegmentBezelColor = ModernPalette.selection
    newNoteButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "Новая заметка")
    newNoteButton.imagePosition = .imageOnly
    newNoteButton.setAccessibilityLabel("Новая заметка")
    newNoteButton.role = .primary
    menuToggle.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Боковое меню")
    menuToggle.imagePosition = .imageOnly
    (saveNoteButton as? ModernButton)?.role = .plain
  }
}
