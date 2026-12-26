import Cocoa

/// A read-only native picker of indexed notes. The caller owns identity creation,
/// validation at insertion time, the editor selection and the actual Markdown write.
final class NativeNoteLinkPicker: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate,
  NSTableViewDataSource, NSTableViewDelegate {
  private struct Entry {
    let url: URL
    let title: String
    let relativePath: String
    let searchText: String
  }
  private weak var parentWindow: NSWindow?
  private var completion: ((URL?) -> Void)?
  private var presented = false
  private var finishing = false
  private var chosenURL: URL?
  private let entries: [Entry]
  private let emptyTitle: String
  private var matches: [Entry] = []
  private let search = NSSearchField()
  private let results = NSTableView()
  private let feedback = NSTextField(labelWithString: "")
  private let insertButton = ModernButton(title: "Вставить ссылку", target: nil, action: nil)
  private let cancelButton = ModernButton(title: "Отмена", target: nil, action: nil)

  init(owner: NSWindow, candidates: [URL], current: URL?, root: URL,
       title: String = "Ссылка на заметку", confirmTitle: String = "Вставить ссылку",
       emptyTitle: String = "Нет других заметок для ссылки",
       completion: @escaping (URL?) -> Void) {
    self.parentWindow = owner
    self.completion = completion
    self.emptyTitle = emptyTitle
    let root = root.standardizedFileURL
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    let resolvedRoot = root.resolvingSymlinksInPath().path
    let resolvedPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
    let currentPath = current?.standardizedFileURL.resolvingSymlinksInPath().path
    var seen = Set<String>()
    let supported = Set(["md", "markdown", "txt"])
    self.entries = candidates.compactMap { candidate -> Entry? in
      guard candidate.isFileURL, supported.contains(candidate.pathExtension.lowercased()) else { return nil }
      let url = candidate.standardizedFileURL
      guard url.path.hasPrefix(rootPath) else { return nil }
      let resolvedPath = url.resolvingSymlinksInPath().path
      guard resolvedPath.hasPrefix(resolvedPrefix), resolvedPath != currentPath,
            seen.insert(resolvedPath).inserted else { return nil }
      let title = url.deletingPathExtension().lastPathComponent
      let path = String(url.path.dropFirst(rootPath.count))
      return Entry(url: url, title: title, relativePath: path,
        searchText: (title + " " + path).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
    }.sorted {
      let result = $0.title.localizedStandardCompare($1.title)
      return result == .orderedSame ? $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        : result == .orderedAscending
    }
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 390),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init(window: panel)
    panel.title = title
    panel.appearance = owner.effectiveAppearance
    panel.backgroundColor = ModernPalette.surface
    insertButton.title = confirmTitle
    panel.minSize = NSSize(width: 350, height: 310)
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    buildContent(in: panel)
    applyFilter()
  }

  required init?(coder: NSCoder) { nil }

  private func buildContent(in panel: NSPanel) {
    let body = NSView()
    panel.contentView = body
    body.setAccessibilityElement(false)
    body.wantsLayer = true
    body.layer?.backgroundColor = ModernPalette.surface.cgColor
    search.placeholderString = "Найти заметку по названию или папке"
    search.delegate = self
    search.target = self
    search.action = #selector(searchChanged)
    search.sendsSearchStringImmediately = true
    search.sendsWholeSearchString = false
    search.focusRingType = .default
    search.identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.search")
    search.setAccessibilityIdentifier("noteLinkPicker.search")
    search.setAccessibilityLabel("Поиск заметки")

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("noteLinkPicker.title"))
    column.resizingMask = .autoresizingMask
    results.addTableColumn(column)
    results.headerView = nil
    results.backgroundColor = ModernPalette.canvas
    results.rowHeight = 42
    results.intercellSpacing = NSSize(width: 0, height: 2)
    results.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    results.allowsMultipleSelection = false
    results.allowsEmptySelection = true
    results.dataSource = self
    results.delegate = self
    results.target = self
    results.doubleAction = #selector(confirmDoubleClick)
    results.identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.results")
    results.setAccessibilityIdentifier("noteLinkPicker.results")
    results.setAccessibilityLabel("Подходящие заметки")
    let scroll = NSScrollView()
    scroll.documentView = results
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 8
    scroll.layer?.masksToBounds = true
    scroll.layer?.borderWidth = 1
    scroll.layer?.borderColor = ModernPalette.line.cgColor
    scroll.backgroundColor = ModernPalette.canvas
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true

    feedback.font = .systemFont(ofSize: 12)
    feedback.textColor = ModernPalette.muted
    feedback.identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.feedback")
    feedback.setAccessibilityIdentifier("noteLinkPicker.feedback")
    feedback.lineBreakMode = .byTruncatingTail
    feedback.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cancelButton.target = self
    cancelButton.action = #selector(cancelButtonClicked)
    cancelButton.keyEquivalent = "\u{1b}"
    cancelButton.role = .secondary
    cancelButton.isBordered = false
    cancelButton.focusRingType = .default
    cancelButton.font = .systemFont(ofSize: 13, weight: .medium)
    cancelButton.setAccessibilityLabel(cancelButton.title)
    cancelButton.identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.cancel")
    cancelButton.setAccessibilityIdentifier("noteLinkPicker.cancel")
    insertButton.target = self
    insertButton.action = #selector(confirmSelection)
    insertButton.keyEquivalent = "\r"
    insertButton.role = .primary
    insertButton.isBordered = false
    insertButton.focusRingType = .default
    insertButton.font = .systemFont(ofSize: 13, weight: .medium)
    insertButton.setAccessibilityLabel(insertButton.title)
    insertButton.identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.insert")
    insertButton.setAccessibilityIdentifier("noteLinkPicker.insert")
    panel.defaultButtonCell = insertButton.cell as? NSButtonCell

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let footer = NSStackView(views: [feedback, spacer, cancelButton, insertButton])
    footer.orientation = .horizontal
    footer.alignment = .centerY
    footer.spacing = ModernSpacing.sm
    for view in [search, scroll, footer] {
      view.translatesAutoresizingMaskIntoConstraints = false
      body.addSubview(view)
    }
    NSLayoutConstraint.activate([
      search.topAnchor.constraint(equalTo: body.topAnchor, constant: 16),
      search.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 16),
      search.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -16),
      search.heightAnchor.constraint(equalToConstant: 28),
      scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: ModernSpacing.md),
      scroll.leadingAnchor.constraint(equalTo: search.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: search.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
      footer.leadingAnchor.constraint(equalTo: search.leadingAnchor),
      footer.trailingAnchor.constraint(equalTo: search.trailingAnchor),
      footer.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -16),
      footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
    ])
    search.nextKeyView = results
    results.nextKeyView = cancelButton
    cancelButton.nextKeyView = insertButton
    insertButton.nextKeyView = search
  }

  func present() {
    guard !presented, !finishing else { return }
    guard let owner = parentWindow, let panel = window, owner.attachedSheet == nil else {
      finishing = true
      deliver(nil)
      return
    }
    presented = true
    owner.beginSheet(panel) { [weak self] response in
      guard let self else { return }
      self.finishing = true
      panel.orderOut(nil)
      self.deliver(response == .OK ? self.chosenURL : nil)
    }
    panel.makeFirstResponder(search)
  }

  /// Cancel leaves the caller's document and selection untouched.
  func cancel() { finish(nil) }
  @objc private func cancelButtonClicked() { cancel() }
  @objc private func searchChanged() { applyFilter() }
  func controlTextDidChange(_ obj: Notification) {
    if (obj.object as? NSSearchField) === search { applyFilter() }
  }

  private func applyFilter() {
    let oldSelection = selectedURL
    let query = search.stringValue.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    matches = words.isEmpty ? entries : entries.filter { entry in words.allSatisfy { entry.searchText.contains($0) } }
    results.reloadData()
    if let oldSelection, let row = matches.firstIndex(where: { $0.url == oldSelection }) {
      results.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      results.scrollRowToVisible(row)
    } else if !matches.isEmpty {
      results.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
      results.scrollRowToVisible(0)
    } else {
      results.deselectAll(nil)
    }
    feedback.stringValue = entries.isEmpty ? emptyTitle
      : matches.isEmpty ? "Ничего не найдено" : "Заметок: \(matches.count)"
    updateInsertButton()
  }

  private var selectedURL: URL? {
    let row = results.selectedRow
    return matches.indices.contains(row) ? matches[row].url : nil
  }
  private func updateInsertButton() { insertButton.isEnabled = !finishing && selectedURL != nil }
  private func moveSelection(_ offset: Int) {
    guard !matches.isEmpty else { return }
    let row = results.selectedRow < 0 ? (offset > 0 ? 0 : matches.count - 1)
      : min(matches.count - 1, max(0, results.selectedRow + offset))
    results.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    results.scrollRowToVisible(row)
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    guard control === search else { return false }
    switch commandSelector {
    case #selector(NSResponder.moveDown(_:)): moveSelection(1); return true
    case #selector(NSResponder.moveUp(_:)): moveSelection(-1); return true
    case #selector(NSResponder.insertNewline(_:)): confirmSelection(); return true
    case #selector(NSResponder.cancelOperation(_:)): cancel(); return true
    default: return false
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { matches.count }
  func tableViewSelectionDidChange(_ notification: Notification) { updateInsertButton() }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ModernRowView() }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard matches.indices.contains(row) else { return nil }
    let entry = matches[row]
    let identifier = NSUserInterfaceItemIdentifier("noteLinkPicker.row")
    let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? LinkPickerRow) ?? LinkPickerRow(identifier: identifier)
    cell.configure(title: entry.title, path: entry.relativePath)
    return cell
  }
  @objc private func confirmDoubleClick() {
    guard matches.indices.contains(results.clickedRow) else { return }
    finish(matches[results.clickedRow].url)
  }
  @objc private func confirmSelection() {
    guard let url = selectedURL else { return }
    finish(url)
  }
  private func finish(_ url: URL?) {
    guard !finishing else { return }
    finishing = true
    chosenURL = url
    if let panel = window, let parent = panel.sheetParent {
      parent.endSheet(panel, returnCode: url == nil ? .cancel : .OK)
    } else {
      window?.orderOut(nil)
      deliver(url)
    }
  }
  private func deliver(_ url: URL?) {
    let callback = completion
    completion = nil
    callback?(url)
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool { cancel(); return false }
}

private final class LinkPickerRow: NSTableCellView {
  private let titleLabel = NSTextField(labelWithString: "")
  private let pathLabel = NSTextField(labelWithString: "")
  init(identifier: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    self.identifier = identifier
    titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    pathLabel.font = .systemFont(ofSize: 11)
    titleLabel.textColor = ModernPalette.text
    pathLabel.textColor = ModernPalette.muted
    for field in [titleLabel, pathLabel] {
      field.lineBreakMode = .byTruncatingTail
      field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      field.translatesAutoresizingMaskIntoConstraints = false
      addSubview(field)
    }
    textField = titleLabel
    NSLayoutConstraint.activate([
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
      pathLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
      pathLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
      pathLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
      pathLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
    ])
  }
  required init?(coder: NSCoder) { nil }
  func configure(title: String, path: String) {
    titleLabel.stringValue = title
    pathLabel.stringValue = path
    setAccessibilityLabel(title + ", " + path)
  }
}
