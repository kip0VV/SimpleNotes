import Cocoa
import SwiftUI

/// knota chrome uses logical macOS points. See docs/design-system.md.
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
  var iconTintOverride: NSColor? { didSet { needsDisplay = true } }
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

  /// Compact signed header commands share the exact same measured footprint.
  /// Selection is a persistent, neutral mode only when explicitly requested.
  func configureCompactCommand(selectedState: Bool = false) {
    role = .plain
    font = .systemFont(ofSize: 12, weight: .medium)
    isBordered = false
    controlSize = .small
    compactTitlebar = true
    showsSelection = selectedState
    imagePosition = .imageLeading
    setButtonType(selectedState ? .pushOnPushOff : .momentaryChange)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  func compactCommandWidth(for title: String, iconOnly: Bool = false) -> CGFloat {
    let height = max(ModernSpacing.compactControl, (font?.pointSize ?? 12) + ModernSpacing.lg)
    if iconOnly || title.isEmpty { return height }
    let text = ceil((title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium)]).width)
    return text + 2 * ModernSpacing.dense + ModernSpacing.icon + ModernSpacing.xs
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
    let height: CGFloat = max(controlSize == .small ? ModernSpacing.compactControl : ModernSpacing.control, (font?.pointSize ?? 12) + ModernSpacing.lg)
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
    let look = ModernControlColors(self)
    let hover = isHovering, pressed = isPressing
    var background: NSColor = .clear
    if role == .primary && isEnabled && isActiveWindow {
      // Brighten rather than darken the fill: the dark label keeps its AA contrast.
      background = look.accent.blended(withFraction: pressed ? 0.18 : hover ? 0.09 : 0,
        of: .white) ?? look.accent
    } else if selected || role == .primary {
      background = isEnabled && isActiveWindow ? look.accent.withAlphaComponent(0.15) : look.modeSelected
      if isEnabled && (hover || pressed) {
        background = look.accent.withAlphaComponent(pressed ? 0.27 : 0.22)
      }
    } else if isEnabled && pressed {
      background = look.pressed
    } else if isEnabled && hover {
      background = look.hover
    } else if role == .secondary {
      background = look.hover
    }
    if background.alphaComponent > 0 {
      if ModernPalette.reduceTransparency {
        background = ModernPalette.opaqueTint(background, over: look.surface)
      }
      background.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
    let color: NSColor = !isEnabled ? look.disabled
      : role == .primary && isActiveWindow ? ModernPalette.accentForeground : role == .danger ? .systemRed
      : role == .muted && !hasTransientHighlight && !selected ? look.muted : look.text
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
      let iconColor = (isEnabled ? iconTintOverride : nil) ?? (hasTrailingImage && isEnabled && !selected && role != .primary ? look.muted : color)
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

/// The application uses two selection families, not a single filled native
/// bezel: content tabs have one moving underline, tool modes a quiet surface.
/// Preserve NSSegmentedControl's item/cell/target/action/AX model.
final class ModernSegmentedControl: NSSegmentedControl {
  enum Presentation { case tabs, modes }
  var presentation = Presentation.modes {
    didSet { invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true; updateIndicator(animated: false) }
  }
  private let indicator = CALayer()
  private var hoverSegment: Int?
  private var pressedSegment: Int?
  private var pressedOrigin: Int?
  private var hoverTracking: NSTrackingArea?
  private var didSetup = false
  private var previousIndicatorSegment = -1
  private var lastBounds = NSRect.zero
  private var accessibilitySegments: [ModernSegmentAccessibility] = []
  static var reduceMotionOverride: Bool?
  static var reduceTransparencyOverride: Bool?

  override var selectedSegment: Int {
    didSet {
      guard oldValue != selectedSegment else { return }
      updateIndicator(animated: true)
      needsDisplay = true
      NSAccessibility.post(element: self, notification: .valueChanged)
      for element in accessibilitySegments { NSAccessibility.post(element: element, notification: .valueChanged) }
    }
  }
  override class var defaultFocusRingType: NSFocusRingType { .default }
  override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
  override func drawFocusRingMask() {
    NSColor.black.setFill()
    NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 6, yRadius: 6).fill()
  }
  private var labelFont: NSFont { font ?? .systemFont(ofSize: 13, weight: .medium) }
  private var active: Bool { window?.isKeyWindow == true && NSApp.isActive }
  private var controlHeight: CGFloat { max(ModernSpacing.compactControl, ceil(labelFont.ascender - labelFont.descender + labelFont.leading) + ModernSpacing.md) }
  private func naturalWidth(_ index: Int) -> CGFloat {
    let label = label(forSegment: index) ?? ""
    let titleWidth = ceil((label as NSString).size(withAttributes: [.font: labelFont]).width)
    let imageWidth: CGFloat = image(forSegment: index) == nil ? 0 : ModernSpacing.icon + (label.isEmpty ? 0 : ModernSpacing.sm)
    return max(ModernSpacing.compactControl, titleWidth + imageWidth + 2 * ModernSpacing.md)
  }
  override var intrinsicContentSize: NSSize {
    let width = (0..<segmentCount).reduce(CGFloat.zero) { $0 + naturalWidth($1) }
    return NSSize(width: width + CGFloat(max(0, segmentCount - 1)) * ModernSpacing.xs, height: controlHeight)
  }
  private func segmentFrames() -> [NSRect] {
    guard segmentCount > 0 else { return [] }
    let natural = (0..<segmentCount).map(naturalWidth)
    let gap = ModernSpacing.xs
    let available = max(0, bounds.width - CGFloat(segmentCount - 1) * gap)
    let total = max(1, natural.reduce(0, +))
    let factor = min(1, available / total)
    let extra = max(0, available - total) / CGFloat(segmentCount)
    var x = bounds.minX
    return natural.map { width in
      let rect = NSRect(x: x, y: bounds.minY, width: width * factor + extra, height: bounds.height)
      x += rect.width + gap
      return rect
    }
  }
  private func index(at point: NSPoint) -> Int? { segmentFrames().firstIndex { $0.contains(point) } }
  fileprivate func accessibleSegmentFrame(_ index: Int) -> NSRect {
    let frames = segmentFrames()
    guard let window, frames.indices.contains(index) else { return .zero }
    return window.convertToScreen(convert(frames[index], to: nil))
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .radioGroup }
  override func accessibilityChildren() -> [Any]? {
    if accessibilitySegments.count != segmentCount {
      accessibilitySegments = (0..<segmentCount).map { ModernSegmentAccessibility(owner: self, index: $0) }
    }
    return accessibilitySegments
  }
  override func accessibilitySelectedChildren() -> [Any]? {
    (accessibilityChildren() ?? []).compactMap { $0 as? ModernSegmentAccessibility }.filter { $0.isAccessibilitySelected() }
  }
  fileprivate func accessibilityActivate(_ index: Int) -> Bool {
    guard isEnabled, (0..<segmentCount).contains(index), isEnabled(forSegment: index) else { return false }
    activate(index)
    return true
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if !didSetup {
      didSetup = true; wantsLayer = true; layer?.addSublayer(indicator)
      indicator.cornerRadius = 1; indicator.isHidden = true
      indicator.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
      focusRingType = .default
    }
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    if let window {
      NotificationCenter.default.addObserver(self, selector: #selector(windowStateChanged), name: NSWindow.didResignKeyNotification, object: window)
      NotificationCenter.default.addObserver(self, selector: #selector(windowStateChanged), name: NSWindow.didBecomeKeyNotification, object: window)
    }
    updateIndicator(animated: false)
  }
  @objc private func windowStateChanged() { hoverSegment = nil; pressedSegment = nil; pressedOrigin = nil; needsDisplay = true; updateIndicator(animated: false) }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true; updateIndicator(animated: false) }
  override func layout() { super.layout(); if lastBounds != bounds { lastBounds = bounds; updateIndicator(animated: false) } }
  private func updateIndicator(animated: Bool) {
    guard didSetup else { return }
    let frames = segmentFrames()
    guard presentation == .tabs, frames.indices.contains(selectedSegment) else { indicator.isHidden = true; return }
    let selected = frames[selectedSegment]
    let desired = NSRect(x: selected.minX + ModernSpacing.sm, y: bounds.maxY - 3,
      width: max(0, selected.width - 2 * ModernSpacing.sm), height: 2)
    let old = indicator.presentation()?.frame ?? indicator.frame
    let visibleBefore = !indicator.isHidden
    let selectionChanged = previousIndicatorSegment != selectedSegment
    if animated && !selectionChanged && desired == indicator.frame { return }
    previousIndicatorSegment = selectedSegment
    CATransaction.begin(); CATransaction.setDisableActions(true)
    indicator.isHidden = false; indicator.frame = desired
    indicator.backgroundColor = (active && isEnabled ? ModernControlColors(self).accent : ModernControlColors(self).muted).cgColor
    CATransaction.commit()
    indicator.removeAnimation(forKey: "modern.tabs.position")
    let reduceMotion = Self.reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let reduceTransparency = Self.reduceTransparencyOverride ?? ModernPalette.reduceTransparency
    guard animated && visibleBefore && selectionChanged && !reduceMotion && !reduceTransparency && !old.isEmpty else { return }
    let position = CABasicAnimation(keyPath: "position")
    position.fromValue = CGPoint(x: old.midX, y: old.midY); position.toValue = indicator.position
    let width = CABasicAnimation(keyPath: "bounds.size.width")
    width.fromValue = old.width; width.toValue = desired.width
    let transition = CAAnimationGroup(); transition.animations = [position, width]
    transition.duration = 0.15; transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    indicator.add(transition, forKey: "modern.tabs.position")
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTracking { removeTrackingArea(hoverTracking) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    hoverTracking = area; addTrackingArea(area)
  }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseMoved(with event: NSEvent) {
    hoverSegment = index(at: convert(event.locationInWindow, from: nil)); needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) { hoverSegment = nil; needsDisplay = true }
  // Native accessibility still operates the individual segments. Explicit
  // hit-testing matches the custom content-sized geometry exactly.
  override func mouseDown(with event: NSEvent) {
    guard isEnabled, let index = index(at: convert(event.locationInWindow, from: nil)), isEnabled(forSegment: index) else { return }
    window?.makeFirstResponder(self)
    pressedOrigin = index; pressedSegment = index; needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    let hit = index(at: convert(event.locationInWindow, from: nil))
    pressedSegment = hit == pressedOrigin ? hit : nil; needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    let origin = pressedOrigin
    pressedOrigin = nil; pressedSegment = nil; needsDisplay = true
    if let origin, index(at: convert(event.locationInWindow, from: nil)) == origin { activate(origin) }
  }
  private func activate(_ index: Int) {
    guard isEnabled, (0..<segmentCount).contains(index), isEnabled(forSegment: index) else { return }
    switch trackingMode {
    case .selectAny: setSelected(!isSelected(forSegment: index), forSegment: index)
    default: selectedSegment = index
    }
    if let action { _ = NSApp.sendAction(action, to: target, from: self) }
    if trackingMode == .momentary || trackingMode == .momentaryAccelerator { setSelected(false, forSegment: index) }
    updateIndicator(animated: true); needsDisplay = true
  }
  override func keyDown(with event: NSEvent) {
    guard isEnabled else { return }
    let step = [123, 126].contains(event.keyCode) ? -1 : [124, 125].contains(event.keyCode) ? 1 : 0
    if step != 0, segmentCount > 0, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
      var index = max(0, selectedSegment)
      for _ in 0..<segmentCount { index = (index + step + segmentCount) % segmentCount; if isEnabled(forSegment: index) { activate(index); break } }
    } else if [36, 49, 76].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              selectedSegment >= 0 { activate(selectedSegment) }
    else { super.keyDown(with: event) }
  }
  override func draw(_ dirtyRect: NSRect) {
    // Native AX or cell-based selection can bypass the Swift property setter.
    if presentation == .tabs && previousIndicatorSegment != selectedSegment { updateIndicator(animated: true) }
    let look = ModernControlColors(self)
    for (index, rect) in segmentFrames().enumerated() where rect.width > 0 {
      let selected = isSelected(forSegment: index), enabled = isEnabled && isEnabled(forSegment: index)
      let hovered = active && hoverSegment == index && enabled, pressed = active && pressedSegment == index && enabled
      let back = pressed ? look.pressed : hovered ? look.hover : selected && presentation == .modes ? look.modeSelected : .clear
      if back.alphaComponent > 0 {
        let resolved = (Self.reduceTransparencyOverride ?? ModernPalette.reduceTransparency) ? ModernPalette.opaqueTint(back, over: look.surface) : back
        resolved.setFill(); NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 2), xRadius: 7, yRadius: 7).fill()
      }
      let tint = !enabled ? look.disabled : selected || hovered ? look.text : look.muted
      let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingTail
      let label = label(forSegment: index) ?? ""
      let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: tint, .paragraphStyle: paragraph]
      let size = (label as NSString).size(withAttributes: attributes)
      let image = image(forSegment: index)
      let iconWidth = image == nil ? CGFloat.zero : ModernSpacing.icon
      let textWidth = min(ceil(size.width), max(0, rect.width - ModernSpacing.sm - iconWidth - (image != nil && !label.isEmpty ? ModernSpacing.sm : 0)))
      let gap = image != nil && !label.isEmpty ? ModernSpacing.sm : 0
      var x = rect.midX - (textWidth + iconWidth + gap) / 2
      if let image { ModernControlColors.draw(image, color: tint, in: NSRect(x: x, y: rect.midY - iconWidth / 2, width: iconWidth, height: iconWidth)); x += iconWidth + gap }
      (label as NSString).draw(in: NSRect(x: x, y: rect.midY - size.height / 2, width: textWidth, height: size.height), withAttributes: attributes)
    }
  }
}

