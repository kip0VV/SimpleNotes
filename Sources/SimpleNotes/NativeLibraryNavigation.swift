import Cocoa

/// Navigation only changes the index presentation, never the active editor/draft.
enum NativeLibraryScope: Equatable {
  case all, recent, favorites, folder(String)

  var title: String {
    switch self {
    case .all: return "Все заметки"
    case .recent: return "Недавние"
    case .favorites: return "Избранное"
    case .folder(let path): return (path as NSString).lastPathComponent
    }
  }

  fileprivate var persisted: String {
    switch self {
    case .all: return "all"
    case .recent: return "recent"
    case .favorites: return "favorites"
    case .folder(let path): return "folder:" + path
    }
  }

  fileprivate init(persisted: String?) {
    switch persisted {
    case "recent": self = .recent
    case "favorites": self = .favorites
    case let value? where value.hasPrefix("folder:"):
      let path = String(value.dropFirst(7))
      let parts = path.split(separator: "/")
      if !parts.isEmpty, !path.hasPrefix("/"), !parts.contains(where: { $0 == "." || $0 == ".." || $0.hasPrefix(".") }) {
        self = .folder(path)
      } else { self = .all }
    default: self = .all
    }
  }
}

enum NativeLibrarySection: String, Equatable {
  case notes, today, planning
}

