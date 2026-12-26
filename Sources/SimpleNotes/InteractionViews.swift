import Cocoa
import QuartzCore
import WebKit

struct HorizontalSwipe {
  var horizontal: CGFloat = 0
  var vertical: CGFloat = 0
  var recognized = false
  var lastTime: TimeInterval = 0
  mutating func update(x: CGFloat, y: CGFloat, time: TimeInterval, began: Bool, ended: Bool)
    -> CGFloat?
  {
    if began || time - lastTime > 0.3 {
      horizontal = 0
      vertical = 0
      recognized = false
    }
    lastTime = time
    if ended {
      horizontal = 0
      vertical = 0
      recognized = false
      return nil
    }
    horizontal += x
    vertical += y
    guard !recognized, abs(horizontal) >= 16, abs(horizontal) > abs(vertical) * 1.35 else {
      return nil
    }
    recognized = true
    return horizontal
  }
}

final class ResizeHandle: NSView {
  var vertical = true
  var beginResize: (() -> Void)?
  var resize: ((CGFloat) -> Void)?
  var endResize: ((CGFloat) -> Void)?
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: vertical ? .resizeLeftRight : .resizeUpDown)
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    let bar =
      vertical
      ? NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height)
      : NSRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1)
    bar.fill()
    NSColor.tertiaryLabelColor.setFill()
    let grip =
      vertical
      ? NSRect(x: bounds.midX - 1.5, y: bounds.midY - 18, width: 3, height: 36)
      : NSRect(x: bounds.midX - 18, y: bounds.midY - 1.5, width: 36, height: 3)
    NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
  }
  override func mouseDown(with event: NSEvent) {
    let start = event.locationInWindow
    beginResize?()
    while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp {
        let current = next.locationInWindow
        endResize?(vertical ? current.x - start.x : current.y - start.y)
        break
      }
      let current = next.locationInWindow
      resize?(vertical ? current.x - start.x : current.y - start.y)
    }
  }
}
final class HoverContent: NSView {
  var moved: ((NSPoint) -> Void)?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach { removeTrackingArea($0) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseMoved(with event: NSEvent) {
    moved?(convert(event.locationInWindow, from: nil))
  }
}

final class DropGuide: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
/// Show our subtle row outline instead of AppKit's bright contextual highlight.
private func showQuietContextMenu(_ menu: NSMenu, event: NSEvent, table: NSTableView, row: Int) {
  let marker = DropGuide(frame: row >= 0 ? table.rect(ofRow: row).insetBy(dx: 5, dy: 3) : .zero)
  marker.wantsLayer = true
  marker.layer?.cornerRadius = 7
  marker.layer?.borderWidth = 0.5
  marker.layer?.borderColor = ModernPalette.muted.withAlphaComponent(0.12).cgColor
  if row >= 0 { table.addSubview(marker) }
  defer { marker.removeFromSuperview() }
  NSMenu.popUpContextMenu(menu, with: event, for: table)
}

final class QuietContextTable: NSTableView {
  private var contextRow: Int?
  override var clickedRow: Int { contextRow ?? super.clickedRow }
  override func rightMouseDown(with event: NSEvent) { _ = menu(for: event) }
  override func menu(for event: NSEvent) -> NSMenu? {
    guard let menu = menu else { return nil }
    contextRow = row(at: convert(event.locationInWindow, from: nil))
    defer { contextRow = nil }
    showQuietContextMenu(menu, event: event, table: self, row: clickedRow)
    return nil
  }
}

/// An overlay thumb only: no native slot, opaque backdrop, or reserved gutter.
final class SidebarNotesScroller: NSView {
  private var progress: CGFloat = 0
  private var proportion: CGFloat = 1
  private var dragStart: (y: CGFloat, progress: CGFloat)?
  var onScroll: ((CGFloat) -> Void)?
  override var isFlipped: Bool { true }
  override var isOpaque: Bool { false }

  var thumbRect: CGRect {
    let travel = bounds.height - 4
    guard travel > 12, proportion < 1 else { return .zero }
    let height = min(travel - 1, max(24, travel * proportion))
    return CGRect(x: bounds.maxX - 6, y: 2 + (travel - height) * progress,
                  width: 2.5, height: height)
  }

  func update(progress: CGFloat, proportion: CGFloat) {
    self.progress = min(1, max(0, progress))
    self.proportion = min(1, max(0, proportion))
    isHidden = thumbRect.isEmpty
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let rect = thumbRect
    guard !rect.isEmpty else { return }
    ModernPalette.accent.withAlphaComponent(dragStart == nil ? 0.55 : 0.85).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 1.25, yRadius: 1.25).fill()
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, let parent = superview, !thumbRect.isEmpty else { return nil }
    let hit = thumbRect.insetBy(dx: -5, dy: -2).intersection(bounds)
    return hit.contains(convert(point, from: parent)) ? self : nil
  }

  override func mouseDown(with event: NSEvent) {
    dragStart = (convert(event.locationInWindow, from: nil).y, progress)
    needsDisplay = true
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start = dragStart, !thumbRect.isEmpty else { return }
    let distance = bounds.height - 4 - thumbRect.height
    guard distance > 0 else { return }
    let dy = convert(event.locationInWindow, from: nil).y - start.y
    onScroll?(min(1, max(0, start.progress + dy / distance)))
  }

