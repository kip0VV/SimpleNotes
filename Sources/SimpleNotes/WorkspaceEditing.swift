import Cocoa

final class WorkspaceNoteTabs: NSView {
  unowned let app: NotesApp
  private(set) var urls: [URL] = []
  private let stack = NSStackView()
  private let scroll = NSScrollView()
  init(app: NotesApp) {
    self.app = app; super.init(frame: .zero)
    scroll.drawsBackground = false; scroll.hasHorizontalScroller = false
    stack.orientation = .horizontal; stack.spacing = 6
    scroll.documentView = stack; addSubview(scroll)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() { super.layout(); scroll.frame = bounds }
  func record(_ url: URL?) {
    guard let url = url else { return }
    urls.removeAll { !FileManager.default.fileExists(atPath: $0.path) }
    if !urls.contains(url) { urls.append(url) }
    rebuild()
  }
  private func rebuild() {
    stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
    for (index, url) in urls.enumerated() {
      let button = ModernButton(title: url.deletingPathExtension().lastPathComponent, target: self, action: #selector(select(_:)))
      button.role = url == app.currentURL ? .secondary : .plain
      button.tag = index; button.toolTip = url.path
      button.lineBreakMode = .byTruncatingTail
      button.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
      let close = ModernButton(title: "×", target: self, action: #selector(closeTab(_:)))
      close.role = .plain; close.tag = index; close.toolTip = "Закрыть вкладку"
      let group = NSStackView(views: [button, close]); group.spacing = 1
      stack.addArrangedSubview(group)
    }
    stack.frame.size = stack.fittingSize
    needsLayout = true
  }
  @objc private func select(_ sender: NSButton) {
    guard urls.indices.contains(sender.tag) else { return }
    app.openNote(urls[sender.tag]); rebuild()
  }
  @objc private func closeTab(_ sender: NSButton) {
    guard urls.indices.contains(sender.tag) else { return }
    let url = urls[sender.tag]
    if url == app.currentURL, urls.count > 1 {
      let next = urls[sender.tag == 0 ? 1 : sender.tag - 1]
      app.openNote(next)
      guard app.currentURL == next else { return }
    }
    urls.removeAll { $0 == url }; rebuild(); app.floatingWorkspace?.refreshControls()
  }
}

/// A fixed overlay: selection controls never change text or panel geometry.
final class ContextFormatBar: NSView {
  unowned let app: NotesApp
  let heading = NSPopUpButton()
  private var activeRange = NSRange(location: 0, length: 0)
  private var dismissed: NSRange?
  init(app: NotesApp) {
    self.app = app; super.init(frame: .zero)
    wantsLayer = true; layer?.cornerRadius = 12; layer?.borderWidth = 0.5
    heading.addItems(withTitles: ["Текст", "H1", "H2", "H3", "H4", "H5", "H6"])
    heading.target = self; heading.action = #selector(changeHeading)
    heading.toolTip = "Чем больше # перед строкой, тем меньше заголовок."
    let colors: [(String, String)] = [("orange", "#DC9A64"), ("blue", "#75ACDD"), ("green", "#91B98C"), ("yellow", "#D3BD66"), ("pink", "#D28EA8"), ("purple", "#A18AD8")]
    let palette = NSPopUpButton(frame: .zero, pullsDown: true)
    palette.addItem(withTitle: "Цвет")
    let names = ["Оранжевый", "Синий", "Зелёный", "Жёлтый", "Розовый", "Фиолетовый"]
    for (group, title) in ["Текст", "Фон"].enumerated() {
      let menu = NSMenu(title: title)
      palette.menu?.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
      for (index, color) in colors.enumerated() {
        let item = menu.addItem(withTitle: names[index], action: #selector(apply(_:)), keyEquivalent: "")
        item.target = self; item.tag = group * colors.count + index
        item.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
          (EditorStyle.color(color.1) ?? .gray).setFill()
          NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
          return true
        }
      }
    }
    if let picker = app.makeColorControls().first as? NSPopUpButton,
       let style = picker.item(at: 1)?.copy() as? NSMenuItem {
      palette.menu?.addItem(style)
    }
    palette.menu?.addItem(.separator())
    palette.menu?.addItem(withTitle: "Сбросить цвет", action: #selector(clearColor), keyEquivalent: "").target = self
    let close = ModernButton(title: "×", target: self, action: #selector(hideBar)); close.role = .plain
    let more = NSPopUpButton(frame: .zero, pullsDown: true)
    more.addItem(withTitle: "•••")
    more.setAccessibilityLabel("Дополнительное форматирование")
    for (title, tag) in [("Нумерованный список", 4), ("Цитата", 6), ("Код", 7)] {
      let item = more.menu!.addItem(withTitle: title, action: #selector(formatItem(_:)), keyEquivalent: "")
      item.target = self; item.tag = tag
    }
    for popup in [heading, palette, more] { popup.isBordered = false; popup.controlSize = .small }
    let row = NSStackView(views: [heading]); row.spacing = 3
    for (symbol, name, tag) in [("bold", "Жирный", 1), ("italic", "Курсив", 2), ("list.bullet", "Список", 3), ("checklist", "Задачи", 5), ("link", "Ссылка", 8)] {
      let button = ModernButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: name)!, target: app, action: #selector(NotesApp.formatText(_:)))
      button.imagePosition = .imageOnly; button.tag = tag; button.toolTip = name; button.controlSize = .small
      row.addArrangedSubview(button)
    }
    for control in [palette, more, close] { row.addArrangedSubview(control) }
    row.translatesAutoresizingMaskIntoConstraints = false; addSubview(row)
    NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), row.centerYAnchor.constraint(equalTo: centerYAnchor)])
    isHidden = true
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func formatItem(_ item: NSMenuItem) {
    let control = NSButton(); control.tag = item.tag; app.formatText(control)
  }
  @objc private func hideBar() { dismissed = app.editor.selectedRange(); isHidden = true }
  func update() {
    guard !app.quickMode, app.mode.selectedSegment == 0 else { isHidden = true; return }
    let text = app.editor.string as NSString, selected = app.editor.selectedRange()
    guard selected.location <= text.length else { isHidden = true; return }
    activeRange = selected
    let regex = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\{([a-z-]+)\}"#)
    let colored = regex.matches(in: text as String, range: NSRange(location: 0, length: text.length)).first {
      selected.location >= $0.range(at: 1).location && NSMaxRange(selected) <= NSMaxRange($0.range(at: 1))
    }
    if let match = colored {
      activeRange = selected.length == 0 ? match.range(at: 1) : selected
    }
    let line = text.substring(with: text.lineRange(for: NSRange(location: selected.location, length: 0)))
    let hashes = line.prefix { $0 == "#" }.count
    heading.selectItem(at: min(6, hashes))
    if dismissed != selected { dismissed = nil }
    isHidden = dismissed != nil || !(selected.length > 0 || colored != nil || (hashes > 0 && hashes <= 6))
    layer?.backgroundColor = ModernPalette.surface.cgColor
    layer?.borderColor = ModernPalette.line.cgColor
  }
  @objc private func apply(_ sender: NSMenuItem) {
    let colors = ["orange", "blue", "green", "yellow", "pink", "purple"]
    guard activeRange.length > 0 else { app.status.stringValue = "Выдели слово для выбора цвета"; return }
    app.applyNoteColor((sender.tag < colors.count ? "text-" : "bg-") + colors[sender.tag % colors.count], range: activeRange)
    update()
  }
  @objc private func clearColor() { if activeRange.length > 0 { app.applyNoteColor("clear", range: activeRange) }; update() }
  @objc private func changeHeading() {
    let source = app.editor.string as NSString
    let lineRange = source.lineRange(for: app.editor.selectedRange())
    let line = source.substring(with: lineRange)
    let body = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
    let level = heading.indexOfSelectedItem
    let prefix = level == 0 ? "" : String(repeating: "#", count: level) + " "
    app.editor.insertText(prefix + body, replacementRange: lineRange)
    app.window.makeFirstResponder(app.editor); update()
  }
}

extension NotesApp {
  func textViewDidChangeSelection(_ notification: Notification) {
    floatingWorkspace?.updateContextFormatting()
  }
  @objc func showPDFSettings() {
    showSettings()
    guard let settings = settingsController else { return }
    if let current = currentURL {
      settings.pdfSelection = PDFNoteSelection(notes: settings.pdfSelection.notes, preferred: current)
      settings.refreshPDFNotes()
    } else {
      settings.pdfSelection.selectedIndex = -1
      settings.pdfNotes.select(nil)
      settings.pdfExport.isEnabled = false
      settings.pdfStatus.stringValue = "Сначала сохрани текущую заметку, затем экспортируй её в PDF."
    }
    settings.workspaceTabs?.selectTabViewItem(withIdentifier: "Экспорт PDF")
  }
}

final class WorkspaceActionsPopover: NSPopover {
  private var entries: [NSMenuItem] = []
  init(menu: NSMenu) {
    super.init()
    behavior = .transient; animates = false
    let controller = NSViewController(); let surface = NSView()
    surface.wantsLayer = true; surface.layer?.cornerRadius = 20; surface.layer?.masksToBounds = true
    surface.layer?.backgroundColor = ModernPalette.surface.cgColor
    controller.view = surface
    let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 3
    stack.translatesAutoresizingMaskIntoConstraints = false; surface.addSubview(stack)
    var items: [NSMenuItem] = []
    for item in menu.items.dropFirst() {
      if item.isSeparatorItem && (items.isEmpty || items.last!.isSeparatorItem) { continue }
      items.append(item)
    }
    while items.last?.isSeparatorItem == true { items.removeLast() }
    for item in items {
      if item.isSeparatorItem {
        let line = NSBox(); line.boxType = .separator; stack.addArrangedSubview(line)
        line.widthAnchor.constraint(equalToConstant: 210).isActive = true
      } else {
        let button = ModernButton(title: item.title, target: self, action: #selector(invoke(_:)))
        button.role = .plain; button.alignment = .left; button.tag = entries.count
        button.heightAnchor.constraint(equalToConstant: 29).isActive = true
        button.widthAnchor.constraint(equalToConstant: 210).isActive = true
        entries.append(item); stack.addArrangedSubview(button)
      }
    }
    NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12),
      stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -12)])
    contentViewController = controller; contentSize = NSSize(width: 234, height: stack.fittingSize.height + 24)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func invoke(_ sender: NSButton) {
    guard entries.indices.contains(sender.tag), let action = entries[sender.tag].action else { return }
    let item = entries[sender.tag]; close()
    NSApp.sendAction(action, to: item.target, from: item)
  }
}
