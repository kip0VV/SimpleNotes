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
  @objc func toggleReadableNoteWidth() {
    defaults.set(!readableNoteWidth, forKey: "noteReadableWidth")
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
    guard !quickMode, floatingWorkspace?.standardLayout == true else { return }
    // The width bound scales with zoom so larger glyphs never shrink the
    // usable character count. AppKit continues tracking the text view width.
    let available = editorScroll.contentView.bounds.width
    guard available > 0 else { return }
    let desired = readableNoteWidth ? max(0, (available - 760 * CGFloat(noteZoom)) / 2) : 0
    var inset = editor.textContainerInset
    if abs(inset.width - desired) >= 0.5 {
      inset.width = desired
      editor.textContainerInset = inset
    }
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