  override func mouseUp(with event: NSEvent) {
    dragStart = nil
    needsDisplay = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

/// Shared full-width scrolling for the library and Markdown editor.
class OverlayThumbScrollView: NSScrollView {
  let thumbHitWidth: CGFloat = 12
  let overlayThumb = SidebarNotesScroller(frame: .zero)

  func installOverlayThumb() {
    guard overlayThumb.superview == nil else { return }
    hasVerticalScroller = false
    overlayThumb.isHidden = true
    overlayThumb.onScroll = { [weak self] progress in
      guard let self else { return }
      let clip = self.contentView
      let document = clip.documentRect
      let range = max(0, document.height - clip.bounds.height)
      let offset = clip.isFlipped ? progress : 1 - progress
      clip.scroll(to: CGPoint(x: clip.bounds.minX, y: document.minY + offset * range))
      self.reflectScrolledClipView(clip)
    }
    addSubview(overlayThumb, positioned: .above, relativeTo: contentView)
    tile()
  }

  override func reflectScrolledClipView(_ clip: NSClipView) {
    super.reflectScrolledClipView(clip)
    guard clip === contentView else { return }
    updateOverlayThumb()
  }

  func updateOverlayThumb() {
    guard overlayThumb.superview === self else { return }
    let clip = contentView
    let viewport = clip.frame
    overlayThumb.frame = CGRect(x: viewport.maxX - thumbHitWidth, y: viewport.minY,
                                width: thumbHitWidth, height: viewport.height)
    let document = clip.documentRect
    let range = document.height - clip.bounds.height
    if range > 0.5 {
      let offset = (clip.bounds.minY - document.minY) / range
      overlayThumb.update(progress: clip.isFlipped ? offset : 1 - offset,
                          proportion: clip.bounds.height / document.height)
    } else {
      overlayThumb.update(progress: 0, proportion: 1)
    }
  }

  override func tile() {
    super.tile()
    updateOverlayThumb()
  }
}

/// Let floating-library rows follow width changes without crowding the thumb.
final class SidebarNotesScrollView: OverlayThumbScrollView {
  private var aligningOutline = false

  override func tile() {
    super.tile()
    alignOutlineWidth()
  }

  override func reflectScrolledClipView(_ clip: NSClipView) {
    super.reflectScrolledClipView(clip)
    if clip === contentView { alignOutlineWidth() }
  }

  private func alignOutlineWidth() {
    guard !aligningOutline else { return }
    guard let outline = documentView as? NSOutlineView,
          let column = outline.tableColumns.first, contentView.bounds.width > 40 else { return }
    aligningOutline = true
    defer { aligningOutline = false; updateOverlayThumb() }
    // Expansion/reload must not let AppKit stretch the column back across the
    // overlay thumb gutter. This scroll view is the sole owner of its width.
    if outline.columnAutoresizingStyle != .noColumnAutoresizing {
      outline.columnAutoresizingStyle = .noColumnAutoresizing
    }
    let clipWidth = contentView.bounds.width
    if abs(outline.frame.width - clipWidth) > 0.5 {
      outline.setFrameSize(CGSize(width: clipWidth, height: outline.frame.height))
    }
    let width = max(column.minWidth, clipWidth - thumbHitWidth - 4 - outline.intercellSpacing.width)
    if abs(column.width - width) > 0.5 { column.width = width }
  }
}

final class SnapOutline: NSOutlineView {
  private var contextRow: Int?
  override var clickedRow: Int { contextRow ?? super.clickedRow }
  override func rightMouseDown(with event: NSEvent) { _ = menu(for: event) }
  override func menu(for event: NSEvent) -> NSMenu? {
    guard let menu = menu else { return nil }
    contextRow = row(at: convert(event.locationInWindow, from: nil))
    defer { contextRow = nil }
    showQuietContextMenu(menu, event: event, table: self, row: clickedRow)
    return nil
  }

  let guide = DropGuide()
  func showGuide(at y: CGFloat, indent: CGFloat) {
    if guide.superview == nil {
      guide.wantsLayer = true
      guide.layer?.cornerRadius = 1.5
      addSubview(guide)
    }
    let next = NSRect(x: indent, y: y - 1.5, width: max(30, bounds.width - indent - 8), height: 3)
    // Drag targets must follow the actual validated insertion point immediately.
    // No tween/lag and no repeated work for the same target, including when
    // Reduce Motion is enabled. Reuse the lightweight view; never reload rows.
    guide.layer?.backgroundColor = ModernPalette.accent.cgColor
    if guide.frame != next { guide.frame = next }
    guide.isHidden = false
  }
  override func draggingExited(_ sender: NSDraggingInfo?) {
    guide.isHidden = true
    super.draggingExited(sender)
  }
}

// Text views receive touch events directly, including while editing or selecting text.
final class NotesTextView: NSTextView {
  var quickPlaceholder = false { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    if quickPlaceholder && string.isEmpty {
      ("Запиши мысль…" as NSString).draw(at: NSPoint(x: textContainerInset.width + 5,
        y: textContainerInset.height), withAttributes: [
          .font: font ?? NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.placeholderTextColor])
    }
  }
  var gestureHandler: ((NSEvent) -> Bool)?
  @objc func undo(_ sender: Any?) {
    guard undoManager?.canUndo == true else { return }
    undoManager?.undo()
    didChangeText()
  }
  @objc func redo(_ sender: Any?) {
    guard undoManager?.canRedo == true else { return }
    undoManager?.redo()
    didChangeText()
  }
  override func scrollWheel(with event: NSEvent) {
    if gestureHandler?(event) != true { super.scrollWheel(with: event) }
  }
  override func swipe(with event: NSEvent) {
    if gestureHandler?(event) != true { super.swipe(with: event) }
  }
  override func touchesBegan(with event: NSEvent) {
    _ = gestureHandler?(event)
    super.touchesBegan(with: event)
  }
  override func touchesMoved(with event: NSEvent) {
    _ = gestureHandler?(event)
    super.touchesMoved(with: event)
  }
  override func touchesEnded(with event: NSEvent) {
    _ = gestureHandler?(event)
    super.touchesEnded(with: event)
  }
  override func touchesCancelled(with event: NSEvent) {
    _ = gestureHandler?(event)
    super.touchesCancelled(with: event)
  }
}

// Keeps NSPopUpButton's item model and public selection/action API; only the
// transient menu presentation is replaced.
final class ModernPopUpButton: NSPopUpButton {
  private var hovering = false
  private var hoverTracking: NSTrackingArea?
  private var menuItem: NSMenuItem? {
    guard numberOfItems > 0 else { return nil }
    return pullsDown ? item(at: 0) : selectedItem ?? item(at: 0)
  }
  private var labelFont: NSFont { font ?? .systemFont(ofSize: 13, weight: .medium) }
  private var displayTitle: String { menuItem?.title ?? "" }
  private var isHovering: Bool { isEnabled && hovering && window?.isKeyWindow == true && NSApp.isActive }
  override class var defaultFocusRingType: NSFocusRingType { .default }
  override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
  override func drawFocusRingMask() {
    NSColor.black.setFill()
    NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 7, yRadius: 7).fill()
  }
  override var intrinsicContentSize: NSSize {
    let choices = pullsDown ? [displayTitle] : itemArray.map(\.title)
    let ideal = choices.map { ceil(($0 as NSString).size(withAttributes: [.font: labelFont]).width) }.max() ?? 0
    let icon: CGFloat = menuItem?.image == nil ? 0 : ModernSpacing.icon + ModernSpacing.sm
    let height = max(controlSize == .small ? ModernSpacing.compactControl : ModernSpacing.control,
      ceil(labelFont.ascender - labelFont.descender + labelFont.leading) + ModernSpacing.md)
    // Width follows content but a file name cannot consume the entire form.
    return NSSize(width: min(320, max(ModernSpacing.compactControl, ideal + icon + ModernSpacing.xxl + 11 + ModernSpacing.sm)), height: height)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTracking { removeTrackingArea(hoverTracking) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
    hoverTracking = area; addTrackingArea(area)
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    super.viewWillMove(toWindow: newWindow); hovering = false
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window {
      NotificationCenter.default.addObserver(self, selector: #selector(clearHover), name: NSWindow.didResignKeyNotification, object: window)
      NotificationCenter.default.addObserver(self, selector: #selector(clearHover), name: NSWindow.didBecomeKeyNotification, object: window)
    }
  }
  @objc private func clearHover() { hovering = false; needsDisplay = true }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let look = ModernControlColors(self)
    let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
    let backdrop = isHovering ? look.hover : isBordered ? look.hover.withAlphaComponent(0.035) : .clear
    if backdrop.alphaComponent > 0 {
      let fill = ModernPalette.reduceTransparency ? ModernPalette.opaqueTint(backdrop, over: look.surface) : backdrop
      fill.setFill(); outline.fill()
    }
    if isBordered {
      look.line.setStroke(); outline.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.75; outline.stroke()
    }
    let textColor = isEnabled ? look.text : look.disabled
    let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: textColor, .paragraphStyle: paragraph]
    let size = (displayTitle as NSString).size(withAttributes: attributes)
    var x: CGFloat = ModernSpacing.sm
    let image = menuItem?.image
    if let image {
      ModernControlColors.draw(image, color: textColor, in: NSRect(x: x, y: bounds.midY - 8, width: 16, height: 16)); x += 16 + ModernSpacing.xs
    }
    // Always retain the complete control hit target; chevron is a visual hint
    // following the actual displayed title, not a second tiny button.
    let arrowGap = ModernSpacing.dense, arrowWidth: CGFloat = 10
    let width = min(ceil(size.width), max(0, bounds.width - x - arrowGap - arrowWidth - ModernSpacing.sm))
    if width > 0 { (displayTitle as NSString).draw(in: NSRect(x: x, y: bounds.midY - size.height / 2, width: width, height: size.height), withAttributes: attributes) }
    let chevron = NSBezierPath()
    let arrowX = x + width + arrowGap
    let cy = bounds.midY
    let upward: CGFloat = (isFlipped ? -2 : 2) * (ModernDropdown.isPresenting(anchoredAt: self) ? -1 : 1)
    chevron.move(to: NSPoint(x: arrowX + 1, y: cy + upward)); chevron.line(to: NSPoint(x: arrowX + 5, y: cy - upward)); chevron.line(to: NSPoint(x: arrowX + 9, y: cy + upward))
    chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round; chevron.lineWidth = 1.15
    (isEnabled ? look.muted : look.disabled).setStroke(); chevron.stroke()
  }
  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    // Keep native focus/selection semantics; menu owns the originating
    // responder until Escape, outside click, or choosing a value.
    performClick(nil)
  }
  override func performClick(_ sender: Any?) {
    guard isEnabled, let menu else { return }
    hovering = false; needsDisplay = true
    ModernDropdown.present(menu: menu, anchor: self, owner: self)
  }
  override func keyDown(with event: NSEvent) {
    if [36, 49, 76, 125, 126].contains(event.keyCode) { performClick(nil) }
    else { super.keyDown(with: event) }
  }
  override func accessibilityPerformPress() -> Bool {
    guard isEnabled else { return false }
    performClick(nil); return true
  }
}

/// A borderless child window rather than a system speech bubble. The menu
/// remains an ordinary native AppKit view tree with target/actions and AX rows.
private final class DropdownPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

final class ModernDropdown: NSObject {
  private static var current: ModernDropdown?
  // Deterministic native QA can exercise accessibility branches without
  // changing the person's system preferences. Nil always uses AppKit.
  private static var reduceMotionOverride: Bool?
  private static var reduceTransparencyOverride: Bool?
  static func setAnimationAccessibilityOverride(reduceMotion: Bool?, reduceTransparency: Bool?) {
    reduceMotionOverride = reduceMotion
    reduceTransparencyOverride = reduceTransparency
  }
  private let panel = DropdownPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false)
  private weak var parentWindow: NSWindow?
  private var preferredEdge: NSRectEdge = .minY
  private var revealOffset = CGPoint.zero
  private var lifecycleTokens: [NSObjectProtocol] = []
  private var closing = false
  private weak var anchor: NSView?
  private weak var owner: ModernPopUpButton?
  private weak var previousResponder: NSResponder?
  private var stack: [NSMenu] = []
  private var skipsFirst = false
  private var items: [NSMenuItem?] = []
  private var rows: [DropdownRow] = []
  private var focused: Int?
  // The keyboard candidate is independent from a committed checked item.
  // Mouse/programmatic opening does not manufacture a focus outline.
  private var keyboardNavigation = false
  private var search = ""
  private var lastTyped: TimeInterval = 0
  private let body = DropdownBody()
  private let scroll = NSScrollView()
  private let document = DropdownBody()
  private var localMonitor: Any?

