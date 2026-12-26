import Cocoa
import UniformTypeIdentifiers

struct EditorStyle: Codable {
  var fontName: String
  var fontSize: Double
  var background: String?
  var foreground: String?

  var valid: Bool {
    (10...28).contains(fontSize) && fontSize.isFinite
      && NSFont(name: fontName, size: fontSize) != nil
      && [background, foreground].allSatisfy { $0 == nil || Self.color($0!) != nil }
  }
  static func color(_ hex: String) -> NSColor? {
    guard hex.count == 7, hex.first == "#", let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return NSColor(srgbRed: Double((rgb >> 16) & 255) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
  }
}

extension NotesApp {
  var editorStyle: EditorStyle? {
    guard let data = defaults.data(forKey: "editorStyle"),
      let style = try? JSONDecoder().decode(EditorStyle.self, from: data), style.valid else { return nil }
    return style
  }
  /// A view preference, independent of the file/board and its save state.
  var readableNoteWidth: Bool {
    defaults.object(forKey: "noteReadableWidth") as? Bool ?? true
  }
  @objc func toggleReadableNoteWidth() { setReadableNoteWidth(!readableNoteWidth) }
  @objc func chooseReadableNoteWidth(_ sender: NSMenuItem) {
    setReadableNoteWidth(sender.tag == 1)
  }
  func setReadableNoteWidth(_ readable: Bool) {
    guard readableNoteWidth != readable else { return }
    defaults.set(readable, forKey: "noteReadableWidth")
    applyNoteContentWidth()
    floatingWorkspace?.layout()
    lastPreviewPayload = nil
    if mode.selectedSegment == 1 { renderMarkdown() }
  }
  /// Keep header measurement and the text column in the same coordinate
  /// system. The padding matches TextKit's first and last glyph positions.
  private var standardReadableTitleInset: CGFloat {
    guard !quickMode, floatingWorkspace?.standardLayout == true else { return 0 }
    let available = editorScroll.contentView.bounds.width
    guard available > 0 else { return 0 }
    let centering = readableNoteWidth ? max(0, (available - 760 * CGFloat(noteZoom)) / 2) : 0
    return centering + (editor.textContainer?.lineFragmentPadding ?? 0)
  }
  var noteTitleLayoutWidth: CGFloat {
    let scale = CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1)
    // The title and scroll share the same horizontal anchors in regular
    // mode, except the title's trailing constant follows headerScale.
    let baselineDelta = scaledConstraints.first { constraint, _ in
      (constraint.firstItem as? NSView) === titleField && constraint.firstAttribute == .trailing
    }.map { $0.1 * (scale - 1) } ?? 0
    return max(0, editorScroll.contentView.bounds.width + baselineDelta - 2 * standardReadableTitleInset)
  }
  func applyNoteContentWidth() {
    // Use only the original title anchors recorded during setup: no new
    // constraints, no accumulation on resize, and no preference mutations.
    // Header scaling still owns the original constants in legacy and quick.
    let titleInset = standardReadableTitleInset
    let scale = CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1)
    for (constraint, baseline) in scaledConstraints
      where (constraint.firstItem as? NSView) === titleField {
      switch constraint.firstAttribute {
      case .leading:
        let constant = baseline * scale + titleInset
        if abs(constraint.constant - constant) >= 0.5 { constraint.constant = constant }
      case .trailing:
        let constant = baseline * scale - titleInset
        if abs(constraint.constant - constant) >= 0.5 { constraint.constant = constant }
      default: break
      }
    }
    guard !quickMode, floatingWorkspace?.standardLayout == true else {
      // Mini-note and legacy floating workspace keep native width tracking.
      if let container = editor.textContainer, !container.widthTracksTextView {
        container.widthTracksTextView = true
      }
      return
    }
    // The text column owns its own width in standard mode. A panel resize
    // must not briefly lay out the document full-width, then lay it out again
    // with the readable inset. Update once from the final viewport geometry.
    let available = editorScroll.contentView.bounds.width
    guard available > 0, let container = editor.textContainer else { return }
    let columnWidth = readableNoteWidth ? min(available, 760 * CGFloat(noteZoom)) : available
    let desired = max(0, (available - columnWidth) / 2)
    if container.widthTracksTextView { container.widthTracksTextView = false }
    if abs(container.containerSize.width - columnWidth) >= 0.5 {
      container.containerSize = NSSize(width: columnWidth, height: container.containerSize.height)
    }
    var inset = editor.textContainerInset
    if abs(inset.width - desired) >= 0.5 { inset.width = desired; editor.textContainerInset = inset }
  }

  /// Keep the first visible line anchored across a user-triggered library
  /// toggle. Preserve the selection/caret and do not reload or edit the note.
  struct EditorScrollAnchor {
    let character: Int
    let lineOffset: CGFloat
  }
  func captureEditorScrollAnchor() -> EditorScrollAnchor? {
    guard mode.selectedSegment == 0, !quickMode, !editorScroll.isHiddenOrHasHiddenAncestor,
      let manager = editor.layoutManager, let container = editor.textContainer,
      manager.numberOfGlyphs > 0 else { return nil }
    let y = editor.visibleRect.minY - editor.textContainerOrigin.y
    guard y > 0 else { return nil }
    let index = min(manager.numberOfGlyphs - 1,
      manager.glyphIndex(for: CGPoint(x: container.lineFragmentPadding, y: y), in: container))
    let line = manager.lineFragmentRect(forGlyphAt: index, effectiveRange: nil)
    return .init(character: manager.characterIndexForGlyph(at: index), lineOffset: max(0, y - line.minY))
  }
  func restoreEditorScrollAnchor(_ anchor: EditorScrollAnchor) {
    guard mode.selectedSegment == 0, !quickMode, !editorScroll.isHiddenOrHasHiddenAncestor,
      let manager = editor.layoutManager, editor.textContainer != nil,
      anchor.character < (editor.string as NSString).length else { return }
    manager.ensureLayout(forCharacterRange: NSRange(location: anchor.character, length: 1))
    let glyph = manager.glyphIndexForCharacter(at: anchor.character)
    guard glyph < manager.numberOfGlyphs else { return }
    let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let y = line.minY + editor.textContainerOrigin.y + min(anchor.lineOffset, max(0, line.height - 1))
    let clip = editorScroll.contentView
    let point = editor.convert(NSPoint(x: editor.visibleRect.minX, y: y), to: clip)
    let target = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: point.y), size: clip.bounds.size))
    clip.scroll(to: target.origin)
    editorScroll.reflectScrolledClipView(clip)
  }
  func applyEditorStyle() {
    let style = editorStyle
    editor.font = style.flatMap { NSFont(name: $0.fontName, size: $0.fontSize * noteZoom) }
      ?? .systemFont(ofSize: 16 * noteZoom)
    editor.backgroundColor = EditorStyle.color(editorBackgroundHex) ?? .textBackgroundColor
    editor.textColor = EditorStyle.color(editorForegroundHex) ?? .textColor
    editor.insertionPointColor = isCustomTheme ? GraphitePalette.accent : (editor.textColor ?? .textColor)
    applyNoteContentWidth()
    lastPreviewPayload = nil
    if mode.selectedSegment == 1 { renderMarkdown() }
  }
  @objc func chooseEditorFont() {
    NSFontManager.shared.target = self
    NSFontManager.shared.setSelectedFont(editor.font ?? .systemFont(ofSize: 16), isMultiple: false)
    NSFontManager.shared.orderFrontFontPanel(nil)
  }
  @objc func changeFont(_ sender: NSFontManager) {
    let current = editorStyle
    let base = current.flatMap { NSFont(name: $0.fontName, size: $0.fontSize) } ?? .systemFont(ofSize: 16)
    let font = sender.convert(base)
    let style = EditorStyle(fontName: font.fontName, fontSize: min(28, max(10, font.pointSize)),
      background: current?.background, foreground: current?.foreground)
    defaults.set(try? JSONEncoder().encode(style), forKey: "editorStyle")
    applyEditorStyle()
  }
  @objc func importEditorStyle() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.message = "Стиль редактора: JSON с fontName, fontSize и необязательными background / foreground (#RRGGBB)."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let data = try Data(contentsOf: url)
      let style = try JSONDecoder().decode(EditorStyle.self, from: data)
      guard style.valid else { showError("Проверь шрифт, размер от 10 до 28 и цвета #RRGGBB."); return }
      defaults.set(try JSONEncoder().encode(style), forKey: "editorStyle")
      applyEditorStyle()
    } catch { showError("Не удалось загрузить стиль: \(error.localizedDescription)") }
  }
  @objc func resetEditorStyle() {
    defaults.removeObject(forKey: "editorStyle")
    applyEditorStyle()
  }
}
