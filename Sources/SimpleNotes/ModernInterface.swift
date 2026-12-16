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
  static var muted: NSColor { dark ? color("#A0A0AA") : color("#727580") }
  static var accent: NSColor { UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? GraphitePalette.accent : color(dark ? "#9A85E8" : "#497FE0") }
  static var selection: NSColor { accent.withAlphaComponent(dark ? 0.19 : 0.12) }
  static var hover: NSColor { dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.04) }
  static var canvasHex: String { dark ? (UserDefaults.standard.string(forKey: "appearance") == "matteOrange" ? "#211C18" : "#1C1C1F") : "#FFFFFF" }
  static var textHex: String { dark ? "#EEEEF0" : "#242630" }
  static func color(_ hex: String) -> NSColor { EditorStyle.color(hex)! }
}

final class ModernButton: NSButton {
  enum Role { case plain, secondary, primary, danger }
  var role = Role.plain { didSet { needsDisplay = true } }
  private var hovering = false
  private var displayTitle: String { imagePosition == .imageOnly || (image != nil && title == "Button") ? "" : title }
  override var intrinsicContentSize: NSSize {
    let height: CGFloat = controlSize == .small ? 28 : 32
    let textWidth = (displayTitle as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium)]).width
    return NSSize(width: displayTitle.isEmpty ? height : ceil(textWidth) + 24 + (image == nil ? 0 : 24), height: height)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let background: NSColor
    if role == .primary { background = ModernPalette.accent.withAlphaComponent(isEnabled ? 1 : 0.4) }
    else if state == .on { background = ModernPalette.selection }
    else if hovering || isHighlighted { background = ModernPalette.hover }
    else { background = role == .secondary ? ModernPalette.hover : .clear }
    background.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    let color: NSColor = !isEnabled ? ModernPalette.muted.withAlphaComponent(0.5)
      : role == .primary ? .white : role == .danger ? .systemRed : ModernPalette.text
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
    titleField.focusRingType = .none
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
    searchField.focusRingType = .none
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
    (saveNoteButton as? ModernButton)?.role = .primary
    saveNoteButton?.title = "Сохранить"
    saveNoteButton?.toolTip = "Сохранить заметку · ⌘↩"
    libraryButton.contentTintColor = ModernPalette.accent
    libraryController?.applyModernStyle()
  }
}