  static func present(menu: NSMenu, anchor: NSView, skipFirst: Bool = false,
                      appearance: NSAppearance? = nil, preferredEdge: NSRectEdge? = nil) {
    present(menu: menu, anchor: anchor, owner: nil, skipFirst: skipFirst,
            appearance: appearance, preferredEdge: preferredEdge)
  }

  static func isPresenting(anchoredAt anchor: NSView) -> Bool { current?.anchor === anchor }

  static func dismiss(anchoredAt anchor: NSView) {
    if let current, current.anchor === anchor { current.dismiss(restore: true) }
  }

  fileprivate static func present(menu: NSMenu, anchor: NSView, owner: ModernPopUpButton?,
                                  skipFirst: Bool = false, appearance: NSAppearance? = nil,
                                  preferredEdge: NSRectEdge? = nil) {
    if let current {
      let same = current.anchor === anchor
      current.dismiss(restore: true)
      if same { return }
    }
    guard let window = anchor.window, anchor.bounds.width > 0 else { return }
    let dropdown = ModernDropdown()
    (anchor as? ModernButton)?.resetTransientHighlight()
    dropdown.anchor = anchor
    dropdown.owner = owner
    dropdown.skipsFirst = skipFirst
    dropdown.previousResponder = window.firstResponder
    dropdown.keyboardNavigation = NSApp.currentEvent?.type == .keyDown
    dropdown.show(menu, at: anchor, appearance: appearance ?? anchor.effectiveAppearance,
                  preferredEdge: preferredEdge ?? (anchor.isFlipped ? .maxY : .minY))
  }

