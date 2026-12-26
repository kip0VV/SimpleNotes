import Cocoa

/// SimpleNotes chrome uses logical macOS points. See docs/design-system.md.
/// Do not apply these to document coordinates, saved layout geometry, or the
/// system's own controls. Optical corrections may use half a grid step.
enum ModernSpacing {
  static let micro: CGFloat = 2
  static let xs: CGFloat = 4
  static let dense: CGFloat = 6
  static let sm: CGFloat = 8
  static let md: CGFloat = 12
  static let lg: CGFloat = 16
  static let xl: CGFloat = 20
  static let xxl: CGFloat = 24
  static let xxxl: CGFloat = 32
  static let panelGap = md
  static let panelInset = lg
  static let sidebarInset = md
  static let rowInset = sm
  static let rowGap = xs
  static let iconGap = sm
  static let controlGap = xs
  static let compactControl: CGFloat = 28
  static let control: CGFloat = 32
  static let icon: CGFloat = 16
  static let menuInset = dense // compact floating menu; equal on all edges
  static let canvasInset = md
}

/// Original AppKit implementation inspired by Notesnook's quiet, flat workspace.
/// No third-party code, artwork, fonts or brand assets are embedded.
enum ModernPalette {
  static var dark: Bool { (NSApp.appearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
  static var canvas: NSColor { dark ? GraphitePalette.canvas : color("#FFFFFF") }
  static var surface: NSColor { dark ? GraphitePalette.surface : color("#F7F8FA") }
  static var sidebar: NSColor { dark ? GraphitePalette.sidebar : color("#F0F1F4") }
  // V4 window gutter and home cards share the same existing matte palettes.
  static var workspaceBackground: NSColor {
    color(dark ? (UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? "#1B1714" : "#17171A") : "#E9EAEE")
  }
  static var cardSurface: NSColor { surface }
  static let panelGap = ModernSpacing.panelGap
  static let panelRadius: CGFloat = 16
  static var line: NSColor { dark ? color("#35353A") : color("#E3E5EA") }
  static var text: NSColor { dark ? color("#EEEEF0") : color("#242630") }
  static var muted: NSColor { dark ? color("#A0A0AA") : color("#656973") }
  static var accent: NSColor { UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? GraphitePalette.accent : color(dark ? "#9A85E8" : "#497FE0") }
  // All supported accent fills are bright enough for a dark foreground in either theme.
  static var accentForeground: NSColor { color("#141414") }
  static var selection: NSColor { accent.withAlphaComponent(dark ? 0.19 : 0.12) }
  static var hover: NSColor { dark ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.06) }
  static var pressed: NSColor { dark ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.11) }
  static var inactiveSelection: NSColor {
    color(dark ? (UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? "#41372D" : "#39393D") : "#DFE2E8")
  }
  static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
  /// Resolve a tint against its known opaque backdrop instead of exposing layers behind a panel.
  static func opaqueTint(_ tint: NSColor, over background: NSColor) -> NSColor {
    guard tint.alphaComponent > 0 else { return background }
    return background.blended(withFraction: tint.alphaComponent, of: tint.withAlphaComponent(1)) ?? background
  }
  static var canvasHex: String { dark ? (UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? "#211C18" : "#1C1C1F") : "#FFFFFF" }
  static var textHex: String { dark ? "#EEEEF0" : "#242630" }
  static func color(_ hex: String) -> NSColor { EditorStyle.color(hex)! }
}

final class ModernButton: NSButton {
  enum Role { case plain, muted, secondary, primary, danger, menu }
  var role = Role.plain { didSet { needsDisplay = true } }
  var showsSelection = false { didSet { needsDisplay = true } }
  var compactTitlebar = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
  private var hovering = false
  private var pointerPressing = false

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

