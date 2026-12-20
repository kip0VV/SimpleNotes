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
    guard !aligningOutline else { return }
    defer { updateOverlayThumb() }
    guard let outline = documentView as? NSOutlineView,
          let column = outline.tableColumns.first, contentView.bounds.width > 40 else { return }
    aligningOutline = true
    defer { aligningOutline = false }
    let clipWidth = contentView.bounds.width
    if abs(outline.frame.width - clipWidth) > 0.5 {
      outline.setFrameSize(CGSize(width: clipWidth, height: outline.frame.height))
    }
    // Keep trailing stars and folder counts outside the invisible drag target.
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
      guide.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
      guide.layer?.cornerRadius = 1.5
      addSubview(guide)
    }
    let frame = NSRect(x: indent, y: y - 1.5, width: max(30, bounds.width - indent - 8), height: 3)
    let wasHidden = guide.isHidden || guide.frame == .zero
    guide.isHidden = false
    if wasHidden {
      guide.frame = frame
    } else {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.12
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        guide.animator().frame = frame
      }
    }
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
