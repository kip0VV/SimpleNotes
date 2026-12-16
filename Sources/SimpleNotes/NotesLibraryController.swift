import Cocoa
import WebKit

struct LibraryNoteItem {
  let url: URL
  let path: String
  let title: String
  let body: String
  let modified: Date
  var folder: String { (path as NSString).deletingLastPathComponent }
  var openTasks: [String] {
    body.components(separatedBy: .newlines).compactMap { line in
      let text = line.trimmingCharacters(in: .whitespaces)
      guard ["- [ ] ", "* [ ] ", "+ [ ] "].contains(where: text.hasPrefix) else { return nil }
      return String(text.dropFirst(6))
    }
  }
  var snippet: String {
    String(NoteCalendarText.readable(body).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(180))
  }
}
struct LibraryScope: Equatable {
  enum Kind { case all, recent, tasks, root, folder }
  let kind: Kind
  let path: String
  static let all = LibraryScope(kind: .all, path: "")
  static let root = LibraryScope(kind: .root, path: "")
  static func folder(_ path: String) -> Self { Self(kind: .folder, path: path) }
  func includes(_ note: LibraryNoteItem) -> Bool {
    switch kind {
    case .all: return true
    case .recent: return note.modified >= Calendar.current.date(byAdding: .day, value: -7, to: Date())!
    case .tasks: return !note.openTasks.isEmpty
    case .root: return note.folder.isEmpty
    case .folder: return note.folder == path || note.folder.hasPrefix(path + "/")
    }
  }
}
final class LibraryFolderItem: NSObject {
  let scope: LibraryScope
  let title: String
  let count: Int
  let children: [LibraryFolderItem]
  init(scope: LibraryScope, title: String, count: Int, children: [LibraryFolderItem] = []) {
    self.scope = scope; self.title = title; self.count = count; self.children = children
  }
}