/// Native radio semantics with exact custom hit regions rather than the
/// private NSSegmentedCell's differently-sized accessibility rectangles.
private final class ModernSegmentAccessibility: NSAccessibilityElement {
  weak var owner: ModernSegmentedControl?
  let index: Int
  init(owner: ModernSegmentedControl, index: Int) {
    self.owner = owner; self.index = index; super.init()
    setAccessibilityElement(true); setAccessibilityRole(.radioButton); setAccessibilityParent(owner)
  }
  override func accessibilityLabel() -> String? {
    guard let owner, (0..<owner.segmentCount).contains(index) else { return nil }
    return owner.label(forSegment: index) ?? owner.image(forSegment: index)?.accessibilityDescription
  }
  override func accessibilityFrame() -> NSRect { owner?.accessibleSegmentFrame(index) ?? .zero }
  override func isAccessibilitySelected() -> Bool { owner?.isSelected(forSegment: index) == true }
  override func accessibilityValue() -> Any? { NSNumber(value: isAccessibilitySelected()) }
  override func isAccessibilityEnabled() -> Bool { owner?.isEnabled == true && owner?.isEnabled(forSegment: index) == true }
  override func accessibilityPerformPress() -> Bool { owner?.accessibilityActivate(index) == true }
}

/// Resolve chrome against the control's effective appearance. Canvas tools can
/// intentionally be light inside dark chrome; no global accent is overwritten.
struct ModernControlColors {
  let surface, text, muted, line, accent, hover, pressed, modeSelected, disabled: NSColor
  init(_ view: NSView) {
    let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let match = dark == ModernPalette.dark
    surface = match ? ModernPalette.surface : ModernPalette.color(dark ? "#262629" : "#FAFAFB")
    text = match ? ModernPalette.text : ModernPalette.color(dark ? "#EEEEF0" : "#242630")
    muted = match ? ModernPalette.muted : ModernPalette.color(dark ? "#A0A0AA" : "#656973")
    line = match ? ModernPalette.line : ModernPalette.color(dark ? "#38383D" : "#E3E5EA")
    accent = match ? ModernPalette.accent : ModernPalette.color(dark ? "#9A85E8" : "#497FE0")
    hover = dark ? .white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.05)
    pressed = dark ? .white.withAlphaComponent(0.13) : .black.withAlphaComponent(0.11)
    modeSelected = dark ? .white.withAlphaComponent(0.14) : .black.withAlphaComponent(0.10)
    disabled = muted.blended(withFraction: 0.24, of: surface) ?? muted
  }
  static func draw(_ image: NSImage, color: NSColor, in available: NSRect) {
    let factor = min(available.width / max(1, image.size.width), available.height / max(1, image.size.height))
    let size = NSSize(width: image.size.width * factor, height: image.size.height * factor)
    let rect = NSRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2, width: size.width, height: size.height)
    if !image.isTemplate { image.draw(in: rect); return }
    let tinted = NSImage(size: size, flipped: false) { drawing in
      image.draw(in: drawing); color.setFill(); drawing.fill(using: .sourceAtop); return true
    }
    tinted.draw(in: rect)
  }
}

