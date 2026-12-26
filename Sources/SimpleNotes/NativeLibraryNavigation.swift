import Cocoa

/// Navigation only changes the index presentation, never the active editor/draft.
enum NativeLibraryScope: Equatable {
  case all, recent, favorites, boards, sketches, folder(String)

  var title: String {
    switch self {
    case .all: return "Все заметки"
    case .recent: return "Недавние"
    case .favorites: return "Избранное"
    case .boards: return "Доски"
    case .sketches: return "Все заметки"
    case .folder(let path): return path.isEmpty ? "Без папки" : (path as NSString).lastPathComponent
    }
  }

  fileprivate var persisted: String {
    switch self {
    case .all: return "all"
    case .recent: return "recent"
    case .favorites: return "favorites"
    case .boards: return "boards"
    case .sketches: return "all"
    case .folder(let path): return "folder:" + path
    }
  }

  fileprivate init(persisted: String?) {
    switch persisted {
    case "recent": self = .recent
    case "favorites": self = .favorites
    case "boards": self = .boards
    case "sketches": self = .all
    case let value? where value.hasPrefix("folder:"):
      let path = String(value.dropFirst(7))
      let parts = path.split(separator: "/")
      if !path.hasPrefix("/"), !parts.contains(where: { $0 == "." || $0 == ".." || $0.hasPrefix(".") }) {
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
  private var items: [Item] = []
  private var folderSignature: [String] = []
  private var libraryURL: URL?
  private var refreshing = false
  private(set) var scope: NativeLibraryScope = .all
  private(set) var section: NativeLibrarySection = .notes
  var isEnabledInWorkspace = false { didSet { updateSearchPlaceholder() } }
  var onSectionChange: ((NativeLibrarySection) -> Void)?
  var onScopeChange: ((NativeLibraryScope) -> Void)?
  var onShowFolders: (() -> Void)?
  private weak var unifiedLibrary: NSView?
  private let scopePicker = ModernButton()
  private weak var createButton: ModernButton?
  private let feedback = NSTextField(labelWithString: "")
  private var feedbackHeight: NSLayoutConstraint?
  // Set by the current-generation index completion, rather than operationCount
  // alone (the worker can finish before its result reaches the main thread).
  private var indexLoading = false
  private var indexFailure: String?
  private lazy var libraryTrash = WorkspaceLibraryTrash(app: app)
  var scopeTitle: String { scope.title }
  var creationFolder: String? {
    guard isEnabledInWorkspace, section == .notes, case .folder(let path) = scope else { return nil }
    return path
  }

  init(app: NotesApp) {
    self.app = app
    super.init(frame: .zero)
    indexLoading = app.indexQueue.operationCount > 0
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    identifier = NSUserInterfaceItemIdentifier("nativeLibraryNavigation")
    setAccessibilityElement(false)

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("nativeLibraryPlaces"))
    column.minWidth = 100
    column.resizingMask = .autoresizingMask
    navigationOutline.addTableColumn(column)
    navigationOutline.outlineTableColumn = column
    navigationOutline.columnAutoresizingStyle = .noColumnAutoresizing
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
    navigationOutline.setAccessibilityLabel("Дерево папок")
    navigationOutline.identifier = NSUserInterfaceItemIdentifier("nativeLibraryFolderTree")
    navigationOutline.setAccessibilityIdentifier("nativeLibraryFolderTree")
    let context = NSMenu()
    context.delegate = self
    navigationOutline.menu = context
    scroll.drawsBackground = false
    scroll.contentView.drawsBackground = false
    scroll.hasHorizontalScroller = false
    scroll.hasVerticalScroller = false
    scroll.documentView = navigationOutline
    scroll.installOverlayThumb()

    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scroll)
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      scroll.topAnchor.constraint(equalTo: topAnchor, constant: 5),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
    ])
    section = NativeLibrarySection(rawValue: app.defaults.string(forKey: "nativeLibrarySection") ?? "") ?? .notes
    refresh()
    applyStyle()
  }

  required init?(coder: NSCoder) { fatalError() }

  func applyStyle() {
    layer?.backgroundColor = ModernPalette.sidebar.cgColor
    navigationOutline.backgroundColor = ModernPalette.sidebar
    libraryTrash.contentTintColor = ModernPalette.text
    // Rebuild visible cells to refresh semantic colors without changing selection.
    if navigationOutline.numberOfRows > 0 {
      navigationOutline.reloadData(forRowIndexes: IndexSet(integersIn: 0..<navigationOutline.numberOfRows),
        columnIndexes: IndexSet(integer: 0))
    }
    scopePicker.needsDisplay = true
    refreshLibraryChrome()
  }

  func selectSection(_ section: NativeLibrarySection) {
    let changed = self.section != section
    self.section = section
    app.defaults.set(section.rawValue, forKey: "nativeLibrarySection")
    syncSelection()
    if changed { onSectionChange?(section) }
  }

  func selectScope(_ requested: NativeLibraryScope, clearSearch: Bool = true) {
    let scope: NativeLibraryScope = requested == .sketches ? .all : requested
    restoreScopeForLibraryIfNeeded()
    self.scope = scope
    updateSearchPlaceholder()
    app.defaults.set(scope.persisted, forKey: "nativeLibraryScope")
    if clearSearch {
      app.searchWork?.cancel()
      app.searchWork = nil
      app.searchField.stringValue = ""
      app.searchField.currentEditor()?.string = ""
    }
    selectSection(.notes)
    syncSelection()
    if isEnabledInWorkspace { app.applySearch() }
    onScopeChange?(scope)
  }

  /// Keep the original search field, indexed outline and actions. Replace only
  /// their chrome, once for both the default and custom workspace layouts.
  func installUnifiedLibrary(in body: NSView) {
    guard unifiedLibrary == nil,
      let listScroll = app.outline.enclosingScrollView,
      listScroll.superview === body else { return }
    unifiedLibrary = body
    let retained: [NSView] = [app.searchField, listScroll, app.settingsButton]
    let oldChildren = body.subviews
    NSLayoutConstraint.deactivate(body.constraints.filter { constraint in
      oldChildren.contains { $0 === (constraint.firstItem as? NSView) || $0 === (constraint.secondItem as? NSView) }
    })
    // Fixed dimensions are installed on the actual controls, not on the
    // parent. Remove the old search/gear dimensions before attaching ours.
    for control in [app.searchField, app.settingsButton] as [NSControl] {
      NSLayoutConstraint.deactivate(control.constraints.filter {
        ($0.firstItem as? NSView) === control && $0.secondItem == nil &&
          ($0.firstAttribute == .width || $0.firstAttribute == .height)
      })
    }
    for child in oldChildren where !retained.contains(where: { $0 === child }) {
      child.isHidden = true
      child.removeFromSuperview()
    }
    for child in retained { child.isHidden = false }
    func icon(_ symbol: String, _ label: String, _ id: String, target: AnyObject, action: Selector) -> ModernButton {
      let button = ModernButton()
      button.role = .plain
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      button.imagePosition = .imageOnly
      button.target = target; button.action = action
      button.identifier = NSUserInterfaceItemIdentifier(id)
      button.setAccessibilityIdentifier(id)
      button.setAccessibilityLabel(label); button.toolTip = label
      return button
    }
    let plus = icon("plus", "Новая заметка", "libraryNewNote", target: app, action: #selector(NotesApp.newNote))
    createButton = plus
    let commands = icon("arrow.up.arrow.down", "Сортировка и действия библиотеки", "libraryListActions", target: self, action: #selector(showListActions(_:)))
    scopePicker.role = .plain
    scopePicker.alignment = .left
    scopePicker.font = .systemFont(ofSize: 13, weight: .medium)
    scopePicker.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
    scopePicker.imagePosition = .imageTrailing
    scopePicker.target = self; scopePicker.action = #selector(showScopeMenu(_:))
    scopePicker.identifier = NSUserInterfaceItemIdentifier("libraryScopePicker")
    scopePicker.setAccessibilityIdentifier("libraryScopePicker")
    scopePicker.setAccessibilityRole(.popUpButton)
    scopePicker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    app.searchField.identifier = NSUserInterfaceItemIdentifier("librarySearchField")
    app.searchField.setAccessibilityIdentifier("librarySearchField")
    app.settingsButton.identifier = NSUserInterfaceItemIdentifier("librarySettings")
    app.settingsButton.setAccessibilityIdentifier("librarySettings")
    app.settingsButton.role = .plain
    libraryTrash.identifier = NSUserInterfaceItemIdentifier("libraryTrash")
    libraryTrash.setAccessibilityIdentifier("libraryTrash")
    // Footer has no surrounding card/border; the two actions are secondary.
    libraryTrash.font = .systemFont(ofSize: 12)
    libraryTrash.setAccessibilityLabel("Корзина")
    feedback.identifier = NSUserInterfaceItemIdentifier("libraryFeedback")
    feedback.font = .systemFont(ofSize: 11)
    feedback.textColor = NativeLibraryRowText.muted
    feedback.lineBreakMode = .byTruncatingTail
    feedback.maximumNumberOfLines = 1
    let footerLine = NSBox()
    footerLine.boxType = .separator
    for view in [plus, commands, scopePicker, libraryTrash, feedback, footerLine] {
      view.translatesAutoresizingMaskIntoConstraints = false
      body.addSubview(view)
    }
    feedbackHeight = feedback.heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      app.searchField.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: ModernSpacing.sidebarInset),
      app.searchField.topAnchor.constraint(equalTo: body.topAnchor, constant: ModernSpacing.sm),
      app.searchField.heightAnchor.constraint(equalToConstant: 28),
      app.searchField.trailingAnchor.constraint(equalTo: plus.leadingAnchor, constant: -ModernSpacing.controlGap),
      plus.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -ModernSpacing.sidebarInset),
      plus.centerYAnchor.constraint(equalTo: app.searchField.centerYAnchor),
      plus.widthAnchor.constraint(equalToConstant: ModernSpacing.compactControl), plus.heightAnchor.constraint(equalToConstant: ModernSpacing.compactControl),
      scopePicker.leadingAnchor.constraint(equalTo: app.searchField.leadingAnchor, constant: -ModernSpacing.xs),
      scopePicker.topAnchor.constraint(equalTo: app.searchField.bottomAnchor, constant: ModernSpacing.xs),
      scopePicker.heightAnchor.constraint(equalToConstant: ModernSpacing.compactControl),
      scopePicker.trailingAnchor.constraint(equalTo: commands.leadingAnchor, constant: -ModernSpacing.controlGap),
      commands.trailingAnchor.constraint(equalTo: plus.trailingAnchor),
      commands.centerYAnchor.constraint(equalTo: scopePicker.centerYAnchor),
      commands.widthAnchor.constraint(equalToConstant: 28), commands.heightAnchor.constraint(equalToConstant: 28),
      feedback.topAnchor.constraint(equalTo: scopePicker.bottomAnchor),
      feedback.leadingAnchor.constraint(equalTo: app.searchField.leadingAnchor),
      feedback.trailingAnchor.constraint(equalTo: plus.trailingAnchor), feedbackHeight!,
      listScroll.leadingAnchor.constraint(equalTo: body.leadingAnchor),
      listScroll.trailingAnchor.constraint(equalTo: body.trailingAnchor),
      listScroll.topAnchor.constraint(equalTo: feedback.bottomAnchor, constant: ModernSpacing.xs),
      listScroll.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -4),
      footerLine.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: ModernSpacing.sidebarInset),
      footerLine.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -ModernSpacing.sidebarInset),
      footerLine.heightAnchor.constraint(equalToConstant: 1),
      footerLine.bottomAnchor.constraint(equalTo: libraryTrash.topAnchor, constant: -4),
      libraryTrash.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: ModernSpacing.sidebarInset),
      libraryTrash.widthAnchor.constraint(equalToConstant: 92),
      libraryTrash.heightAnchor.constraint(equalToConstant: 28),
      libraryTrash.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -ModernSpacing.sm),
      app.settingsButton.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -ModernSpacing.sidebarInset),
      app.settingsButton.widthAnchor.constraint(equalToConstant: ModernSpacing.compactControl),
      app.settingsButton.heightAnchor.constraint(equalToConstant: 28),
      app.settingsButton.centerYAnchor.constraint(equalTo: libraryTrash.centerYAnchor),
    ])
    refreshLibraryChrome()
  }

  func refreshLibraryChrome() {
    guard unifiedLibrary != nil else { return }
    let createLabel = scope == .boards ? "Новая доска" : "Новая заметка"
    createButton?.setAccessibilityLabel(createLabel); createButton?.toolTip = createLabel
    let fullTitle = { if case .folder(let path) = scope, !path.isEmpty { return path }; return scope.title }()
    let title = scope.title
    let font = scopePicker.font ?? NSFont.systemFont(ofSize: 13, weight: .medium)
    let width = max(30, (scopePicker.bounds.width > 0 ? scopePicker.bounds.width : 190) - 36)
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    var visibleTitle = title
    if (title as NSString).size(withAttributes: attributes).width > width {
      var shortened = title.prefix(80)
      while !shortened.isEmpty && ((String(shortened) + "…") as NSString).size(withAttributes: attributes).width > width {
        shortened = shortened.dropLast()
      }
      visibleTitle = String(shortened) + "…"
    }
    if scopePicker.title != visibleTitle { scopePicker.title = visibleTitle }
    scopePicker.setAccessibilityLabel("Область выбора заметок")
    scopePicker.setAccessibilityValue(fullTitle)
    scopePicker.toolTip = fullTitle
    var notices: [String] = []
    let scanning = indexLoading || app.indexQueue.operationCount > 0
    let pendingSearch = app.searchWork.map { !$0.isCancelled } ?? false
    let refreshFailed = app.refreshButton.title == "Повторить обновление"
    let errors = [indexFailure].compactMap { $0 } + app.indexIssues
    let hasError = refreshFailed || !errors.isEmpty
    // Keep errors available while a retry is running; do not claim that
    // a still-pending query or index scan has returned zero results.
    if hasError {
      if indexFailure != nil || refreshFailed { notices.append("Не удалось обновить список") }
      if !app.indexIssues.isEmpty { notices.append("Не прочитано: \(app.indexIssues.count)") }
    }
    if app.manualRefreshStarted != nil { notices.append("Обновление…") }
    else if scanning && (app.tree.isEmpty || !app.searchQuery.isEmpty) { notices.append("Чтение заметок…") }
    // Debounce is intentionally short. Do not bounce the whole list down and
    // up for every keystroke when there are already visible indexed results.
    else if pendingSearch && app.tree.isEmpty && !app.searchQuery.isEmpty { notices.append("Поиск…") }
    else if app.searchStatus.stringValue.hasPrefix("Обновлено") { notices.append(app.searchStatus.stringValue) }
    if !app.groupingStatus.stringValue.isEmpty { notices.append(app.groupingStatus.stringValue) }
    if app.tree.isEmpty && !scanning && !pendingSearch && app.manualRefreshStarted == nil && !hasError {
      notices.append(app.searchQuery.isEmpty ? (scope == .favorites ? "Нет избранных заметок" : scope == .recent ? "Нет недавних заметок" : scope == .boards ? "Пока нет досок" : "Пока нет заметок") : "Ничего не найдено")
    }
    let message = notices.joined(separator: " · ")
    if feedback.stringValue != message {
      feedback.stringValue = message
      feedback.setAccessibilityLabel(message)
    }
    feedback.toolTip = (notices + errors).joined(separator: "\n")
    if feedback.isHidden != message.isEmpty { feedback.isHidden = message.isEmpty }
    let height: CGFloat = message.isEmpty ? 0 : 17
    if feedbackHeight?.constant != height { feedbackHeight?.constant = height }
    feedback.textColor = hasError ? .systemOrange : NativeLibraryRowText.muted
  }

  func setIndexLoading(_ loading: Bool, error: String? = nil) {
    indexLoading = loading
    if !loading { indexFailure = error }
    refreshLibraryChrome()
  }

  private func command(_ title: String, action: Selector, target: AnyObject, image: String? = nil) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = target
    if let image { item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil) }
    return item
  }
  private func scopeItem(_ value: NativeLibraryScope, title: String? = nil) -> NSMenuItem {
    let item = command(title ?? value.title, action: #selector(chooseScope(_:)), target: self)
    item.representedObject = value.persisted
    item.state = value == scope ? .on : .off
    return item
  }
  private func folderMenu() -> NSMenu {
    let menu = NSMenu(title: "Выбрать папку")
    menu.addItem(scopeItem(.folder("")))
    func addFolders(_ nodes: [NoteNode], to menu: NSMenu) {
      for node in nodes where node.isFolder {
        let value = NativeLibraryScope.folder(app.relativePath(node.url))
        let folders = node.children.filter(\.isFolder)
        if folders.isEmpty { menu.addItem(scopeItem(value)) }
        else {
          let branch = NSMenuItem(title: value.title, action: nil, keyEquivalent: "")
          branch.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
          let children = NSMenu(title: value.title)
          children.addItem(scopeItem(value, title: "Выбрать эту папку"))
          children.addItem(.separator()); addFolders(folders, to: children)
          branch.submenu = children; menu.addItem(branch)
        }
      }
    }
    addFolders(app.allNotes, to: menu)
    return menu
  }
  @objc private func createRootNote() { selectScope(.folder("")); app.newNote() }
  @objc private func chooseScope(_ item: NSMenuItem) {
    selectUserScope(NativeLibraryScope(persisted: item.representedObject as? String))
  }
  // User-facing document-kind changes need the root's save/draft guard and
  // editor route. Programmatic selectScope remains a pure list-selection API.
  private func selectUserScope(_ value: NativeLibraryScope) {
    switch value {
    case .boards: app.showBoardsFromLibrary()
    case .all, .sketches: app.showNotesFromLibrary()
    case .folder:
      if app.isBoardWorkspaceActive {
        _ = app.showNotesFromLibrary(scope: value)
      } else {
        selectScope(value)
      }
    case .recent, .favorites: selectScope(value)
    }
    syncSelection()
  }
  @objc private func toggleFolderTree() {
    if let workspace = app.floatingWorkspace {
      workspace.setVisible("folders", !workspace.isVisible("folders"))
    } else { onShowFolders?() }
  }
  @objc private func chooseSort(_ item: NSMenuItem) {
    if let order = LibrarySortOrder(rawValue: item.tag) { app.setLibrarySortOrder(order) }
  }
  @objc private func showScopeMenu(_ sender: NSButton) {
    let menu = NSMenu(title: "Область библиотеки")
    for value in [NativeLibraryScope.all, .recent, .favorites, .boards] { menu.addItem(scopeItem(value)) }
    menu.addItem(.separator())
    let folders = NSMenuItem(title: "Выбрать папку…", action: nil, keyEquivalent: "")
    folders.submenu = folderMenu(); menu.addItem(folders)
    let treeVisible = app.floatingWorkspace?.isVisible("folders") == true
    menu.addItem(command(treeVisible ? "Скрыть дерево папок" : "Показать дерево папок",
      action: #selector(toggleFolderTree), target: self))
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc private func showListActions(_ sender: NSButton) {
    let menu = NSMenu(title: "Сортировка и действия библиотеки")
    menu.autoenablesItems = false
    for order in LibrarySortOrder.allCases {
      let item = command(order.titleText, action: #selector(chooseSort(_:)), target: self)
      item.tag = order.rawValue; item.state = order == app.librarySortOrder ? .on : .off
      item.isEnabled = scope != .recent; menu.addItem(item)
    }
    menu.addItem(.separator())
    menu.addItem(command("Новая папка…", action: #selector(NotesApp.addTopic), target: app, image: "folder.badge.plus"))
    if case .folder(let path) = scope, !path.isEmpty {
      let sub = command("Новая подпапка…", action: #selector(NotesApp.contextNewFolder(_:)), target: app)
      sub.representedObject = ["path": path]; menu.addItem(sub)
    }
    menu.addItem(.separator())
    menu.addItem(command("Карта заметок", action: #selector(NotesApp.showNoteMap), target: app, image: "point.3.connected.trianglepath.dotted"))
    menu.addItem(command("Текстовые ссылки", action: #selector(NotesApp.showNoteLinkDetails), target: app, image: "link"))
    let attachments = command("Материалы заметки", action: #selector(NotesApp.showNoteAttachments), target: app, image: "paperclip")
    attachments.isEnabled = app.currentURL != nil; menu.addItem(attachments)
    menu.addItem(.separator())
    let refresh = command(app.manualRefreshStarted != nil ? "Обновление…" : app.refreshButton.title == "Повторить обновление" ? "Повторить обновление" : "Обновить список",
      action: #selector(NotesApp.refreshLibrary), target: app, image: "arrow.clockwise")
    refresh.isEnabled = app.refreshButton.isEnabled; menu.addItem(refresh)
    let grouping = command(app.groupingButton.title, action: #selector(NotesApp.groupNotesByMeaning), target: app)
    grouping.isEnabled = app.groupingButton.isEnabled; menu.addItem(grouping)
    if indexFailure != nil || !app.indexIssues.isEmpty {
      menu.addItem(command("Ошибки индексации…", action: #selector(showIndexIssues), target: self))
    }
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc private func showIndexIssues() {
    app.showError(([indexFailure].compactMap { $0 } + app.indexIssues).joined(separator: "\n"))
  }

  private func restoreScopeForLibraryIfNeeded() {
    guard libraryURL != app.root else { return }
    libraryURL = app.root
    indexFailure = nil  // a previous library's scan failure is not this one's
    scope = NativeLibraryScope(persisted: app.defaults.string(forKey: "nativeLibraryScope"))
    updateSearchPlaceholder()
    folderSignature = []
    items = []
  }

  private func updateSearchPlaceholder() {
    app.searchField.placeholderString = isEnabledInWorkspace && scope != .all
      ? "Поиск в списке" : "Поиск заметок"
    refreshLibraryChrome()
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
    refreshLibraryChrome()
    guard items.isEmpty || signature != folderSignature else { return }
    folderSignature = signature
    items = [Item(.scope(.folder("")))] + folderItems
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

  var usesFolderHierarchy: Bool {
    switch scope {
    case .all, .folder, .sketches: return true
    default: return false
    }
  }

  /// Arranged, already index-filtered tree -> scope-specific tree or flat list. Search stays within
  /// the selected scope; the global action selects All Notes before focusing it.
  func visibleNotes(from nodes: [NoteNode]) -> [NoteNode] {
    refresh()
    func flatten(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.flatMap { $0.isFolder ? flatten($0.children) : [$0] }
    }
    // Retain every real folder when browsing, including empty folders and
    // folders containing only boards. When filtering, retain only the ancestor
    // chain of matching text notes (never show a false hit from a hidden board).
    let browsing = app.searchQuery.isEmpty
    func textTree(_ entries: [NoteNode]) -> [NoteNode] {
      entries.compactMap { node in
        if !node.isFolder { return node.documentKind == .note ? node : nil }
        let children = textTree(node.children)
        guard browsing || !children.isEmpty else { return nil }
        return NoteNode(url: node.url, children: children, isFolder: true)
      }
    }
    let flat = flatten(nodes)
    let selected: [NoteNode]
    switch scope {
    case .all, .sketches: return textTree(nodes)
    case .folder(let path):
      if path.isEmpty { return nodes.filter { !$0.isFolder && $0.documentKind == .note } }
      let folder = app.findNode(app.root.appendingPathComponent(path), in: nodes)
      return textTree(folder?.children ?? [])
    case .boards: selected = flat.filter { $0.documentKind == .board }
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
    // Flat scopes can sort globally; hierarchical scopes return above,
    // retaining every directory boundary and the arranged sibling order.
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
    case .scope(let scope): selectUserScope(scope)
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
      case .boards: symbol = "rectangle.on.rectangle"
      case .sketches: symbol = "doc.on.doc"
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
    let resolved = url.resolvingSymlinksInPath().path
    let root = app.root.resolvingSymlinksInPath().path
    guard values?.isDirectory == true, values?.isSymbolicLink != true,
      resolved == root || resolved.hasPrefix(root + "/") else { return nil }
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
    if path.isEmpty {
      let note = NSMenuItem(title: "Новая заметка без папки", action: #selector(createRootNote), keyEquivalent: "")
      note.target = self; menu.addItem(note)
      let folder = NSMenuItem(title: "Новая папка…", action: #selector(NotesApp.addTopic), keyEquivalent: "")
      folder.target = app; menu.addItem(folder)
      return
    }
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

  func nativeLibraryNoteRowHeight(_ node: NoteNode) -> CGFloat { 46 }

  /// Compact filesystem row. The outline itself supplies hierarchy/disclosure;
  /// do not repeat paths or previews in the ordinary browsing view.
  func nativeLibraryTreeRow(_ node: NoteNode) -> NSView {
    let cell = NSTableCellView()
    let path = relativePath(node.url)
    let title = node.isFolder ? node.url.lastPathComponent : node.url.deletingPathExtension().lastPathComponent
    let tint = colorPalette.first { $0.1 == itemColors[path] }?.2
    let pinned = !node.isFolder && pinnedNotePaths.contains(path)
    let excluded = !node.isFolder && groupingExclusions.contains(path)
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: node.isFolder ? "folder" : pinned ? "pin" : excluded ? "hand.raised" : "doc.text", accessibilityDescription: nil)
    icon.contentTintColor = tint ?? NativeLibraryRowText.muted
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 13, weight: node.isFolder ? .medium : .regular)
    label.textColor = tint ?? NativeLibraryRowText.text
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    for child in [icon, label] {
      child.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(child)
    }
    cell.textField = label
    cell.setAccessibilityLabel([title, node.isFolder ? "Папка" : "Заметка",
      pinned ? "Закреплено" : nil, !node.isFolder && isFavorite(node.url) ? "Избранное" : nil]
      .compactMap { $0 }.joined(separator: ", "))
    cell.toolTip = path
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: ModernSpacing.xs),
      icon.widthAnchor.constraint(equalToConstant: 16),
      icon.heightAnchor.constraint(equalToConstant: 16),
      icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: ModernSpacing.iconGap),
      label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    if !node.isFolder && isFavorite(node.url) {
      let star = favoriteButton(for: node.url)
      star.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(star)
      NSLayoutConstraint.activate([
        star.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg),
        star.widthAnchor.constraint(equalToConstant: 22),
        star.heightAnchor.constraint(equalToConstant: 22),
        star.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        label.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -3),
      ])
    } else {
      label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg).isActive = true
    }
    return cell
  }

  /// Display-only row. Title, preview and location/date use cached NoteIndex
  /// metadata; no note file is read during layout or searching.
  func nativeLibraryNoteRow(_ node: NoteNode) -> NSView {
    let cell = NSTableCellView()
    let title = node.url.deletingPathExtension().lastPathComponent
    let path = relativePath(node.url.deletingLastPathComponent())
    let preview = node.documentKind == .board ? "Доска" : (node.snippet.isEmpty ? NativeLibraryRowText.preview(body: node.searchBody, title: title) : node.snippet)
    let parent = path.isEmpty ? "Без папки" : path
    // Dates aid scanning in a chronological list; otherwise give the preview
    // the whole row. Recent history stores paths, not last-open timestamps,
    // so display the actual modification date there (never a guessed visit date).
    let recent = nativeLibraryNavigation?.scope == .recent
    let usesCreationDate = librarySortOrder == .added && !recent
    let dateValue = usesCreationDate ? node.createdAt : node.modifiedAt
    let dateText = showDates ? dateValue.map { NativeLibraryRowText.date.string(from: $0) } : nil
    let date = recent || librarySortOrder == .added || librarySortOrder == .modified ? dateText : nil
    let dateMetadata = dateText.map { (usesCreationDate ? "Добавлено: " : "Изменено: ") + $0 }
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
    let metadata = NSTextField(labelWithString: date ?? "")
    metadata.font = .systemFont(ofSize: 10.5)
    metadata.textColor = NativeLibraryRowText.muted
    let icon = NSImageView()
    let excluded = groupingExclusions.contains(relativePath(node.url))
    icon.image = NSImage(systemSymbolName: isPinned ? "pin" : excluded ? "hand.raised" : node.documentKind == .board ? "rectangle.on.rectangle" : "doc.text", accessibilityDescription: nil)
    icon.contentTintColor = noteColor ?? NativeLibraryRowText.muted
    let star = isFavorite(node.url) ? favoriteButton(for: node.url) : nil
    cell.toolTip = [title, parent, dateMetadata].compactMap { $0 }.joined(separator: " — ")
    cell.setAccessibilityLabel([title, parent, dateMetadata, star == nil ? nil : "Избранное", preview.isEmpty ? nil : preview].compactMap { $0 }.joined(separator: ", "))
    for label in [heading, excerpt, metadata] {
      label.lineBreakMode = .byTruncatingTail
      label.maximumNumberOfLines = 1
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    var children: [NSView] = [heading, excerpt, icon]
    if date != nil { children.append(metadata) }
    if let star { children.append(star) }
    for child in children {
      child.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(child)
    }
    cell.textField = heading
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: ModernSpacing.sm),
      icon.widthAnchor.constraint(equalToConstant: 14), icon.heightAnchor.constraint(equalToConstant: 14),
      icon.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
      heading.topAnchor.constraint(equalTo: cell.topAnchor, constant: 6),
      heading.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: ModernSpacing.iconGap),
      excerpt.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      excerpt.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 2),
      excerpt.bottomAnchor.constraint(lessThanOrEqualTo: cell.bottomAnchor, constant: -4),
    ])
    if let star {
      NSLayoutConstraint.activate([
        heading.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -2),
        star.widthAnchor.constraint(equalToConstant: 22), star.heightAnchor.constraint(equalToConstant: 22),
        star.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
        star.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg),
      ])
    } else { heading.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg).isActive = true }
    if date != nil {
      metadata.setContentCompressionResistancePriority(.required, for: .horizontal)
      NSLayoutConstraint.activate([
        metadata.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg),
        metadata.centerYAnchor.constraint(equalTo: excerpt.centerYAnchor),
        excerpt.trailingAnchor.constraint(equalTo: metadata.leadingAnchor, constant: -5),
      ])
    } else { excerpt.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.lg).isActive = true }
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
    let candidates = (0..<outline.numberOfRows).filter {
      (outline.item(atRow: $0) as? NoteNode)?.isFolder == false
    }
    guard !candidates.isEmpty else { return true }
    let current = outline.selectedRow
    if enter {
      let row = candidates.contains(current) ? current : candidates[0]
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
    let row = down ? (candidates.first { $0 > current } ?? candidates.last!)
      : (candidates.last { $0 < current } ?? (current < 0 ? candidates.last! : candidates.first!))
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