  private func show(_ menu: NSMenu, at anchor: NSView, appearance: NSAppearance, preferredEdge: NSRectEdge) {
    guard let parent = anchor.window else { return }
    parentWindow = parent
    self.preferredEdge = preferredEdge
    panel.identifier = NSUserInterfaceItemIdentifier("modernDropdownPanel")
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.hidesOnDeactivate = true
    panel.becomesKeyOnlyIfNeeded = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.animationBehavior = .none
    panel.appearance = appearance
    panel.collectionBehavior = [.transient, .ignoresCycle]
    body.appearance = appearance
    body.setAccessibilityElement(false)
    body.drawsPanel = true
    body.wantsLayer = true
    body.handleKey = { [weak self] in self?.key($0) == true }
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = true
    scroll.documentView = document
    document.setAccessibilityElement(false)
    body.addSubview(scroll)
    panel.contentView = body
    open(menu)
    guard !rows.isEmpty else { closeMenus(); return }
    Self.current = self
    owner?.needsDisplay = true
    parent.addChildWindow(panel, ordered: .above)
    let reduceMotion = Self.reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let reduceTransparency = Self.reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    if !reduceMotion && !reduceTransparency {
      // Only presentation-layer motion. Clicks and keyboard navigation use
      // the final frame from the first instant; closure is never animated.
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = 0.84; fade.toValue = 1; fade.duration = 0.14
      let shiftX = CABasicAnimation(keyPath: "transform.translation.x")
      shiftX.fromValue = revealOffset.x; shiftX.toValue = 0; shiftX.duration = 0.14
      let shiftY = CABasicAnimation(keyPath: "transform.translation.y")
      shiftY.fromValue = revealOffset.y; shiftY.toValue = 0; shiftY.duration = 0.14
      let reveal = CAAnimationGroup()
      reveal.animations = [fade, shiftX, shiftY]; reveal.duration = 0.14
      reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
      body.layer?.add(reveal, forKey: "dropdown.reveal")
    }
    // Install the presentation animation before the panel becomes visible.
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(body)
    let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, mouseDown]) { [weak self] event in
      guard let self else { return event }
      if event.type == .keyDown {
        guard event.window === self.panel || event.window === self.parentWindow else { return event }
        return self.key(event) ? nil : event
      }
      if event.window === self.panel { return event }
      if let anchor = self.anchor, event.window === anchor.window,
         anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
        // Toggle a currently open anchor without closing and re-opening it.
        self.dismiss(restore: true)
        return nil
      }
      // A genuine outside click must continue to its own target.
      self.dismiss(restore: false)
      return event
    }
    let center = NotificationCenter.default
    let closeNotifications: [(Notification.Name, AnyObject?)] = [
      (NSApplication.didResignActiveNotification, NSApp),
      (NSWindow.willCloseNotification, parent),
      (NSWindow.didMiniaturizeNotification, parent),
      (NSWindow.didMoveNotification, parent),
      (NSWindow.didResizeNotification, parent),
      (NSWindow.didResignKeyNotification, panel)
    ]
    lifecycleTokens = closeNotifications.map { name, object in
      center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
        self?.dismiss(restore: false)
      }
    }
  }

  /// Arrange against the anchor's actual screen, not the primary display.
  /// Menus near an edge open on the opposite side or scroll within available
  /// space; the 6pt gap makes the association clear without a speech tail.
  private func placement(for size: NSSize) -> (frame: NSRect, offset: CGPoint) {
    guard let anchor, let window = anchor.window else {
      return (NSRect(origin: .zero, size: size), .zero)
    }
    let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? window.screen ?? NSScreen.main
    let visible = (screen?.visibleFrame ?? window.frame).insetBy(dx: 8, dy: 8)
    let gap: CGFloat = 6
    let below = rect.minY - visible.minY - gap
    let above = visible.maxY - rect.maxY - gap
    let right = visible.maxX - rect.maxX - gap
    let left = rect.minX - visible.minX - gap
    let vertical = preferredEdge == .minY || preferredEdge == .maxY
    var x: CGFloat, y: CGFloat
    var offset = CGPoint.zero
    if vertical {
      let wantsBelow = preferredEdge == (anchor.isFlipped ? .maxY : .minY)
      let opensBelow = wantsBelow ? (below >= size.height || below >= above)
                                  : !(above >= size.height || above >= below)
      x = rect.midX >= visible.midX ? rect.maxX - size.width : rect.minX
      y = opensBelow ? rect.minY - gap - size.height : rect.maxY + gap
      // The flipped menu layer starts a few points closer to the anchor.
      offset.y = opensBelow ? -3 : 3
    } else {
      let wantsRight = preferredEdge == .maxX
      let opensRight = wantsRight ? (right >= size.width || right >= left)
                                  : !(left >= size.width || left >= right)
      x = opensRight ? rect.maxX + gap : rect.minX - gap - size.width
      y = rect.midY - size.height / 2
      offset.x = opensRight ? -3 : 3
    }
    x = max(visible.minX, min(x, visible.maxX - size.width))
    y = max(visible.minY, min(y, visible.maxY - size.height))
    return (NSRect(x: x, y: y, width: size.width, height: size.height), offset)
  }

  private func availableMenuHeight() -> CGFloat {
    guard let anchor, let window = anchor.window else { return 390 }
    let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? window.screen ?? NSScreen.main
    let visible = (screen?.visibleFrame ?? window.frame).insetBy(dx: 8, dy: 8)
    guard preferredEdge == .minY || preferredEdge == .maxY else {
      return min(390, max(90, visible.height))
    }
    return min(390, max(90, max(rect.minY - visible.minY - 6, visible.maxY - rect.maxY - 6)))
  }

  private func open(_ menu: NSMenu) {
    if owner == nil || !stack.isEmpty {
      menu.update()
    } else {
      // Selection items can deliberately have no action/target: the control
      // itself owns the action and AppKit auto-enable can't validate those rows.
      menu.delegate?.menuNeedsUpdate?(menu)
    }
    menu.delegate?.menuWillOpen?(menu)
    stack.append(menu)
    rebuild()
  }

  private func closeMenus() {
    for menu in stack.reversed() { menu.delegate?.menuDidClose?(menu) }
    stack.removeAll()
  }

  private func rebuild(returningTo priorItem: NSMenuItem? = nil) {
    guard let menu = stack.last else { return }
    let root = stack.count == 1
    let visible = ((root && (skipsFirst || owner?.pullsDown == true)) ? Array(menu.items.dropFirst()) : menu.items)
      .filter { !$0.isHidden }
    items = root ? visible.map(Optional.some) : [nil] + visible.map(Optional.some)
    focused = nil
    search = ""
    rows.forEach { $0.removeFromSuperview() }
    let font = NSFont.systemFont(ofSize: 13)
    let hasIcons = visible.contains { $0.image != nil }
    let imageWidth: CGFloat = hasIcons ? 29 : 9
    let contentWidth = visible.map { item -> CGFloat in
      let titleWidth = ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
      let shortcutWidth: CGFloat = item.keyEquivalent.isEmpty ? 0 : 55
      return titleWidth + imageWidth + 35 + shortcutWidth
    }.max() ?? 0
    let screenWidth = anchor?.window?.screen?.visibleFrame.width ?? 640
    let width: CGFloat = min(390, max(120, screenWidth - 32), max(168, max(anchor?.bounds.width ?? 0, contentWidth)))
    let maxHeight = availableMenuHeight()
    var y: CGFloat = 0
    rows = items.enumerated().map { index, item in
      let row = DropdownRow(item, reservesImage: hasIcons, chosen: item.map {
        owner?.pullsDown == false && owner?.selectedItem === $0
      } ?? false)
      row.frame = NSRect(x: 0, y: y, width: width - 2 * ModernSpacing.menuInset, height: item?.isSeparatorItem == true ? 9 : ModernSpacing.compactControl)
      y += row.frame.height
      row.target = self
      row.action = #selector(rowClicked(_:))
      row.tag = index
      row.onHover = { [weak self] in self?.setFocus(index, reveal: false) }
      document.addSubview(row)
      return row
    }
    let height = min(maxHeight, y + 2 * ModernSpacing.menuInset)
    body.frame.size = NSSize(width: width, height: height)
    let positioned = placement(for: body.frame.size)
    revealOffset = positioned.offset
    panel.setFrame(positioned.frame, display: panel.isVisible)
    if panel.isVisible { panel.invalidateShadow() }
    scroll.frame = NSRect(x: ModernSpacing.menuInset, y: ModernSpacing.menuInset, width: width - 2 * ModernSpacing.menuInset, height: height - 2 * ModernSpacing.menuInset)
    scroll.hasVerticalScroller = y > height - 2 * ModernSpacing.menuInset
    document.frame = NSRect(x: 0, y: 0, width: width - 2 * ModernSpacing.menuInset, height: y)
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    let desired = priorItem ?? (root && owner?.pullsDown == false ? owner?.selectedItem : nil)
    let checked = items.firstIndex { $0?.state == .on }
    let initial = desired.flatMap { selection in items.firstIndex { $0 === selection } }
      ?? checked ?? rows.firstIndex(where: { $0.isEnabled })
    setFocus(initial, reveal: true, keyboard: keyboardNavigation)
  }

  private func setFocus(_ index: Int?, reveal: Bool, keyboard: Bool = true) {
    keyboardNavigation = keyboard && reveal
    let candidate = index.flatMap { rows.indices.contains($0) && rows[$0].isEnabled ? $0 : nil }
    if let focused, rows.indices.contains(focused) { rows[focused].hasMenuFocus = false }
    focused = candidate
    if let candidate {
      rows[candidate].hasMenuFocus = keyboardNavigation
      if reveal { document.scrollToVisible(rows[candidate].frame) }
    }
  }

  private func move(_ step: Int) {
    let indices = rows.indices.filter { rows[$0].isEnabled }
    guard !indices.isEmpty else { return }
    let currentIndex = focused.flatMap { indices.firstIndex(of: $0) } ?? (step == 1 ? -1 : 0)
    setFocus(indices[(currentIndex + step + indices.count) % indices.count], reveal: true)
  }

  @objc private func rowClicked(_ row: NSButton) { keyboardNavigation = false; choose(row.tag) }

  private func back() {
    guard stack.count > 1, let removed = stack.popLast() else { return }
    removed.delegate?.menuDidClose?(removed)
    rebuild(returningTo: removed.supermenu?.items.first { $0.submenu === removed })
  }

  private func dismiss(restore: Bool) {
    guard !closing else { return }
    closing = true
    let parent = parentWindow
    let responder = previousResponder
    let wasKey = panel.isKeyWindow
    body.layer?.removeAnimation(forKey: "dropdown.reveal")
    if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
    lifecycleTokens.forEach(NotificationCenter.default.removeObserver)
    lifecycleTokens.removeAll()
    if Self.current === self { Self.current = nil }
    owner?.needsDisplay = true
    parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    (anchor as? ModernButton)?.resetTransientHighlight()
    closeMenus()
    if restore, let parent, parent.isVisible {
      if wasKey { parent.makeKey() }
      if let responder { parent.makeFirstResponder(responder) }
    }
  }

  private func choose(_ index: Int) {
    guard items.indices.contains(index), rows[index].isEnabled else { return }
    guard let item = items[index] else { back(); return }
    if let submenu = item.submenu {
      // NSMenu owns its hierarchy, but never let a malformed recursive menu
      // keep building views forever.
      guard !stack.contains(where: { $0 === submenu }) else { return }
      open(submenu)
      return
    }
    let control = owner
    if let control, item.menu === control.menu { control.select(item) }
    dismiss(restore: true)
    if let control, !control.pullsDown, let action = control.action {
      NSApp.sendAction(action, to: control.target, from: control)
    } else if let action = item.action {
      NSApp.sendAction(action, to: item.target, from: item)
    } else if let control, let action = control.action {
      NSApp.sendAction(action, to: control.target, from: control)
    }
  }

  private func key(_ event: NSEvent) -> Bool {
    guard panel.isVisible && !closing else { return false }
    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let typed = event.charactersIgnoringModifiers ?? ""
    let hasShortcutModifier = !flags.intersection([.command, .option, .control]).isEmpty
    if !typed.isEmpty, let index = items.indices.first(where: { index in
      guard let item = items[index], rows[index].isEnabled else { return false }
      let required = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
      return !item.keyEquivalent.isEmpty && item.keyEquivalent.caseInsensitiveCompare(typed) == .orderedSame && required == flags
    }) {
      choose(index)
      return true
    }
    guard !hasShortcutModifier else { return false }
    switch event.keyCode {
    case 53: dismiss(restore: true)
    case 36, 49, 76:
      keyboardNavigation = true
      if focused == nil { move(1) }
      if let focused { choose(focused) }
    case 123: keyboardNavigation = true; back()
    case 124:
      keyboardNavigation = true
      if let focused, items[focused]?.submenu != nil { choose(focused) }
    case 125: move(1)
    case 126: move(-1)
    case 115: setFocus(rows.firstIndex(where: { $0.isEnabled }), reveal: true)
    case 119: setFocus(rows.lastIndex(where: { $0.isEnabled }), reveal: true)
    case 48: dismiss(restore: true); return false
    default:
      guard let characters = event.characters, !characters.isEmpty,
        characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xf700...0xf8ff).contains($0.value) })
      else { return false }
      let now = ProcessInfo.processInfo.systemUptime
      let fragment = characters.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
      search = now - lastTyped > 0.8 ? fragment : search + fragment
      lastTyped = now
      func matching(_ prefix: String) -> Int? {
        items.indices.first { index in
          rows[index].isEnabled && items[index]?.title
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).hasPrefix(prefix) == true
        }
      }
      if let index = matching(search) { setFocus(index, reveal: true) }
      else if let index = matching(fragment) { search = fragment; setFocus(index, reveal: true) }
    }
    return true
  }

}