/// Match AppKit's quiet action hierarchy in the existing SwiftUI day planner.
/// Button still owns its keyboard shortcut and accessibility action.
struct ModernSwiftButtonStyle: ButtonStyle {
  enum Role { case plain, secondary, primary, icon, row }
  var role: Role = .plain
  var accent: Color = Color(nsColor: ModernPalette.accent)
  func makeBody(configuration: Configuration) -> some View { ButtonContent(configuration: configuration, role: role, accent: accent) }
  private struct ButtonContent: View {
    let configuration: Configuration
    let role: Role
    let accent: Color
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovering = false
    var body: some View {
      let dark = scheme == .dark
      let neutral = dark ? Color.white : Color.black
      let fill: Color = !enabled ? (role == .primary ? neutral.opacity(0.07) : .clear)
        : role == .primary ? accent : configuration.isPressed ? neutral.opacity(0.13)
        : hovering ? neutral.opacity(0.07) : role == .secondary ? neutral.opacity(0.045) : .clear
      let foreground: Color = !enabled ? .secondary : role == .primary ? Color(nsColor: ModernPalette.accentForeground) : .primary
      let background = reduceTransparency && fill != .clear
        ? Color(nsColor: ModernPalette.opaqueTint(NSColor(fill), over: ModernPalette.surface)) : fill
      configuration.label
        .foregroundStyle(foreground)
        .padding(.horizontal, role == .icon || role == .row ? 0 : ModernSpacing.md)
        .frame(minHeight: role == .row ? 0 : ModernSpacing.compactControl)
        .background(background, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
          RoundedRectangle(cornerRadius: 7).strokeBorder(focused && enabled ? accent : .clear, lineWidth: 1.25)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
  }
}

/// Shared D-family selector for SwiftUI editing forms. Same native pop-up and
/// action/keyboard/VoiceOver semantics as settings or calendar editors.
final class ModernPickerCoordinator: NSObject {
  var change: ((Int) -> Void)?
  @objc func selected(_ sender: NSPopUpButton) { change?(sender.indexOfSelectedItem) }
}
struct ModernSwiftPicker<Value: Hashable>: NSViewRepresentable {
  let label: String
  let choices: [(String, Value)]
  @Binding var selection: Value
  func makeCoordinator() -> ModernPickerCoordinator { ModernPickerCoordinator() }
  func makeNSView(context: Context) -> ModernPopUpButton {
    let pop = ModernPopUpButton(frame: .zero, pullsDown: false)
    pop.controlSize = .small; pop.font = .systemFont(ofSize: 12, weight: .medium)
    pop.setAccessibilityLabel(label); pop.target = context.coordinator
    pop.action = #selector(ModernPickerCoordinator.selected(_:))
    return pop
  }
  func updateNSView(_ pop: ModernPopUpButton, context: Context) {
    let titles = choices.map(\.0)
    if pop.itemArray.map(\.title) != titles { pop.removeAllItems(); pop.addItems(withTitles: titles); pop.invalidateIntrinsicContentSize() }
    if let index = choices.firstIndex(where: { $0.1 == selection }), pop.indexOfSelectedItem != index { pop.selectItem(at: index) }
    pop.isEnabled = context.environment.isEnabled
    context.coordinator.change = { index in if choices.indices.contains(index) { selection = choices[index].1 } }
    pop.needsDisplay = true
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
