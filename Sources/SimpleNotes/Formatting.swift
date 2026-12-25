import Cocoa

extension NotesApp {
  func makeFormattingBar() -> NSStackView {
    let items: [(String, String, Int)] = [
      ("bold", "Жирный · ⌘B", 1), ("italic", "Курсив · ⌘I", 2),
      ("list.bullet", "Маркированный список", 3), ("checklist", "Задачи", 5),
      ("link", "Ссылка · ⌘K", 8),
    ]
    var controls: [NSView] = items.map { symbol, title, tag in
      let button = ModernButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title)!,
        target: self, action: #selector(formatText(_:)))
      button.bezelStyle = .texturedRounded
      button.tag = tag
      button.toolTip = title
      button.setAccessibilityLabel(title)
      button.widthAnchor.constraint(equalToConstant: 28).isActive = true
      return button
    }
    let more = ModernPopUpButton(frame: .zero, pullsDown: true)
    more.addItem(withTitle: "Ещё")
    for (title, tag) in [("Заголовок 1", 101), ("Заголовок 2", 102), ("Заголовок 3", 103),
                         ("Нумерованный список", 4), ("Цитата", 6), ("Код", 7)] {
      more.addItem(withTitle: title)
      more.lastItem?.tag = tag
    }
    more.target = self
    more.action = #selector(formatText(_:))
    more.setAccessibilityLabel("Дополнительное форматирование")
    controls.append(contentsOf: makeColorControls())
    controls.append(more)
    let bar = NSStackView(views: controls)
    bar.spacing = 4
    bar.alignment = .centerY
    bar.setAccessibilityLabel("Форматирование заметки")
    return bar
  }

  @objc func formatText(_ sender: NSControl) {
    guard !isBoardWorkspaceActive, floatingWorkspace?.isFullPlanningVisible != true else { return }
    let tag = (sender as? NSPopUpButton)?.selectedItem?.tag ?? sender.tag
    guard tag > 0 else { return }
    formatText(tag, range: editor.selectedRange())
  }

  func formatText(_ tag: Int, range original: NSRange) {
    guard !isBoardWorkspaceActive, floatingWorkspace?.isFullPlanningVisible != true else { return }
    if mode.selectedSegment != 0 { mode.selectedSegment = 0; changeMode() }
    let text = editor.string as NSString
    var range = original
    guard NSMaxRange(range) <= text.length else { return }
    var selected = text.substring(with: range)
    var replacement = ""
    var selection = NSRange(location: 0, length: 0)
    if (tag == 1 || tag == 2), !selected.isEmpty {
      let delimiter = tag == 1 ? "**" : "_"
      let width = delimiter.utf16.count
      let pattern = tag == 1 ? "(?<!\\*)\\*\\*(?!\\*)([^*\\n]+)(?<!\\*)\\*\\*(?!\\*)" : "(?<!_)_(?!_)([^_\\n]+)(?<!_)_(?!_)"
      let matches = (try? NSRegularExpression(pattern: pattern))?.matches(
        in: editor.string, range: NSRange(location: 0, length: text.length)) ?? []
      if let match = matches.first(where: { $0.range == range || $0.range(at: 1) == range }) {
        range = match.range
        replacement = text.substring(with: match.range(at: 1))
        selection = NSRange(location: 0, length: replacement.utf16.count)
      } else if matches.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) {
        return
      } else {
        let core = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty, !core.contains(where: \.isNewline), !core.contains(delimiter) else { return }
        let inner = (selected as NSString).range(of: core)
        guard inner.location != NSNotFound else { return }
        range = NSRange(location: range.location + inner.location, length: inner.length)
        replacement = delimiter + core + delimiter
        selection = NSRange(location: width, length: inner.length)
      }
    } else if tag >= 100 || (3...6).contains(tag) {
      range = text.lineRange(for: range)
      selected = text.substring(with: range)
      let trailingNewline = selected.hasSuffix("\n")
      var lines = selected.components(separatedBy: "\n")
      if trailingNewline { lines.removeLast() }
      if lines == [""] { lines = [tag >= 100 ? "Заголовок" : "Текст"] }
      let prefixes: [Int: String] = [3: "- ", 5: "- [ ] ", 6: "> "]
      replacement =
        lines.enumerated().map { index, line in
          let prefix: String
          if tag >= 100 {
            prefix = String(repeating: "#", count: tag - 100) + " "
          } else if tag == 4 {
            prefix = "\(index + 1). "
          } else {
            prefix = prefixes[tag] ?? ""
          }
          return prefix + line
        }.joined(separator: "\n") + (trailingNewline ? "\n" : "")
      selection = NSRange(location: 0, length: (replacement as NSString).length)
    } else {
      if selected.isEmpty { selected = tag == 8 ? "Текст ссылки" : "Текст" }
      let prefix: String
      let suffix: String
      switch tag {
      case 1:
        prefix = "**"
        suffix = "**"
      case 2:
        prefix = "*"
        suffix = "*"
      case 7:
        prefix = selected.contains("\n") ? "```\n" : "`"
        suffix = selected.contains("\n") ? "\n```" : "`"
      default:
        let alert = NSAlert()
        alert.messageText = "Добавить ссылку"
        alert.informativeText = "Введи адрес страницы"
        let address = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        address.placeholderString = "https://example.com"
        alert.accessoryView = address
        alert.addButton(withTitle: "Вставить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = address
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let url = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        prefix = "["
        suffix = "](<" + url.replacingOccurrences(of: ">", with: "%3E") + ">)"
      }
      replacement = prefix + selected + suffix
      selection = NSRange(
        location: (prefix as NSString).length, length: (selected as NSString).length)
    }
    editor.insertText(replacement, replacementRange: range)
    editor.setSelectedRange(
      NSRange(location: range.location + selection.location, length: selection.length))
    editor.scrollRangeToVisible(editor.selectedRange())
    window.makeFirstResponder(editor)
  }
}