private struct DropdownLook {
  let surface: NSColor
  let line: NSColor
  let text: NSColor
  let muted: NSColor
  let hover: NSColor
  let pressed: NSColor
  let selected: NSColor
  let accent: NSColor

  init(_ appearance: NSAppearance) {
    let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    // Normally follows the app palette. A canvas can opt into a different tone.
    if dark == ModernPalette.dark {
      surface = ModernPalette.surface
      line = ModernPalette.line
      text = ModernPalette.text
      muted = ModernPalette.muted
      hover = ModernPalette.hover
      pressed = ModernPalette.pressed
    } else {
      surface = ModernPalette.color(dark ? "#262629" : "#FAFAFB")
      line = ModernPalette.color(dark ? "#38383D" : "#E3E5EA")
      text = ModernPalette.color(dark ? "#EEEEF0" : "#242630")
      muted = ModernPalette.color(dark ? "#A0A0AA" : "#727580")
      hover = dark ? .white.withAlphaComponent(0.06) : .black.withAlphaComponent(0.045)
      pressed = dark ? .white.withAlphaComponent(0.13) : .black.withAlphaComponent(0.11)
    }
    let baseAccent = dark == ModernPalette.dark ? ModernPalette.accent
      : ModernPalette.color(dark ? "#9A85E8" : "#497FE0")
    selected = ModernPalette.opaqueTint(baseAccent.withAlphaComponent(dark ? 0.15 : 0.09), over: surface)
    // On light surfaces (including a light canvas in a dark app), a slightly
    // deeper variant of the existing accent keeps the small check/focus legible.
    accent = dark ? baseAccent : baseAccent.blended(withFraction: 0.22, of: text) ?? baseAccent
  }
}