/// Separate library window: folders → note list → preview. The main editor remains
/// the sole owner of unsaved text; a double click opens it without a second draft.
final class NotesLibraryController: NSWindowController, NSSplitViewDelegate, NSWindowDelegate,
  NSOutlineViewDataSource, NSOutlineViewDelegate, NSTableViewDataSource, NSTableViewDelegate,
  NSSearchFieldDelegate, NSMenuDelegate, WKNavigationDelegate {
  unowned let app: NotesApp
  let split = NSSplitView()
  let foldersView = NSOutlineView()
  let notesView = QuietContextTable()
  let search = NSSearchField()
  let sort = NSPopUpButton()
  let countLabel = NSTextField(labelWithString: "")
  let previewTitle = NSTextField(wrappingLabelWithString: "Выбери заметку")
  let previewLocation = NSTextField(labelWithString: "")
  let previewText = NSTextView()
  let renderedPreview = WKWebView(frame: .zero)
  private var textScroll: NSScrollView?
  let listHeading = NSTextField(labelWithString: "Все заметки")
  let editButton = ModernButton(title: "Открыть в редакторе", target: nil, action: nil)
  let calendarButton = ModernButton(title: "В календарь", target: nil, action: nil)
  let excludeButton = NSButton(checkboxWithTitle: "Не группировать", target: nil, action: nil)
  let groupButton = ModernButton(title: "Группировать", target: nil, action: nil)
  private(set) var notes: [LibraryNoteItem] = []
  private(set) var visibleNotes: [LibraryNoteItem] = []
  private(set) var folders: [LibraryFolderItem] = []
  private(set) var scope = LibraryScope.all
  private var libraryRoot: URL?
  private var reloading = false
  private var collapsedFolderPaths = Set<String>()
  var selectedNote: LibraryNoteItem? {
    visibleNotes.indices.contains(notesView.selectedRow) ? visibleNotes[notesView.selectedRow] : nil
  }

  init(app: NotesApp) {
    self.app = app
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Библиотека заметок"
    window.minSize = NSSize(width: 940, height: 560)
    // Stay in the editor’s Space, including when the editor is full screen.
    window.collectionBehavior.insert(.fullScreenAuxiliary)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    super.init(window: window)
    window.delegate = self
    let content = NSView()
    window.contentView = content
    let newButton = ModernButton(title: "Новая заметка", target: self, action: #selector(newNote))
    newButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
    newButton.imagePosition = .imageLeading
    newButton.role = .primary
    groupButton.role = .secondary
    let refresh = ModernButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Обновить библиотеку")!, target: self, action: #selector(refresh))
    refresh.title = ""
    refresh.imagePosition = .imageOnly
    refresh.setAccessibilityLabel("Обновить библиотеку")
    refresh.toolTip = "Обновить библиотеку"
    groupButton.target = self
    groupButton.action = #selector(groupNotes)
    groupButton.toolTip = "Группировать по смыслу заметки без папки"
    search.placeholderString = "Поиск по названию и тексту"
    search.setAccessibilityLabel("Поиск в библиотеке")
    search.delegate = self
    search.sendsSearchStringImmediately = true
    sort.addItems(withTitles: ["По изменению", "По названию"])
    sort.target = self
    sort.action = #selector(changeSort)
    sort.setAccessibilityLabel("Сортировка заметок")
    sort.selectItem(at: min(1, max(0, app.defaults.integer(forKey: "librarySort"))))
    countLabel.font = .systemFont(ofSize: 12)
    countLabel.textColor = .secondaryLabelColor
    let boardButton = ModernButton(title: "Полотно дат", target: app, action: #selector(NotesApp.showDateBoard))
    boardButton.toolTip = "Открыть отдельное маленькое окно с датами и заметками"
    let toolbar = NSStackView(views: [newButton, groupButton, boardButton, refresh, countLabel, NSView(), sort, search])
    toolbar.spacing = 12
    toolbar.translatesAutoresizingMaskIntoConstraints = false
    search.widthAnchor.constraint(equalToConstant: 260).isActive = true
    split.isVertical = true
    split.dividerStyle = .thin
    split.delegate = self
    split.autosaveName = "NotesLibrarySplit"
    split.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(toolbar)
    content.addSubview(split)
    NSLayoutConstraint.activate([
      toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      toolbar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      toolbar.heightAnchor.constraint(equalToConstant: 32),
      split.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
      split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      split.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    let folderPane = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 220, height: 700))
    folderPane.material = .sidebar
    folderPane.blendingMode = .withinWindow
    let notePane = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: 700))
    let previewPane = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 700))
    for pane in [folderPane, notePane, previewPane] { split.addArrangedSubview(pane) }
    let foldersColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folders"))
    foldersColumn.resizingMask = .autoresizingMask
    foldersView.addTableColumn(foldersColumn)
    foldersView.outlineTableColumn = foldersColumn
    foldersView.headerView = nil
    foldersView.delegate = self
    foldersView.dataSource = self
    foldersView.rowHeight = 34
    foldersView.indentationPerLevel = 12
    foldersView.backgroundColor = .clear
    foldersView.style = .sourceList
    foldersView.setAccessibilityLabel("Папки библиотеки")
    let folderHeading = NSTextField(labelWithString: "БИБЛИОТЕКА")
    folderHeading.font = .systemFont(ofSize: 11, weight: .semibold)
    folderHeading.textColor = ModernPalette.muted
    folderHeading.translatesAutoresizingMaskIntoConstraints = false
    folderPane.addSubview(folderHeading)
    NSLayoutConstraint.activate([
      folderHeading.leadingAnchor.constraint(equalTo: folderPane.leadingAnchor, constant: 20),
      folderHeading.topAnchor.constraint(equalTo: folderPane.topAnchor, constant: 20),
    ])
    installScroll(foldersView, in: folderPane, top: 50)
    let notesColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("notes"))
    notesColumn.resizingMask = .autoresizingMask
    notesView.addTableColumn(notesColumn)
    notesView.headerView = nil
    notesView.delegate = self
    notesView.dataSource = self
    notesView.rowHeight = 104
    notesView.intercellSpacing = NSSize(width: 0, height: 1)
    notesView.style = .fullWidth
    notesView.target = self
    notesView.action = nil
    notesView.doubleAction = #selector(openSelectedNote)
    notesView.setAccessibilityLabel("Заметки библиотеки")
    notesView.toolTip = "Одно нажатие — предпросмотр. Двойное — открыть в редакторе."
    let context = NSMenu()
    context.delegate = self
    notesView.menu = context
    listHeading.font = .systemFont(ofSize: 15, weight: .semibold)
    listHeading.translatesAutoresizingMaskIntoConstraints = false
    notePane.addSubview(listHeading)
    NSLayoutConstraint.activate([
      listHeading.leadingAnchor.constraint(equalTo: notePane.leadingAnchor, constant: 20),
      listHeading.trailingAnchor.constraint(equalTo: notePane.trailingAnchor, constant: -16),
      listHeading.topAnchor.constraint(equalTo: notePane.topAnchor, constant: 17),
    ])
    installScroll(notesView, in: notePane, top: 50)
    previewTitle.font = .systemFont(ofSize: 28, weight: .semibold)
    previewTitle.maximumNumberOfLines = 3
    previewLocation.font = .systemFont(ofSize: 12)
    previewLocation.textColor = .secondaryLabelColor
    previewLocation.lineBreakMode = .byTruncatingMiddle
    editButton.role = .secondary
    excludeButton.isHidden = true
    editButton.target = self
    editButton.action = #selector(openSelectedNote)
    calendarButton.target = self
    calendarButton.action = #selector(editCalendar)
    calendarButton.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
    calendarButton.imagePosition = .imageLeading
    excludeButton.target = self
    excludeButton.action = #selector(toggleExclusion)
    let actions = NSStackView(views: [editButton, calendarButton])
    actions.spacing = 10
    let header = NSStackView(views: [previewTitle, previewLocation, actions, excludeButton])
    header.orientation = .vertical
    header.alignment = .leading
    header.spacing = 12
    header.translatesAutoresizingMaskIntoConstraints = false
    previewPane.addSubview(header)
    previewTitle.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
    previewLocation.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    previewText.isEditable = false
    previewText.isRichText = false
    previewText.isSelectable = true
    previewText.font = .systemFont(ofSize: 15)
    previewText.textContainerInset = NSSize(width: 24, height: 16)
    previewText.autoresizingMask = [.width]
    previewText.isVerticallyResizable = true
    previewText.textContainer?.widthTracksTextView = true
    scroll.documentView = previewText
    textScroll = scroll
    previewPane.addSubview(scroll)
    renderedPreview.setValue(false, forKey: "drawsBackground")
    renderedPreview.underPageBackgroundColor = ModernPalette.canvas
    renderedPreview.translatesAutoresizingMaskIntoConstraints = false
    renderedPreview.navigationDelegate = self
    previewPane.addSubview(renderedPreview)
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: previewPane.topAnchor, constant: 24),
      header.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor, constant: 24),
      header.trailingAnchor.constraint(equalTo: previewPane.trailingAnchor, constant: -24),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
      scroll.leadingAnchor.constraint(equalTo: previewPane.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: previewPane.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: previewPane.bottomAnchor),
      renderedPreview.topAnchor.constraint(equalTo: scroll.topAnchor),
      renderedPreview.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      renderedPreview.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      renderedPreview.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
    ])
    window.center()
    window.setFrameAutosaveName("NotesLibraryWindow")
    content.layoutSubtreeIfNeeded()
    split.setPosition(220, ofDividerAt: 0)
    split.setPosition(540, ofDividerAt: 1)
    refreshActions()
    applyModernStyle()
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  private func installScroll(_ view: NSView, in pane: NSView, top: CGFloat = 0) {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.documentView = view
    scroll.translatesAutoresizingMaskIntoConstraints = false
    pane.addSubview(scroll)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: pane.topAnchor, constant: top), scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
    ])
  }
  func reload(nodes: [NoteNode], root: URL) {
    let previous = selectedNote?.path
    let switched = libraryRoot?.path != root.path
    libraryRoot = root
    if switched {
      scope = .all; search.stringValue = ""
      collapsedFolderPaths = Set(app.defaults.stringArray(forKey: "libraryCollapsedFolders") ?? [])
    }
    var result: [LibraryNoteItem] = []
    func gather(_ nodes: [NoteNode]) {
      for node in nodes {
        if node.isFolder { gather(node.children) }
        else {
          result.append(LibraryNoteItem(url: node.url, path: app.relativePath(node.url),
            title: node.url.deletingPathExtension().lastPathComponent, body: node.searchBody,
            modified: (try? node.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
        }
      }
    }
    gather(nodes)
    notes = result
    func folderItems(_ nodes: [NoteNode]) -> [LibraryFolderItem] {
      nodes.filter(\.isFolder).map { node in
        LibraryFolderItem(scope: .folder(app.relativePath(node.url)), title: node.url.lastPathComponent,
          count: node.noteCount, children: folderItems(node.children))
      }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    folders = [LibraryFolderItem(scope: .all, title: "Все заметки", count: notes.count),
      LibraryFolderItem(scope: LibraryScope(kind: .recent, path: ""), title: "За неделю", count: notes.filter { LibraryScope(kind: .recent, path: "").includes($0) }.count),
      LibraryFolderItem(scope: LibraryScope(kind: .tasks, path: ""), title: "С задачами", count: notes.filter { !$0.openTasks.isEmpty }.count),
      LibraryFolderItem(scope: .root, title: "Без папки", count: notes.filter { $0.folder.isEmpty }.count)] + folderItems(nodes)
    func find(_ items: [LibraryFolderItem], _ scope: LibraryScope) -> LibraryFolderItem? {
      for item in items { if item.scope == scope { return item }; if let child = find(item.children, scope) { return child } }
      return nil
    }
    let selected = find(folders, scope) ?? folders[0]
    scope = selected.scope
    reloading = true
    foldersView.reloadData()
    foldersView.expandItem(nil, expandChildren: true)
    func restoreCollapsed(_ items: [LibraryFolderItem]) {
      for item in items {
        restoreCollapsed(item.children)
        if collapsedFolderPaths.contains(item.scope.path), item.scope.kind == .folder { foldersView.collapseItem(item) }
      }
    }
    restoreCollapsed(folders)
    let row = foldersView.row(forItem: selected)
    if row >= 0 { foldersView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
    reloading = false
    filterNotes(preferred: switched ? nil : previous)
  }
  func select(scope: LibraryScope) {
    self.scope = scope
    filterNotes(preferred: selectedNote?.path)
  }
  func filterNotes(preferred: String? = nil) {
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    visibleNotes = notes.filter { note in
      scope.includes(note) && (query.isEmpty || note.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        || note.body.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
    }.sorted { lhs, rhs in
      if sort.indexOfSelectedItem == 0 && lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
      let comparison = lhs.title.localizedStandardCompare(rhs.title)
      return comparison == .orderedSame
        ? lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending : comparison == .orderedAscending
    }
    reloading = true
    notesView.reloadData()
    let selected = preferred.flatMap { path in visibleNotes.firstIndex { $0.path == path } } ?? (visibleNotes.isEmpty ? nil : 0)
    if let selected = selected { notesView.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false) }
    else { notesView.deselectAll(nil) }
    reloading = false
    switch scope.kind {
    case .all: listHeading.stringValue = "Все заметки"
    case .recent: listHeading.stringValue = "За последние 7 дней"
    case .tasks: listHeading.stringValue = "Незавершённые задачи"
    case .root: listHeading.stringValue = "Без папки"
    case .folder: listHeading.stringValue = (scope.path as NSString).lastPathComponent
    }
    countLabel.stringValue = "Заметок: \(visibleNotes.count)"
    renderSelection()
  }
  func renderSelection() {
    let note = selectedNote
    previewTitle.stringValue = note?.title ?? (search.stringValue.isEmpty ? "Здесь пока нет заметок" : "Ничего не найдено")
    if let note = note {
      let formatter = DateFormatter()
      formatter.dateStyle = .medium; formatter.timeStyle = .short
      previewLocation.stringValue = (note.folder.isEmpty ? "Без папки" : note.folder) + " · " + formatter.string(from: note.modified)
      previewText.string = note.body
      previewText.scrollToBeginningOfDocument(nil)
    } else { previewLocation.stringValue = ""; previewText.string = "" }
    renderFormattedPreview()
    refreshActions()
  }
  func refreshActions() {
    let note = selectedNote
    editButton.isEnabled = note != nil
    calendarButton.isHidden = !app.calendarIntegrationAvailable
    calendarButton.isEnabled = note != nil
    calendarButton.title = note.map { app.calendarLink(for: $0.path) != nil } == true ? "В календаре" : "В календарь"
    excludeButton.isEnabled = note != nil
    excludeButton.state = note.map { app.groupingExclusions.contains($0.path) } == true ? .on : .off
    groupButton.title = app.groupingJob == nil ? "Группировать" : "Отменить анализ"
  }
  @objc func openSelectedNote() {
    guard let note = selectedNote else { return }
    if app.quickMode { app.expandQuickNote() }
    app.openNote(note.url)
    guard app.currentURL?.path == note.url.path else { return }
    window?.orderOut(nil)
    app.showWindow()
  }
  @objc func newNote() {
    guard app.canLeaveNote() else { return }
    if app.quickMode { app.expandQuickNote() }
    app.resetNoteForWriting()
    window?.orderOut(nil)
    app.showWindow()
  }
  @objc func editCalendar() {
    guard let note = selectedNote else { return }
    if app.currentURL?.path == note.url.path && app.dirty {
      guard app.saveCurrent(preservingExistingFile: true) else { return }
    }
    app.editNoteCalendar(for: note.url)
  }
  @objc func toggleExclusion() {
    guard let note = selectedNote else { return }
    let sender = NSMenuItem(); sender.representedObject = ["path": note.path]
    app.contextToggleGroupingExclusion(sender)
    filterNotes(preferred: note.path)
  }
  @objc func groupNotes() { app.groupNotesByMeaning(); refreshActions() }
  @objc func refresh() { app.refreshTree() }
  @objc func changeSort() { app.defaults.set(sort.indexOfSelectedItem, forKey: "librarySort"); filterNotes(preferred: selectedNote?.path) }
  func controlTextDidChange(_ notification: Notification) { filterNotes(preferred: selectedNote?.path) }
  func numberOfRows(in tableView: NSTableView) -> Int { visibleNotes.count }
  func tableViewSelectionDidChange(_ notification: Notification) { if !reloading { renderSelection() } }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard visibleNotes.indices.contains(row) else { return nil }
    let note = visibleNotes[row]
    let cell = NSTableCellView()
    let protected = app.groupingExclusions.contains(note.path)
    let title = NSTextField(wrappingLabelWithString: (protected ? "✋ " : "") + note.title)
    title.font = .systemFont(ofSize: 14, weight: .semibold)
    title.textColor = app.colorPalette.first { $0.1 == app.itemColors[note.path] }?.2 ?? ModernPalette.text
    title.maximumNumberOfLines = 2
    title.lineBreakMode = .byTruncatingTail
    var excerpt = note.snippet
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if !query.isEmpty, let match = note.body.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
      excerpt = String(note.body[match.lowerBound...].prefix(150)).replacingOccurrences(of: "\n", with: " ")
    } else if scope.kind == .tasks {
      let tasks = note.openTasks
      excerpt = "☐ " + (tasks.first ?? "") + (tasks.count > 1 ? "   +\(tasks.count - 1)" : "")
    }
    let snippet = NSTextField(labelWithString: excerpt.isEmpty ? "Пустая заметка" : excerpt)
    snippet.font = .systemFont(ofSize: 12)
    snippet.textColor = .secondaryLabelColor
    snippet.lineBreakMode = .byTruncatingTail
    let formatter = DateFormatter(); formatter.dateStyle = .short
    let detail = NSTextField(labelWithString: formatter.string(from: note.modified) + " · " + (note.folder.isEmpty ? "Без папки" : note.folder))
    detail.font = .systemFont(ofSize: 11)
    detail.textColor = .secondaryLabelColor
    detail.lineBreakMode = .byTruncatingMiddle
    let stack = NSStackView(views: [title, snippet, detail])
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
    stack.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(stack)
    for text in [title, snippet, detail] { text.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -16),
      stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    cell.textField = title
    cell.toolTip = note.path
    return cell
  }
  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? LibraryFolderItem)?.children.count ?? folders.count }
  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? LibraryFolderItem)?.children ?? folders)[index] }
  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! LibraryFolderItem).children.isEmpty }
  func outlineViewItemDidExpand(_ notification: Notification) {
    guard !reloading, let item = notification.userInfo?["NSObject"] as? LibraryFolderItem else { return }
    collapsedFolderPaths.remove(item.scope.path)
    app.defaults.set(collapsedFolderPaths.sorted(), forKey: "libraryCollapsedFolders")
  }
  func outlineViewItemDidCollapse(_ notification: Notification) {
    guard !reloading, let item = notification.userInfo?["NSObject"] as? LibraryFolderItem else { return }
    collapsedFolderPaths.insert(item.scope.path)
    app.defaults.set(collapsedFolderPaths.sorted(), forKey: "libraryCollapsedFolders")
  }
  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !reloading, let item = foldersView.item(atRow: foldersView.selectedRow) as? LibraryFolderItem else { return }
    select(scope: item.scope)
  }
  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    guard let item = item as? LibraryFolderItem else { return nil }
    let cell = NSTableCellView()
    let title = NSTextField(labelWithString: item.title)
    title.font = .systemFont(ofSize: 13, weight: item.scope.kind == .folder ? .regular : .medium)
    title.lineBreakMode = .byTruncatingTail
    let count = NSTextField(labelWithString: String(item.count))
    count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    count.textColor = .secondaryLabelColor
    let icon = NSImageView(image: NSImage(systemSymbolName: item.scope.kind == .tasks ? "checklist" : item.scope.kind == .recent ? "clock" : item.scope.kind == .all ? "tray.full" : (item.scope.kind == .root ? "doc" : "folder"), accessibilityDescription: nil)!)
    icon.contentTintColor = ModernPalette.muted
    title.textColor = ModernPalette.text
    let stack = NSStackView(views: [icon, title, NSView(), count])
    stack.spacing = 7
    stack.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(stack)
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 17),
      stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
      stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
      stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    cell.textField = title
    cell.toolTip = item.scope.path.isEmpty ? item.title : item.scope.path
    return cell
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    let row = notesView.clickedRow >= 0 ? notesView.clickedRow : notesView.selectedRow
    guard visibleNotes.indices.contains(row) else { menu.removeAllItems(); return }
    notesView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    let previous = app.keyboardContextURL
    app.keyboardContextURL = visibleNotes[row].url
    app.menuNeedsUpdate(menu)
    app.keyboardContextURL = previous
    if let open = menu.items.first(where: { $0.action == #selector(NotesApp.contextOpen(_:)) }) {
      open.title = "Открыть в редакторе"; open.target = self; open.action = #selector(openSelectedNote)
    }
  }
  func applyModernStyle() {
    renderedPreview.underPageBackgroundColor = ModernPalette.canvas
    window?.backgroundColor = ModernPalette.surface
    window?.titleVisibility = .visible
    window?.contentView?.wantsLayer = true
    window?.contentView?.layer?.backgroundColor = ModernPalette.surface.cgColor
    for (index, pane) in split.arrangedSubviews.enumerated() {
      pane.wantsLayer = true
      pane.layer?.backgroundColor = (index == 0 ? ModernPalette.sidebar : index == 1 ? ModernPalette.surface : ModernPalette.canvas).cgColor
    }
    foldersView.backgroundColor = ModernPalette.sidebar
    notesView.backgroundColor = ModernPalette.surface
    previewText.backgroundColor = ModernPalette.canvas
    previewText.textColor = ModernPalette.text
    previewTitle.textColor = ModernPalette.text
    previewLocation.textColor = ModernPalette.muted
    countLabel.textColor = ModernPalette.muted
    listHeading.textColor = ModernPalette.text
    search.backgroundColor = ModernPalette.canvas
    search.textColor = ModernPalette.text
    search.focusRingType = .none
    sort.bezelStyle = .inline
    renderFormattedPreview()
    foldersView.needsDisplay = true
    notesView.needsDisplay = true
  }
  private func renderFormattedPreview() {
    guard let resources = Bundle.main.resourceURL,
      var html = try? NotePDFExporter.html(note: NoteVersion(title: "", body: selectedNote?.body ?? ""), resources: resources) else {
      renderedPreview.isHidden = true; textScroll?.isHidden = false; return
    }
    html = html.replacingOccurrences(of: "</head>", with: """
      <style>
      :root{color-scheme:\(ModernPalette.dark ? "dark" : "light")}
      html,body{background:\(ModernPalette.canvasHex);color:\(ModernPalette.textHex)}
      body{margin:0;padding:12px 24px 32px;font:15px -apple-system,sans-serif;line-height:1.75}
      #title:empty{display:none}h1{font-size:25px}h2{font-size:21px}h3{font-size:18px}
      pre{background:rgba(127,140,130,.09);border:1px solid rgba(127,140,130,.13);border-radius:8px}
      th,td{border-color:rgba(127,140,130,.23)}a{color:#6e9eff}
      </style></head>
      """)
    renderedPreview.isHidden = false
    textScroll?.isHidden = true
    renderedPreview.loadHTMLString(html, baseURL: nil)
  }
  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if navigationAction.navigationType == .linkActivated {
      if let url = navigationAction.request.url, ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
      decisionHandler(.cancel)
    } else { decisionHandler(.allow) }
  }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ModernRowView() }
  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { ModernRowView() }
  func windowDidBecomeKey(_ notification: Notification) {
    app.refreshCalendarControls()
  }
  func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
    dividerIndex == 0 ? 170 : splitView.subviews[0].frame.maxX + 240
  }
  func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
    dividerIndex == 0 ? min(320, splitView.bounds.width - 620) : splitView.bounds.width - 340
  }
}