/// Uses the same NoteIndex and stable relative paths as the existing outline.
/// The floating workspace remains untouched while this view is disabled.
final class NativeLibraryNavigation: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
  private final class Item: NSObject {
    enum Kind { case heading(String), scope(NativeLibraryScope), section(NativeLibrarySection) }
    let kind: Kind
    let children: [Item]

    init(_ kind: Kind, children: [Item] = []) {
      self.kind = kind
      self.children = children
    }

    var heading: Bool { if case .heading = kind { return true }; return false }
    var folderPath: String? {
      if case .scope(.folder(let path)) = kind { return path }
      return nil
    }
  }

  unowned let app: NotesApp
  let navigationOutline = SnapOutline()
  private let scroll = SidebarNotesScrollView()
  private let settings = ModernButton()
  private lazy var trash = WorkspaceLibraryTrash(app: app)
  private let divider = NSView()
  private var items: [Item] = []
  private var folderSignature: [String] = []
  private var libraryURL: URL?
  private var refreshing = false
  private(set) var scope: NativeLibraryScope = .all
  private(set) var section: NativeLibrarySection = .notes
  var isEnabledInWorkspace = false { didSet { updateSearchPlaceholder() } }
  var onSectionChange: ((NativeLibrarySection) -> Void)?
  var onScopeChange: ((NativeLibraryScope) -> Void)?
  var scopeTitle: String { scope.title }
  var creationFolder: String? {
    guard isEnabledInWorkspace, section == .notes, case .folder(let path) = scope else { return nil }
    return path
  }

  init(app: NotesApp) {
    self.app = app
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    identifier = NSUserInterfaceItemIdentifier("nativeLibraryNavigation")
    setAccessibilityElement(false)

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("nativeLibraryPlaces"))
    column.minWidth = 100
    column.resizingMask = .autoresizingMask
    navigationOutline.addTableColumn(column)
    navigationOutline.outlineTableColumn = column
    navigationOutline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    navigationOutline.autoresizingMask = [.width]
    navigationOutline.headerView = nil
    navigationOutline.indentationPerLevel = 12
    navigationOutline.intercellSpacing = NSSize(width: 0, height: 1)
    navigationOutline.rowHeight = 32
    navigationOutline.allowsEmptySelection = true
    navigationOutline.allowsMultipleSelection = false
    navigationOutline.dataSource = self
    navigationOutline.delegate = self
    navigationOutline.registerForDraggedTypes([app.noteDragType])
    navigationOutline.draggingDestinationFeedbackStyle = .regular
    navigationOutline.setAccessibilityLabel("Навигация по библиотеке")
    let context = NSMenu()
    context.delegate = self
    navigationOutline.menu = context
    scroll.drawsBackground = false
    scroll.contentView.drawsBackground = false
    scroll.hasHorizontalScroller = false
    scroll.hasVerticalScroller = false
    scroll.documentView = navigationOutline
    scroll.installOverlayThumb()

    settings.title = "Настройки"
    settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
    settings.imagePosition = .imageLeading
    settings.alignment = .left
    settings.font = .systemFont(ofSize: 13)
    settings.target = app
    settings.action = #selector(NotesApp.showSettings)
    settings.setAccessibilityLabel("Настройки")
    settings.role = .plain
    trash.font = .systemFont(ofSize: 13)
    trash.setAccessibilityLabel("Корзина")
    divider.wantsLayer = true
    for v in [scroll, divider, trash, settings] {
      v.translatesAutoresizingMaskIntoConstraints = false
      addSubview(v)
    }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      scroll.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      scroll.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -8),
      divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      divider.heightAnchor.constraint(equalToConstant: 1),
      trash.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
      trash.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      trash.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      trash.heightAnchor.constraint(equalToConstant: 30),
      settings.topAnchor.constraint(equalTo: trash.bottomAnchor, constant: 2),
      settings.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      settings.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      settings.heightAnchor.constraint(equalToConstant: 32),
      settings.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
    ])
    section = NativeLibrarySection(rawValue: app.defaults.string(forKey: "nativeLibrarySection") ?? "") ?? .notes
    refresh()
    applyStyle()
  }

  required init?(coder: NSCoder) { fatalError() }

  func applyStyle() {
    layer?.backgroundColor = ModernPalette.sidebar.cgColor
    navigationOutline.backgroundColor = ModernPalette.sidebar
    divider.layer?.backgroundColor = ModernPalette.line.cgColor
    trash.contentTintColor = ModernPalette.text
    // Rebuild visible cells to refresh semantic colors without changing selection.
    if navigationOutline.numberOfRows > 0 {
      navigationOutline.reloadData(forRowIndexes: IndexSet(integersIn: 0..<navigationOutline.numberOfRows),
        columnIndexes: IndexSet(integer: 0))
    }
    settings.needsDisplay = true
  }

  func selectSection(_ section: NativeLibrarySection) {
    let changed = self.section != section
    self.section = section
    app.defaults.set(section.rawValue, forKey: "nativeLibrarySection")
    syncSelection()
    if changed { onSectionChange?(section) }
  }

  func selectScope(_ scope: NativeLibraryScope, clearSearch: Bool = true) {
    restoreScopeForLibraryIfNeeded()
    self.scope = scope
    updateSearchPlaceholder()
    app.defaults.set(scope.persisted, forKey: "nativeLibraryScope")
    if clearSearch {
      app.searchField.stringValue = ""
      app.searchWork?.cancel()
    }
    selectSection(.notes)
    syncSelection()
    if isEnabledInWorkspace { app.applySearch() }
    onScopeChange?(scope)
  }

  private func restoreScopeForLibraryIfNeeded() {
    guard libraryURL != app.root else { return }
    libraryURL = app.root
    scope = NativeLibraryScope(persisted: app.defaults.string(forKey: "nativeLibraryScope"))
    updateSearchPlaceholder()
    folderSignature = []
    items = []
  }

  private func updateSearchPlaceholder() {
    app.searchField.placeholderString = isEnabledInWorkspace && scope != .all
      ? "Поиск в списке" : "Поиск по всем заметкам"
  }

  func refresh() {
    restoreScopeForLibraryIfNeeded()
    if case .folder(let path) = scope {
      // The async index may still be empty while switching libraries.
      // Keep a valid persisted selection; a removed folder falls back safely.
      let url = app.root.appendingPathComponent(path, isDirectory: true)
      var directory: ObjCBool = false
      if !FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) || !directory.boolValue {
        scope = .all
        updateSearchPlaceholder()
        app.defaults.set(scope.persisted, forKey: "nativeLibraryScope")
      }
    }

    var signature: [String] = []
    let colors = app.itemColors
    func folders(_ nodes: [NoteNode]) -> [Item] {
      nodes.filter(\.isFolder).map { node in
        let path = app.relativePath(node.url)
        signature.append(path + "\u{0}" + (colors[path] ?? ""))
        return Item(.scope(.folder(path)), children: folders(node.children))
      }
    }
    let folderItems = folders(app.allNotes)
    guard items.isEmpty || signature != folderSignature else { return }
    folderSignature = signature
    items = [
      Item(.section(.today)), Item(.section(.planning)), Item(.heading("Заметки")),
      Item(.scope(.all)), Item(.scope(.recent)), Item(.scope(.favorites)),
    ] + (folderItems.isEmpty ? [] : [Item(.heading("Папки"))] + folderItems)
    refreshing = true
    navigationOutline.reloadData()
    let collapsed = Set(app.defaults.stringArray(forKey: "nativeLibraryCollapsedFolders") ?? [])
    func expand(_ items: [Item]) {
      for item in items where !item.children.isEmpty && !collapsed.contains(item.folderPath ?? "") {
        navigationOutline.expandItem(item)
        expand(item.children)
      }
    }
    expand(items)
    refreshing = false
    syncSelection()
  }

  private func matchingTrail(_ items: [Item]) -> [Item]? {
    for item in items {
      let matches: Bool
      switch item.kind {
      case .section(let value): matches = value == section
      case .scope(let value): matches = section == .notes && value == scope
      default: matches = false
      }
      if matches { return [item] }
      if let found = matchingTrail(item.children) { return [item] + found }
    }
    return nil
  }

  private func syncSelection() {
    refreshing = true
    defer { refreshing = false }
    guard let trail = matchingTrail(items), let item = trail.last else { navigationOutline.deselectAll(nil); return }
    for ancestor in trail.dropLast() { navigationOutline.expandItem(ancestor) }
    let row = navigationOutline.row(forItem: item)
    guard row >= 0 else { return }
    if navigationOutline.selectedRow != row {
      navigationOutline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      navigationOutline.scrollRowToVisible(row)
    }
  }

  private func updateFolderExpansion(_ notification: Notification, collapsed: Bool) {
    guard !refreshing, let item = notification.userInfo?["NSObject"] as? Item,
      let path = item.folderPath else { return }
    var paths = Set(app.defaults.stringArray(forKey: "nativeLibraryCollapsedFolders") ?? [])
    if collapsed { paths.insert(path) } else { paths.remove(path) }
    app.defaults.set(paths.sorted(), forKey: "nativeLibraryCollapsedFolders")
  }

  func remapPaths(from source: URL, to target: URL?) {
    let old = app.relativePath(source)
    guard !old.isEmpty else { return }
    func remap(_ path: String) -> String? {
      guard path == old || path.hasPrefix(old + "/") else { return path }
      return target.map { app.relativePath($0) + String(path.dropFirst(old.count)) }
    }
    if case .folder(let path) = scope {
      scope = remap(path).map(NativeLibraryScope.folder) ?? .all
      updateSearchPlaceholder()
      app.defaults.set(scope.persisted, forKey: "nativeLibraryScope")
    }
    let collapsed = app.defaults.stringArray(forKey: "nativeLibraryCollapsedFolders") ?? []
    app.defaults.set(collapsed.compactMap(remap), forKey: "nativeLibraryCollapsedFolders")
  }

  /// Arranged, already index-filtered tree -> flat note list. Search stays within
  /// the selected scope; the global action selects All Notes before focusing it.
  func visibleNotes(from nodes: [NoteNode]) -> [NoteNode] {
    refresh()
    func flatten(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.flatMap { $0.isFolder ? flatten($0.children) : [$0] }
    }
    let flat = flatten(nodes)
    let selected: [NoteNode]
    switch scope {
    case .all: selected = flat
    case .folder(let path):
      selected = flat.filter { app.relativePath($0.url.deletingLastPathComponent()) == path }
    case .favorites:
      let paths = Set(app.favoritePaths)
      selected = flat.filter { paths.contains(app.relativePath($0.url)) }
    case .recent:
      let notesByPath = Dictionary(flat.map { (app.relativePath($0.url), $0) }, uniquingKeysWith: { first, _ in first })
      let paths = app.defaults.stringArray(forKey: "recentNotes") ?? []
      var seen = Set<String>()
      return paths.prefix(10).compactMap { path in
        seen.insert(path).inserted ? notesByPath[path] : nil
      }
    }
    let sort = app.librarySortOrder
    let priorities = app.libraryPriorityPaths
    // Index already supplies manual sibling order. Other sorts are global,
    // so "All notes" really orders by the chosen field across folders.
    return selected.enumerated().sorted { lhs, rhs in
      sort.precedes(app.relativePath(lhs.element.url), app.relativePath(rhs.element.url),
        lhs.element.modifiedAt ?? .distantPast, rhs.element.modifiedAt ?? .distantPast,
        lhs.element.createdAt ?? .distantPast, rhs.element.createdAt ?? .distantPast,
        lhs.offset, rhs.offset, priorities)
    }.map(\.element)
  }

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    (item as? Item)?.children.count ?? items.count
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    ((item as? Item)?.children ?? items)[index]
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    !((item as? Item)?.children.isEmpty ?? true)
  }

  func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    !((item as? Item)?.heading ?? true)
  }

  func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
    (item as? Item)?.heading ?? false
  }

  func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
    (item as? Item)?.heading == true ? 26 : 32
  }

  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
    ModernRowView()
  }

  func outlineViewItemDidExpand(_ notification: Notification) { updateFolderExpansion(notification, collapsed: false) }
  func outlineViewItemDidCollapse(_ notification: Notification) { updateFolderExpansion(notification, collapsed: true) }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !refreshing, navigationOutline.selectedRow >= 0,
      let item = navigationOutline.item(atRow: navigationOutline.selectedRow) as? Item else { return }
    switch item.kind {
    case .scope(let scope): selectScope(scope)
    case .section(let section): selectSection(section)
    case .heading: break
    }
  }

  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    guard let item = item as? Item else { return nil }
    let title: String
    let symbol: String?
    switch item.kind {
    case .heading(let value): title = value; symbol = nil
    case .section(.today): title = "Сегодня"; symbol = "sun.max"
    case .section(.planning): title = "Планирование"; symbol = "calendar"
    case .section(.notes): title = "Заметки"; symbol = "doc.text"
    case .scope(let scope):
      title = scope.title
      switch scope {
      case .all: symbol = "doc.on.doc"
      case .recent: symbol = "clock"
      case .favorites: symbol = "star"
      case .folder: symbol = "folder"
      }
    }
    let cell = NSTableCellView()
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: item.heading ? 11 : 13, weight: item.heading ? .semibold : .regular)
    let folderTint = item.folderPath.flatMap { path in
      app.colorPalette.first { $0.1 == app.itemColors[path] }?.2
    }
    label.textColor = folderTint ?? (item.heading ? NativeLibraryRowText.muted : NativeLibraryRowText.text)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(label)
    cell.textField = label
    cell.toolTip = item.folderPath ?? title
    cell.setAccessibilityLabel(item.folderPath ?? title)
    NSLayoutConstraint.activate([
      label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
    ])
    if let symbol {
      let image = NSImageView()
      image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      image.contentTintColor = folderTint ?? NativeLibraryRowText.muted
      image.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(image)
      NSLayoutConstraint.activate([
        image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
        image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16),
        label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
      ])
    } else {
      label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10).isActive = true
    }
    return cell
  }

  private func destination(_ item: Any?) -> URL? {
    guard let path = (item as? Item)?.folderPath else { return nil }
    let url = app.root.appendingPathComponent(path, isDirectory: true).standardizedFileURL
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values?.isDirectory == true, values?.isSymbolicLink != true,
      url.resolvingSymlinksInPath().path.hasPrefix(app.root.resolvingSymlinksInPath().path + "/") else { return nil }
    return url
  }

  private func validMove(source: URL, into parent: URL) -> Bool {
    let sourcePath = source.resolvingSymlinksInPath().path
    let destinationPath = parent.resolvingSymlinksInPath().path
    guard sourcePath.hasPrefix(app.root.resolvingSymlinksInPath().path + "/"),
      sourcePath != destinationPath, !destinationPath.hasPrefix(sourcePath + "/"),
      source.deletingLastPathComponent().resolvingSymlinksInPath().path != destinationPath else { return false }
    return !FileManager.default.fileExists(atPath: parent.appendingPathComponent(source.lastPathComponent).path)
  }

  func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
    proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
    guard let source = app.draggedURL(info), let parent = destination(item),
      validMove(source: source, into: parent) else { return [] }
    navigationOutline.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
    return .move
  }

  func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
    item: Any?, childIndex index: Int) -> Bool {
    guard var source = app.draggedURL(info), let parent = destination(item),
      validMove(source: source, into: parent) else { return false }
    if let current = app.currentURL, current == source || current.path.hasPrefix(source.path + "/") {
      guard app.canLeaveNote() else { return false }
      if current == source { guard let saved = app.currentURL else { return false }; source = saved }
    }
    guard validMove(source: source, into: parent) else { return false }
    let target = parent.appendingPathComponent(source.lastPathComponent)
    do {
      try app.moveEntry(source, to: target)
      _ = app.applyMovedSnapshot(from: source, to: target)
      app.status.stringValue = "Перемещено в «\(parent.lastPathComponent)»"
      return true
    } catch { app.showError(error.localizedDescription); return false }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let row = navigationOutline.clickedRow >= 0 ? navigationOutline.clickedRow : navigationOutline.selectedRow
    guard row >= 0, let item = navigationOutline.item(atRow: row) as? Item,
      let path = item.folderPath else { return }
    let url = app.root.appendingPathComponent(path, isDirectory: true)
    func add(_ title: String, _ action: Selector, symbol: String) {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = app
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      item.representedObject = ["path": path]
      menu.addItem(item)
    }
    add("Новая заметка в этой папке", #selector(NotesApp.contextNewNote(_:)), symbol: "square.and.pencil")
    add("Новая подпапка…", #selector(NotesApp.contextNewFolder(_:)), symbol: "folder.badge.plus")
    menu.addItem(.separator())
    add("Переименовать…", #selector(NotesApp.contextRename(_:)), symbol: "pencil")
    add("Создать копию", #selector(NotesApp.contextDuplicate(_:)), symbol: "plus.square.on.square")
    let move = NSMenuItem(title: "Переместить в…", action: nil, keyEquivalent: "")
    let targets = NSMenu()
    func folders(_ nodes: [NoteNode]) -> [URL] {
      nodes.filter(\.isFolder).flatMap { [$0.url] + folders($0.children) }
    }
    for target in [app.root] + folders(app.allNotes) where validMove(source: url, into: target) {
      let item = NSMenuItem(title: target == app.root ? "Без папки" : app.relativePath(target),
        action: #selector(NotesApp.contextMove(_:)), keyEquivalent: "")
      item.target = app
      item.representedObject = ["path": path, "destination": app.relativePath(target)]
      targets.addItem(item)
    }
    move.submenu = targets
    move.isEnabled = !targets.items.isEmpty
    menu.addItem(move)
    add("Показать в Finder", #selector(NotesApp.contextReveal(_:)), symbol: "arrow.up.forward.app")
    let colors = NSMenu()
    let colorItem = NSMenuItem(title: "Цвет", action: nil, keyEquivalent: "")
    colorItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
    for (name, value, color) in app.colorPalette {
      let option = NSMenuItem(title: name, action: #selector(NotesApp.setItemColor(_:)), keyEquivalent: "")
      option.target = app
      option.representedObject = ["path": path, "color": value]
      option.state = app.itemColors[path] == value ? .on : .off
      option.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
        color.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        return true
      }
      colors.addItem(option)
    }
    colors.addItem(.separator())
    let reset = NSMenuItem(title: "Без цвета", action: #selector(NotesApp.setItemColor(_:)), keyEquivalent: "")
    reset.target = app
    reset.representedObject = ["path": path, "color": ""]
    reset.state = app.itemColors[path] == nil ? .on : .off
    colors.addItem(reset)
    colorItem.submenu = colors
    menu.addItem(colorItem)
    menu.addItem(.separator())
    add("Переместить в Корзину…", #selector(NotesApp.contextTrash(_:)), symbol: "trash")
  }
}

private enum NativeLibraryRowText {
  // Match the flat palette, but let AppKit resolve text in the actual view
  // appearance instead of snapshotting the application theme at row creation.
  static let text = NSColor(name: nil) { appearance in
    ModernPalette.color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "#EEEEF0" : "#242630")
  }
  static let muted = NSColor(name: nil) { appearance in
    ModernPalette.color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "#A0A0AA" : "#656973")
  }

  static func preview(body: String, title: String) -> String {
    // Only the already indexed text is used. Avoid repeating a leading title
    // (plain or Markdown); retain the next meaningful heading/body line.
    let lines = body.prefix(2048).split(whereSeparator: { $0 == "\n" || $0 == "\r" })
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    func stripHeading(_ line: String) -> String {
      let marks = line.prefix(while: { $0 == "#" }).count
      guard (1...6).contains(marks), line.dropFirst(marks).first?.isWhitespace == true else { return line }
      return line.dropFirst(marks).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let first = lines.first else { return "" }
    let duplicateTitle = stripHeading(first).compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    return (duplicateTitle ? lines.dropFirst() : lines.dropFirst(0)).map(stripHeading)
      .joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }

  static let date: DateFormatter = {
    let date = DateFormatter()
    date.setLocalizedDateFormatFromTemplate("d MMM")
    return date
  }()
}

extension NotesApp {
  var nativeLibraryRowsActive: Bool { nativeLibraryNavigation?.isEnabledInWorkspace == true }

  func nativeLibraryNoteRowHeight(_ node: NoteNode) -> CGFloat { 56 }

  /// Display-only row. Title, preview and location/date use cached NoteIndex
  /// metadata; no note file is read during layout or searching.
  func nativeLibraryNoteRow(_ node: NoteNode) -> NSView {
    let cell = NSTableCellView()
    let title = node.url.deletingPathExtension().lastPathComponent
    let path = relativePath(node.url.deletingLastPathComponent())
    let preview = node.snippet.isEmpty ? NativeLibraryRowText.preview(body: node.searchBody, title: title) : node.snippet
    let parent = path.isEmpty ? "Без папки" : path
    let date = showDates ? node.modifiedAt.map { NativeLibraryRowText.date.string(from: $0) } : nil
    let noteColor = colorPalette.first { $0.1 == itemColors[relativePath(node.url)] }?.2
    let isPinned = pinnedNotePaths.contains(relativePath(node.url))
    func rowLabel(_ value: String, font: NSFont, tint: NSColor) -> NSTextField {
      let field = NSTextField(labelWithString: value)
      field.font = font
      field.textColor = tint
      // Plain labels retain AppKit truncation and dynamic color behavior. Apply
      // attributed text only for actual search hits, with explicit truncation.
      if !searchQuery.isEmpty, value.range(of: searchQuery,
        options: [.caseInsensitive, .diacriticInsensitive]) != nil {
        let match = NSMutableAttributedString(attributedString: highlighted(value, font: font, color: tint))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        match.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: match.length))
        field.attributedStringValue = match
      }
      return field
    }
    let heading = rowLabel(title, font: .systemFont(ofSize: 13.5, weight: .semibold),
      tint: noteColor ?? NativeLibraryRowText.text)
    let excerpt = rowLabel(preview, font: .systemFont(ofSize: 12), tint: NativeLibraryRowText.muted)
    let metadata = NSTextField(labelWithString: [parent, date].compactMap { $0 }.joined(separator: " · "))
    metadata.font = .systemFont(ofSize: 10.5)
    metadata.textColor = NativeLibraryRowText.muted
    let icon = NSImageView()
    let excluded = groupingExclusions.contains(relativePath(node.url))
    icon.image = NSImage(systemSymbolName: isPinned ? "pin" : excluded ? "hand.raised" : "doc.text", accessibilityDescription: nil)
    icon.contentTintColor = noteColor ?? NativeLibraryRowText.muted
    let star = favoriteButton(for: node.url)
    cell.toolTip = title + " — " + parent
    cell.setAccessibilityLabel(title + ", " + metadata.stringValue + (preview.isEmpty ? "" : ", " + preview))
    for label in [heading, excerpt, metadata] {
      label.lineBreakMode = .byTruncatingTail
      label.maximumNumberOfLines = 1
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    for child in [heading, excerpt, metadata, icon, star] {
      child.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(child)
    }
    cell.textField = heading
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
      icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
      icon.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
      heading.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5),
      heading.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
      heading.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -3),
      star.widthAnchor.constraint(equalToConstant: 24),
      star.heightAnchor.constraint(equalToConstant: 24),
      star.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
      star.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
      excerpt.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      excerpt.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
      excerpt.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 2),
      metadata.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      metadata.trailingAnchor.constraint(equalTo: excerpt.trailingAnchor),
      metadata.topAnchor.constraint(equalTo: excerpt.bottomAnchor, constant: 1),
      metadata.bottomAnchor.constraint(lessThanOrEqualTo: cell.bottomAnchor, constant: -4),
    ])
    return cell
  }

  private func nativeReorderAnchor(_ source: URL, at index: Int) -> (NoteNode, Bool)? {
    guard nativeLibraryRowsActive, searchQuery.isEmpty, librarySortOrder == .manual,
      nativeLibraryNavigation?.scope != .recent, nativeLibraryNavigation?.scope != .favorites,
      index >= 0 && index <= tree.count else { return nil }
    let priorities = libraryPriorityPaths
    guard priorities[relativePath(source)] == nil else { return nil }
    let parent = source.deletingLastPathComponent().standardizedFileURL.path
    func valid(_ node: NoteNode) -> Bool {
      !node.isFolder && priorities[relativePath(node.url)] == nil
        && node.url.deletingLastPathComponent().standardizedFileURL.path == parent
    }
    if index < tree.count, valid(tree[index]) { return (tree[index], true) }
    if index > 0, valid(tree[index - 1]) { return (tree[index - 1], false) }
    return nil
  }

  func validateNativeLibraryDrop(_ info: NSDraggingInfo, childIndex: Int) -> NSDragOperation {
    outline.guide.isHidden = true
    guard let source = draggedURL(info), let (anchor, before) = nativeReorderAnchor(source, at: childIndex),
      anchor.url != source else { return [] }
    let row = outline.row(forItem: anchor)
    guard row >= 0 else { return [] }
    let rect = outline.rect(ofRow: row)
    outline.setDropItem(nil, dropChildIndex: childIndex)
    outline.showGuide(at: before ? rect.minY : rect.maxY, indent: 8)
    return .move
  }

  func acceptNativeLibraryDrop(_ info: NSDraggingInfo, childIndex: Int) -> Bool {
    defer { outline.guide.isHidden = true }
    guard let source = draggedURL(info), let (anchor, before) = nativeReorderAnchor(source, at: childIndex),
      anchor.url != source else { return false }
    let parent = source.deletingLastPathComponent()
    do {
      let initial = try orderedNoteEntries(in: parent, root: root, order: customOrder).map(\.lastPathComponent)
      guard initial.contains(source.lastPathComponent) else { return false }
      var names = initial.filter { $0 != source.lastPathComponent }
      guard let targetIndex = names.firstIndex(of: anchor.url.lastPathComponent) else { return false }
      names.insert(source.lastPathComponent, at: targetIndex + (before ? 0 : 1))
      guard names != initial else { return false }
      var order = customOrder
      order[relativePath(parent)] = names
      defaults.set(order, forKey: "treeOrder")
      refreshTree()
      status.stringValue = "Порядок сохранён"
      return true
    } catch { showError(error.localizedDescription); return false }
  }

  /// Keyboard travel inside the search field uses the same indexed list.
  /// Only Enter opens a result, so examining candidates cannot switch drafts.
  func handleNativeLibrarySearchCommand(_ command: Selector, editor fieldEditor: NSTextView) -> Bool {
    guard nativeLibraryRowsActive else { return false }
    if command == #selector(NSResponder.cancelOperation(_:)), !searchQuery.isEmpty {
      searchWork?.cancel()
      searchWork = nil
      searchField.stringValue = ""
      fieldEditor.string = ""
      applySearch()
      return true
    }
    let down = command == #selector(NSResponder.moveDown(_:))
    let up = command == #selector(NSResponder.moveUp(_:))
    let enter = command == #selector(NSResponder.insertNewline(_:))
      || command == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
    guard down || up || enter else { return false }
    if searchWork != nil {
      searchWork?.cancel()
      searchWork = nil
      applySearch()
    }
    guard outline.numberOfRows > 0 else { return true }
    let current = outline.selectedRow
    if enter {
      let row = current < 0 ? 0 : current
      if let node = outline.item(atRow: row) as? NoteNode, !node.isFolder {
        openNote(node.url)
        if currentURL == node.url {
          if let canvas = floatingWorkspace?.canvasBoard, !canvas.isHidden { canvas.focusCanvas() }
          else if mode.selectedSegment == 1, let preview { window.makeFirstResponder(preview) }
          else { window.makeFirstResponder(editor) }
        }
      }
      return true
    }
    let row = current < 0 ? (down ? 0 : outline.numberOfRows - 1)
      : min(outline.numberOfRows - 1, max(0, current + (down ? 1 : -1)))
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    outline.scrollRowToVisible(row)
    return true
  }

  /// A single global search entry point shared by the existing configurable
  /// command and the navigation. Does not recreate the editor.
  func focusNativeLibrarySearch() {
    guard let navigation = nativeLibraryNavigation, navigation.isEnabledInWorkspace else { return }
    navigation.selectScope(.all, clearSearch: false)
    setMenuVisible(true, animated: true)
    window.makeFirstResponder(searchField)
  }
}