private final class DropdownBody: NSView {
  var handleKey: ((NSEvent) -> Bool)?
  var drawsPanel = false
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { handleKey != nil }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard drawsPanel else { return }
    let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    let look = DropdownLook(effectiveAppearance)
    look.surface.setFill()
    panel.fill()
    look.line.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.82).setStroke()
    panel.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.75
    panel.stroke()
  }
  override func keyDown(with event: NSEvent) {
    if handleKey?(event) != true { super.keyDown(with: event) }
  }
}

private final class DropdownRow: NSButton {
  private let item: NSMenuItem?
  private let reservesImage: Bool
  private let chosen: Bool
  var hasMenuFocus = false { didSet { needsDisplay = true } }
  private var hovered = false { didSet { needsDisplay = true } }
  var onHover: (() -> Void)?

  init(_ item: NSMenuItem?, reservesImage: Bool, chosen: Bool) {
    self.item = item
    self.reservesImage = reservesImage
    self.chosen = chosen
    super.init(frame: .zero)
    isBordered = false
    focusRingType = .none
    title = item?.title ?? "Назад"
    isEnabled = (item?.isEnabled ?? true) && item?.isSeparatorItem != true
    if item?.isSeparatorItem == true {
      setAccessibilityElement(false)
    } else {
      setAccessibilityRole(.menuItem)
      setAccessibilityLabel(title)
      if chosen || item?.state == .on { setAccessibilityValue("Выбрано") }
      else if item?.state == .mixed { setAccessibilityValue("Частично выбрано") }
    }
  }
  required init?(coder: NSCoder) { nil }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = isEnabled; onHover?() }
  override func mouseExited(with event: NSEvent) { hovered = false }

  private var hint: String {
    guard let item, !item.keyEquivalent.isEmpty else { return "" }
    let flags = item.keyEquivalentModifierMask
    return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
      + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
  }

  override func draw(_ dirtyRect: NSRect) {
    let look = DropdownLook(effectiveAppearance)
    if item?.isSeparatorItem == true {
      look.line.setFill()
      NSRect(x: 4, y: bounds.midY.rounded(), width: bounds.width - 8, height: 1).fill()
      return
    }
    let selectionShape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 1), xRadius: 6, yRadius: 6)
    let isChecked = chosen || item?.state == .on || item?.state == .mixed
    // Persistent choice, temporary pointer feedback and keyboard outline are
    // separate layers. A hover or arrow key never changes the model/checkmark.
    if isChecked { look.selected.setFill(); selectionShape.fill() }
    if isEnabled && (hovered || isHighlighted) {
      let backdrop = isChecked ? look.selected : look.surface
      ModernPalette.opaqueTint(isHighlighted ? look.pressed : look.hover, over: backdrop).setFill()
      selectionShape.fill()
    }
    if hasMenuFocus && isEnabled {
      look.accent.setStroke()
      selectionShape.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2 : 1
      selectionShape.stroke()
    }
    let color = isEnabled ? look.text : look.muted
    func glyph(_ value: String, x: CGFloat, size: CGFloat = 11, color: NSColor) {
      let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color]
      let string = value as NSString
      string.draw(at: NSPoint(x: x, y: floor((bounds.height - string.size(withAttributes: attrs).height) / 2)), withAttributes: attrs)
    }
    if let image = item?.image {
      // SF/template art must be recolored for the resolved menu appearance.
      // Authored bitmap/color swatches are not templates and retain their hue.
      let sourceSize = image.size
      let factor = min(15 / max(1, sourceSize.width), 15 / max(1, sourceSize.height))
      let size = NSSize(width: max(1, sourceSize.width * factor), height: max(1, sourceSize.height * factor))
      let frame = NSRect(x: 7 + (15 - size.width) / 2, y: floor((bounds.height - size.height) / 2),
        width: size.width, height: size.height)
      let display: NSImage
      if image.isTemplate {
        display = NSImage(size: size, flipped: false) { rect in
          image.draw(in: rect)
          look.muted.setFill(); rect.fill(using: .sourceAtop)
          return true
        }
      } else { display = image }
      display.draw(in: frame, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.5,
        respectFlipped: true, hints: nil)
    }
    let marker = item?.submenu != nil ? "›" : chosen || item?.state == .on ? "✓" : item?.state == .mixed ? "−" : ""
    let trailing = marker.isEmpty ? 8.0 : 24.0
    if marker == "›" {
      let x = bounds.width - 14, y = bounds.midY
      let arrow = NSBezierPath(); arrow.move(to: NSPoint(x: x - 2, y: y - 3)); arrow.line(to: NSPoint(x: x + 1, y: y)); arrow.line(to: NSPoint(x: x - 2, y: y + 3))
      look.muted.setStroke(); arrow.lineWidth = 1.15; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round; arrow.stroke()
    } else if !marker.isEmpty { glyph(marker, x: bounds.width - 17, color: isEnabled ? look.accent : look.muted) }
    let hintWidth = hint.isEmpty ? 0 : ceil((hint as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width) + 9
    if !hint.isEmpty { glyph(hint, x: bounds.width - trailing - hintWidth + 4, color: look.muted) }
    let leading: CGFloat = reservesImage ? 29 : 8
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color, .paragraphStyle: style]
    let text = item == nil ? "‹  Назад" : title
    let height = (text as NSString).size(withAttributes: attrs).height
    (text as NSString).draw(with: NSRect(x: leading, y: floor((bounds.height - height) / 2),
      width: max(1, bounds.width - leading - trailing - hintWidth), height: height),
      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
  }
}