  private var isActiveWindow: Bool { window?.isKeyWindow == true && NSApp.isActive }
  private var containsPointer: Bool {
    guard let window = window else { return false }
    return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
  }
  private var isHovering: Bool { isEnabled && isActiveWindow && hovering && containsPointer }
  private var isPressing: Bool {
    guard isEnabled, isActiveWindow else { return false }
    // Menu anchors ignore stale native NSButton state while tracking their popup.
    // The real pointer gesture may still display a momentary down state.
    if role == .menu { return pointerPressing && containsPointer }
    if pointerPressing { return isHighlighted && containsPointer }
    return isHighlighted // AppKit can highlight keyboard/key-equivalent activation too.
  }
  var hasTransientHighlight: Bool { isHovering || isPressing }
  func resetTransientHighlight() {
    hovering = false
    pointerPressing = false
    highlight(false)
    needsDisplay = true
  }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    super.viewWillMove(toWindow: newWindow)
    resetTransientHighlight()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window = window {
      NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
        name: NSWindow.didResignKeyNotification, object: window)
      NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)),
        name: NSWindow.didBecomeKeyNotification, object: window)
    }
  }
  @objc private func windowResignedKey(_ notification: Notification) { resetTransientHighlight() }
  @objc private func windowBecameKey(_ notification: Notification) { needsDisplay = true }
  override func highlight(_ flag: Bool) {
    super.highlight(flag)
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) {
    pointerPressing = true
    needsDisplay = true
    defer { pointerPressing = false; highlight(false); needsDisplay = true }
    super.mouseDown(with: event)
  }
  private var displayTitle: String { imagePosition == .imageOnly || (image != nil && title == "Button") ? "" : title }
  private var hasTrailingImage: Bool { image != nil && !displayTitle.isEmpty && imagePosition == .imageTrailing }
  private var iconWidth: CGFloat { image == nil ? 0 : hasTrailingImage ? 11 : 16 }
  private var iconGap: CGFloat { iconWidth == 0 || displayTitle.isEmpty ? 0 : hasTrailingImage ? ModernSpacing.dense : compactTitlebar ? ModernSpacing.xs : ModernSpacing.iconGap }
  override var intrinsicContentSize: NSSize {
    let height: CGFloat = controlSize == .small ? ModernSpacing.compactControl : ModernSpacing.control
    let textWidth = (displayTitle as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium)]).width
    return NSSize(width: displayTitle.isEmpty ? height : ceil(textWidth) + (compactTitlebar ? ModernSpacing.md : ModernSpacing.xxl) + iconWidth + iconGap, height: height)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let selected = role != .menu && showsSelection && state == .on
    let hover = isHovering, pressed = isPressing
    var background: NSColor = .clear
    if role == .primary && isEnabled && isActiveWindow {
      // Brighten rather than darken the fill: the dark label keeps its AA contrast.
      background = ModernPalette.accent.blended(withFraction: pressed ? 0.18 : hover ? 0.09 : 0,
        of: .white) ?? ModernPalette.accent
    } else if selected || role == .primary {
      background = isEnabled && isActiveWindow ? ModernPalette.selection : ModernPalette.inactiveSelection
      if isEnabled && (hover || pressed) {
        background = ModernPalette.accent.withAlphaComponent(pressed ? 0.27 : 0.22)
      }
    } else if isEnabled && pressed {
      background = ModernPalette.pressed
    } else if isEnabled && hover {
      background = ModernPalette.hover
    } else if role == .secondary {
      background = ModernPalette.hover
    }
    if background.alphaComponent > 0 {
      if ModernPalette.reduceTransparency {
        background = ModernPalette.opaqueTint(background, over: ModernPalette.surface)
      }
      background.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
    let color: NSColor = !isEnabled ? ModernPalette.muted.withAlphaComponent(0.5)
      : role == .primary && isActiveWindow ? ModernPalette.accentForeground : role == .danger ? .systemRed
      : role == .muted && !hasTransientHighlight && !selected ? ModernPalette.muted : ModernPalette.text
    if role == .menu {
      // Draw the dots at natural size. Only a genuine hover/down can tint the
      // backdrop; stale selected or highlighted native state never latches it.
      color.setFill()
      let diameter: CGFloat = 3
      for offset in [-5.0, 0.0, 5.0] {
        let x = bounds.midX + CGFloat(offset) - diameter / 2
        let y = bounds.midY - diameter / 2
        NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter)).fill()
      }
      return
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium),
      .foregroundColor: color, .paragraphStyle: paragraph]
    let textSize = (displayTitle as NSString).size(withAttributes: attributes)
    let horizontalPadding: CGFloat = alignment == .left ? ModernSpacing.md : ModernSpacing.dense
    let contentWidth = max(0, bounds.width - horizontalPadding * 2)
    let displayedTextWidth = min(ceil(textSize.width), max(0, contentWidth - iconWidth - iconGap))
    let total = displayedTextWidth + iconWidth + iconGap
    var x = alignment == .left ? horizontalPadding : max(horizontalPadding, (bounds.width - total) / 2)
    func drawIcon(at startX: CGFloat) {
      guard let image = image, iconWidth > 0 else { return }
      // Respect the configured symbol's aspect ratio for a fine trailing
      // chevron instead of stretching it into a heavy square V.
      let nativeSize = image.size
      let factor = min(iconWidth / max(1, nativeSize.width), iconWidth / max(1, nativeSize.height))
      let size = NSSize(width: max(1, nativeSize.width * factor), height: max(1, nativeSize.height * factor))
      let iconRect = NSRect(x: startX + (iconWidth - size.width) / 2,
        y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
      // The small disclosure chevron is secondary to the title, not a
      // separate action; retain the entire existing button hit target.
      let iconColor = hasTrailingImage && isEnabled && !selected && role != .primary ? ModernPalette.muted : color
      let tinted = NSImage(size: size, flipped: false) { rect in
        image.draw(in: rect)
        iconColor.setFill()
        rect.fill(using: .sourceAtop)
        return true
      }
      tinted.draw(in: iconRect)
    }
    if !hasTrailingImage && iconWidth > 0 {
      drawIcon(at: x)
      x += iconWidth + iconGap
    }
    if displayedTextWidth > 0 && !displayTitle.isEmpty {
      (displayTitle as NSString).draw(in: NSRect(x: x, y: (bounds.height - textSize.height) / 2,
        width: displayedTextWidth, height: textSize.height), withAttributes: attributes)
    }
    if hasTrailingImage { drawIcon(at: x + displayedTextWidth + iconGap) }

  }
}

final class ModernRowView: NSTableRowView {
  var isLibrarySelection = false
  override func drawSelection(in dirtyRect: NSRect) {
    guard selectionHighlightStyle != .none else { return }
    let activeWindow = window?.isKeyWindow == true && NSApp.isActive
    let fill = activeWindow ? ModernPalette.selection : ModernPalette.inactiveSelection
    var selectionRect = bounds.insetBy(dx: isLibrarySelection ? ModernSpacing.rowInset : ModernSpacing.xs, dy: ModernSpacing.micro)
    if isLibrarySelection, visibleRect.width > 16 {
      // A scrolled row can be wider than its viewport. Keep a real inset
      // from both *visible* edges; never clip the rounded selection at the seam.
      let minX = max(selectionRect.minX, visibleRect.minX + ModernSpacing.rowInset)
      let maxX = min(selectionRect.maxX, visibleRect.maxX - ModernSpacing.rowInset)
      selectionRect.origin.x = minX
      selectionRect.size.width = max(0, maxX - minX)
    }
    guard selectionRect.width > 0 else { return }
    let shape = NSBezierPath(roundedRect: selectionRect, xRadius: 7, yRadius: 7)
    let actualBackdrop = (enclosingScrollView?.documentView as? NSTableView)?.backgroundColor ?? ModernPalette.sidebar
    (ModernPalette.reduceTransparency ? ModernPalette.opaqueTint(fill, over: actualBackdrop) : fill).setFill()
    shape.fill()
    // Selection belongs to the note; the contour denotes keyboard emphasis
    // in the actual table, rather than a permanently saturated leading stripe.
    if activeWindow && isEmphasized {
      ModernPalette.accent.setStroke()
      shape.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2 : 1
      shape.stroke()
    }
  }
}

extension NotesApp {
  /// The attached library meets the editor header on the same semantic plane.
  /// Detached/floating panels keep their former sidebar palette.
  func applyLibrarySurface(standard: Bool) {
    let color = standard ? ModernPalette.surface : ModernPalette.sidebar
    sidebarView?.wantsLayer = true
    sidebarView?.layer?.backgroundColor = color.cgColor
    sidebarView?.layer?.borderWidth = 0
    outline.backgroundColor = color
    outline.needsDisplay = true
  }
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
    applyLibrarySurface(standard: floatingWorkspace?.standardLayout ?? (defaults.object(forKey: "standardWorkspaceLayout") as? Bool ?? true))
    outline.intercellSpacing = NSSize(width: 0, height: ModernSpacing.rowGap)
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
