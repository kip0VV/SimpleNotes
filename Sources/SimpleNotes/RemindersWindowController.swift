import Cocoa

final class RemindersWindowController: NSWindowController, NSTableViewDataSource,
  NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSWindowDelegate
{
  unowned let app: NotesApp
  let search = NSSearchField()
  let filter = NSSegmentedControl(
    labels: ["Все", "Сегодня", "7 дней", "С повтором"], trackingMode: .selectOne,
    target: nil, action: nil)
  let sort = ModernPopUpButton(frame: .zero, pullsDown: false)
  let table = NSTableView()
  let count = NSTextField(labelWithString: "")
  let openButton = ModernButton(title: "Открыть заметку", target: nil, action: nil)
  let editButton = ModernButton(title: "Изменить время", target: nil, action: nil)
  let cancelButton = ModernButton(title: "Отменить напоминание", target: nil, action: nil)
  private(set) var reminders: [ActiveReminder] = []
  private(set) var displayed: [ActiveReminder] = []
  private var searchWork: DispatchWorkItem?
  private let formatter = DateFormatter()
  private let day = DateFormatter()
  private let navigation = NSStackView()
  private var hostedInWorkspace = false
  private weak var sectionControls: NSStackView?
  private weak var headerTitle: NSView?
  private weak var headerBell: NSView?
  private var folderWidth: NSLayoutConstraint?
  private weak var contentHost: NSView?
  private var lastHostedSize = NSSize.zero
  private let details = NSStackView()
  let empty = NSTextField(labelWithString: "")
  private let notificationState = NSTextField(labelWithString: "")
  private let subject = NSTextField(wrappingLabelWithString: "")
  private let preview = NSTextField(wrappingLabelWithString: "")
  private let when = NSTextField(labelWithString: "")
  private let repeatLabel = NSTextField(labelWithString: "")
  private let location = NSTextField(labelWithString: "")
  private let folders = ModernPopUpButton(frame: .zero, pullsDown: true)
  private var filterButtons: [ModernButton] = []
  private var folderScope: String?
  private var detailsClosed = false
  private var reloading = false
  private var noteIndex: [String: NoteNode] = [:]

  private func label(_ title: String, _ size: CGFloat, bold: Bool = false) -> NSTextField {
    let text = NSTextField(labelWithString: title)
    text.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    text.textColor = bold ? ModernPalette.text : ModernPalette.muted
    text.lineBreakMode = .byTruncatingTail
    return text
  }
  private func surface(_ view: NSView, radius: CGFloat = 15) {
    view.wantsLayer = true
    view.layer?.cornerRadius = min(6, radius)
    view.layer?.backgroundColor = ModernPalette.surface.cgColor
  }
  private func vertical(_ group: NSStackView, _ views: [NSView], padding: CGFloat = 14) {
    group.orientation = .vertical; group.alignment = .leading; group.spacing = 10
    group.edgeInsets = NSEdgeInsets(top: padding, left: padding, bottom: padding, right: padding)
    for view in views {
      group.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: group.widthAnchor, constant: -2 * padding).isActive = true
    }
  }
  private func button(_ name: String, _ icon: String, _ action: Selector, target: AnyObject? = nil) -> ModernButton {
    let button = ModernButton(title: name, target: target ?? self, action: action)
    button.image = NSImage(systemSymbolName: icon, accessibilityDescription: name)
    button.imagePosition = name.isEmpty ? .imageOnly : .imageLeading
    button.font = .systemFont(ofSize: 12, weight: .medium)
    button.controlSize = .small
    return button
  }

  init(app: NotesApp) {
    self.app = app
    let window = RemindersWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Напоминания"
    window.minSize = NSSize(width: 700, height: 470)
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.center()
    window.setFrameAutosaveName("SimpleNotes.Reminders")
    window.searchField = search
    window.delegate = self
    window.titlebarAppearsTransparent = true
    window.backgroundColor = ModernPalette.sidebar
    day.locale = Locale(identifier: "ru_RU"); day.dateFormat = "d MMMM"
    formatter.locale = day.locale; formatter.dateFormat = "HH:mm"
    search.placeholderString = "Найти напоминание"
    search.setAccessibilityLabel("Поиск напоминаний")
    search.delegate = self; search.focusRingType = .none
    search.controlSize = .small
    search.widthAnchor.constraint(equalToConstant: 176).isActive = true
    let add = button("Добавить", "plus", #selector(addReminder(_:)))
    add.role = .primary
    let bell = NSImageView(image: NSImage(systemSymbolName: "bell", accessibilityDescription: nil)!)
    bell.contentTintColor = ModernPalette.accent
    let title = NSStackView()
    vertical(title, [label("Напоминания", 16, bold: true)], padding: 0)
    headerTitle = title; headerBell = bell
    let header = NSStackView(views: [bell, title, NSView(), search, add])
    header.spacing = 12
    header.edgeInsets = NSEdgeInsets(top: 8, left: 18, bottom: 8, right: 14)
    surface(header)
    filter.selectedSegment = 0
    let segments = NSStackView(); segments.spacing = 2
    for index in 0..<filter.segmentCount {
      let option = ModernButton(title: filter.label(forSegment: index) ?? "", target: self, action: #selector(filterClicked(_:)))
      option.controlSize = .small; option.tag = index; option.font = .systemFont(ofSize: 11)
      filterButtons.append(option); segments.addArrangedSubview(option)
    }
    segments.wantsLayer = true; segments.layer?.backgroundColor = ModernPalette.sidebar.cgColor
    segments.layer?.cornerRadius = 9
    sort.addItems(withTitles: ["Ближайшие сначала", "По названию"])
    sort.target = self; sort.action = #selector(changeFilter); sort.isBordered = false
    sort.font = .systemFont(ofSize: 11); sort.setAccessibilityLabel("Сортировка напоминаний")
    let controls = NSStackView(views: [segments, NSView(), sort])
    sectionControls = controls
    controls.spacing = 4
    controls.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
    surface(controls, radius: 12)
    table.headerView = nil; table.backgroundColor = .clear
    table.style = .plain; table.intercellSpacing = .zero
    table.selectionHighlightStyle = .none
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("reminder"))
    column.minWidth = 200; column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.dataSource = self; table.delegate = self
    table.target = self; table.action = #selector(showDetails); table.doubleAction = #selector(openSelected)
    table.setAccessibilityLabel("Все активные напоминания")
    let menu = NSMenu(); menu.delegate = self; table.menu = menu
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true; scroll.drawsBackground = false
    scroll.documentView = table
    let list = NSView(); surface(list)
    empty.textColor = ModernPalette.muted; empty.font = .systemFont(ofSize: 13)
    empty.alignment = .center; empty.maximumNumberOfLines = 3
    for child in [scroll, empty] { child.translatesAutoresizingMaskIntoConstraints = false; list.addSubview(child) }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: 12),
      scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: -12),
      scroll.topAnchor.constraint(equalTo: list.topAnchor, constant: 8),
      scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor, constant: -8),
      empty.centerXAnchor.constraint(equalTo: list.centerXAnchor), empty.centerYAnchor.constraint(equalTo: list.centerYAnchor)
    ])
    for field in [notificationState, count] {
      field.font = .systemFont(ofSize: 11); field.textColor = ModernPalette.muted
    }
    let footer = NSStackView(views: [notificationState, NSView(), count])
    footer.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
    surface(footer, radius: 12)
    let center = NSStackView()
    vertical(center, [controls, list, footer], padding: 0)
    list.setContentHuggingPriority(.defaultLow, for: .vertical)
    let close = button("", "xmark", #selector(closeDetails))
    close.setAccessibilityLabel("Скрыть сведения")
    let detailTitle = NSStackView(views: [label("Напоминание", 14, bold: true), NSView(), close])
    subject.font = .systemFont(ofSize: 13, weight: .semibold); subject.textColor = ModernPalette.text
    subject.maximumNumberOfLines = 2; subject.lineBreakMode = .byTruncatingTail
    preview.font = .systemFont(ofSize: 11); preview.textColor = ModernPalette.muted
    preview.maximumNumberOfLines = 3; preview.lineBreakMode = .byTruncatingTail
    let summary = NSStackView()
    vertical(summary, [subject, preview], padding: 10)
    summary.wantsLayer = true; summary.layer?.cornerRadius = 6; summary.layer?.backgroundColor = ModernPalette.sidebar.cgColor
    for field in [when, repeatLabel, location] {
      field.font = .systemFont(ofSize: 12); field.lineBreakMode = .byTruncatingMiddle
      field.textColor = ModernPalette.text
    }
    openButton.role = .primary; editButton.role = .secondary
    openButton.target = self; openButton.action = #selector(openSelected)
    editButton.target = self; editButton.action = #selector(editSelected)
    cancelButton.target = self; cancelButton.action = #selector(cancelSelected)
    cancelButton.font = .systemFont(ofSize: 11); cancelButton.controlSize = .small
    vertical(details, [detailTitle, summary, label("Когда", 11), when, label("Повтор", 11), repeatLabel,
      label("Заметка", 11), location, NSView(), openButton, editButton, cancelButton])
    details.spacing = 7
    surface(details)
    details.widthAnchor.constraint(equalToConstant: 218).isActive = true
    let body = NSStackView(views: [center, details]); body.spacing = 12; body.alignment = .top
    center.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true
    details.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true
    let work = NSStackView()
    vertical(work, [header, body], padding: 0)
    header.heightAnchor.constraint(equalToConstant: 60).isActive = true
    controls.heightAnchor.constraint(equalToConstant: 42).isActive = true
    footer.heightAnchor.constraint(equalToConstant: 36).isActive = true
    let current = button("Напоминания", "bell", #selector(resetFilters))
    current.state = .on
    folders.isBordered = false; folders.font = .systemFont(ofSize: 12)
    let links = [button("Все заметки", "doc.text", #selector(NotesApp.showNotesSidebar), target: app),
      button("Полотно дат", "calendar", #selector(NotesApp.showDateBoard), target: app), current]
    let settings = button("Настройки", "gearshape", #selector(NotesApp.showSettings), target: app)
    for link in links + [settings] { link.alignment = .left }
    vertical(navigation, [label("SimpleNotes", 15, bold: true)] + links + [folders, NSView(), settings])
    folderWidth = navigation.constraints.first { ($0.firstItem as? NSView) === folders && $0.firstAttribute == .width }
    navigation.widthAnchor.constraint(equalToConstant: 186).isActive = true
    surface(navigation)
    let root = NSStackView(views: [navigation, work])
    root.spacing = 12; root.alignment = .top
    root.translatesAutoresizingMaskIntoConstraints = false
    let content = window.contentView!
    contentHost = content
    content.addSubview(root)
    NSLayoutConstraint.activate([
      root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
      root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
      root.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
      root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
      navigation.heightAnchor.constraint(equalTo: root.heightAnchor),
      work.heightAnchor.constraint(equalTo: root.heightAnchor)
    ])
    window.initialFirstResponder = table
    updateButtons()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func refresh(_ reminders: [ActiveReminder]) {
    self.reminders = reminders
    noteIndex.removeAll()
    func collect(_ nodes: [NoteNode]) {
      for node in nodes {
        if node.isFolder { collect(node.children) }
        else { noteIndex[app.relativePath(node.url)] = node }
      }
    }
    collect(app.allNotes)
    let paths = Set(reminders.map { ($0.path as NSString).deletingLastPathComponent })
    if let folderScope, !paths.contains(folderScope) { self.folderScope = nil }
    folders.removeAllItems()
    folders.addItem(withTitle: "Мои папки")
    folders.addItem(withTitle: "Все папки")
    for path in paths.sorted() {
      folders.addItem(withTitle: path.isEmpty ? "Без папки" : path)
      folders.lastItem?.representedObject = path
    }
    folders.target = self; folders.action = #selector(selectFolder)
    applyFilter()
  }

  @objc private func filterClicked(_ button: NSButton) {
    filter.selectedSegment = button.tag
    applyFilter()
  }
  @objc private func selectFolder() {
    folderScope = folders.selectedItem?.representedObject as? String
    applyFilter()
  }
  @objc private func resetFilters() {
    folderScope = nil; search.stringValue = ""; filter.selectedSegment = 0
    applyFilter()
  }
  @objc private func addReminder(_ sender: NSButton) {
    let menu = NSMenu()
    let paths = noteIndex.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    if paths.isEmpty { menu.addItem(withTitle: "Сначала сохрани заметку", action: nil, keyEquivalent: "") }
    let active = Set(reminders.map(\.path))
    for path in paths {
      let item = menu.addItem(withTitle: (path as NSString).deletingPathExtension, action: #selector(chooseNote(_:)), keyEquivalent: "")
      item.representedObject = ["path": path]; item.target = self
      if active.contains(path) { item.state = .on }
    }
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  @objc private func chooseNote(_ item: NSMenuItem) { app.contextReminder(item) }
  @objc private func closeDetails() { detailsClosed = true; updateButtons() }
  @objc private func showDetails() { detailsClosed = false; updateButtons() }
  func windowDidResize(_ notification: Notification) { updateButtons() }
  func refreshHostedLayout() {
    guard let size = contentHost?.bounds.size, size != lastHostedSize else { return }
    lastHostedSize = size
    updateButtons()
  }

  /// In standard planning the outer workspace owns the section navigation.
  /// Keep the folder filter available and preserve its selection when mounting
  /// the same controller. Restore the original controls when detached.
  func setHostedInWorkspace(_ hosted: Bool) {
    guard hosted != hostedInWorkspace, let sectionControls else { return }
    hostedInWorkspace = hosted
    folderWidth?.isActive = false
    if hosted {
      navigation.removeArrangedSubview(folders); folders.removeFromSuperview()
      sectionControls.insertArrangedSubview(folders, at: 1)
      folderWidth = folders.widthAnchor.constraint(equalToConstant: 126)
    } else {
      sectionControls.removeArrangedSubview(folders); folders.removeFromSuperview()
      navigation.insertArrangedSubview(folders, at: max(0, navigation.arrangedSubviews.count - 2))
      folderWidth = folders.widthAnchor.constraint(equalTo: navigation.widthAnchor, constant: -28)
    }
    folderWidth?.isActive = true
    headerTitle?.isHidden = hosted; headerBell?.isHidden = hosted
    lastHostedSize = .zero
    updateButtons()
  }
  @objc func changeFilter() { applyFilter() }

  func controlTextDidChange(_ notification: Notification) {
    searchWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.applyFilter() }
    searchWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
  }

  func applyFilter(now: Date = Date()) {
    let selected = selectedReminder?.path
    for option in filterButtons {
      option.showsSelection = true
      option.state = option.tag == filter.selectedSegment ? .on : .off
    }
    folders.item(at: 0)?.title = folderScope.map { $0.isEmpty ? "Без папки" : $0 } ?? "Мои папки"
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let calendar = Calendar.current
    let weekEnd = calendar.date(byAdding: .day, value: 7, to: now) ?? now
    displayed = reminders.filter { reminder in
      if let folderScope, (reminder.path as NSString).deletingLastPathComponent != folderScope { return false }
      let dateMatches: Bool
      switch filter.selectedSegment {
      case 1: dateMatches = calendar.isDate(reminder.date, inSameDayAs: now)
      case 2: dateMatches = reminder.date < weekEnd
      case 3: dateMatches = reminder.repetition != .none
      default: dateMatches = true
      }
      return dateMatches && (query.isEmpty || reminder.path.range(
        of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
    }.sorted {
      if sort.indexOfSelectedItem == 1 {
        let first = URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent
        let second = URL(fileURLWithPath: $1.path).deletingPathExtension().lastPathComponent
        let comparison = first.localizedStandardCompare(second)
        if comparison != .orderedSame { return comparison == .orderedAscending }
      }
      return $0.date == $1.date
        ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : $0.date < $1.date
    }
    reloading = true
    table.reloadData()
    table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: displayed.indices))
    if let selected = selected, let row = displayed.firstIndex(where: { $0.path == selected }) {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    } else {
      if displayed.isEmpty { table.deselectAll(nil) }
      else { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }
    reloading = false
    empty.isHidden = !displayed.isEmpty
    empty.stringValue = reminders.isEmpty ? "Нет активных напоминаний\nВыбери «Добавить» и укажи заметку." : "По этим условиям ничего не найдено"
    notificationState.stringValue = app.notificationsEnabled ? "Уведомления включены" : "Уведомления выключены"
    count.stringValue = displayed.isEmpty
      ? ""
      : "Показано \(displayed.count) из \(reminders.count)"
    updateButtons()
  }

  var selectedReminder: ActiveReminder? {
    displayed.indices.contains(table.selectedRow) ? displayed[table.selectedRow] : nil
  }

  func numberOfRows(in tableView: NSTableView) -> Int { displayed.count }

  private func startsDay(_ row: Int) -> Bool {
    guard displayed.indices.contains(row) else { return false }
    return row == 0 || !Calendar.current.isDate(displayed[row].date, inSameDayAs: displayed[row - 1].date)
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    startsDay(row) ? 98 : 68
  }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard displayed.indices.contains(row) else { return nil }
    let reminder = displayed[row]
    let cell = NSTableCellView()
    let title = label(URL(fileURLWithPath: reminder.path).deletingPathExtension().lastPathComponent, 13, bold: true)
    let folder = (reminder.path as NSString).deletingLastPathComponent
    let subtitle = label([folder.isEmpty ? "Без папки" : folder, reminder.repetition == .none ? "" : reminder.repetition.title]
      .filter { !$0.isEmpty }.joined(separator: "  ·  "), 11)
    for field in [title, subtitle] { field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
    let captions = NSStackView()
    vertical(captions, [title, subtitle], padding: 0); captions.spacing = 4
    let time = label(formatter.string(from: reminder.date), 15, bold: true)
    time.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
    time.textColor = ModernPalette.accent
    let more = button("", "ellipsis", #selector(rowMenu(_:)))
    more.tag = row; more.toolTip = "Действия напоминания"
    more.setAccessibilityLabel("Действия напоминания")
    let card = NSStackView(views: [time, captions, more]); card.spacing = 16
    card.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 8)
    card.wantsLayer = true; card.layer?.cornerRadius = 12
    card.layer?.backgroundColor = (table.selectedRow == row ? ModernPalette.selection : ModernPalette.hover).cgColor
    card.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(card)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
      card.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
      card.heightAnchor.constraint(equalToConstant: 60),
      card.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
      captions.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -136),
      time.widthAnchor.constraint(equalToConstant: 54),
      more.widthAnchor.constraint(equalToConstant: 28)
    ])
    if startsDay(row) {
      let calendar = Calendar.current
      let prefix = calendar.isDateInToday(reminder.date) ? "Сегодня · " : calendar.isDateInTomorrow(reminder.date) ? "Завтра · " : ""
      let heading = label(prefix + day.string(from: reminder.date), 11)
      heading.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(heading)
      heading.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4).isActive = true
      heading.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8).isActive = true
    }
    cell.toolTip = reminder.path
    return cell
  }

  @objc private func rowMenu(_ sender: NSButton) {
    guard displayed.indices.contains(sender.tag) else { return }
    table.selectRowIndexes(IndexSet(integer: sender.tag), byExtendingSelection: false)
    let menu = NSMenu()
    fillMenu(menu)
    ModernDropdown.present(menu: menu, anchor: sender)
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !reloading else { return }
    detailsClosed = false
    updateButtons()
  }
  private func updateButtons() {
    let size = contentHost?.bounds.size ?? .zero
    navigation.isHidden = hostedInWorkspace || size.width < 960
    if navigation.isHidden && !hostedInWorkspace && folderScope != nil {
      folderScope = nil; applyFilter(); return
    }
    details.isHidden = detailsClosed || selectedReminder == nil || size.height < 395
      || (hostedInWorkspace && size.width < 880)
    preview.isHidden = size.height < 550
    for button in [openButton, editButton, cancelButton] { button.isEnabled = selectedReminder != nil }
    guard let selected = selectedReminder else { return }
    let visible = table.rows(in: table.visibleRect)
    if visible.location != NSNotFound {
      for row in visible.location..<NSMaxRange(visible) {
        let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false)
        cell?.subviews.first?.layer?.backgroundColor = (table.selectedRow == row ? ModernPalette.selection : ModernPalette.hover).cgColor
      }
    }
    subject.stringValue = URL(fileURLWithPath: selected.path).deletingPathExtension().lastPathComponent
    preview.stringValue = noteIndex[selected.path]?.snippet ?? ""
    preview.isHidden = preview.isHidden || preview.stringValue.isEmpty
    let fullDate = DateFormatter()
    fullDate.locale = day.locale; fullDate.dateFormat = "d MMMM yyyy · HH:mm"
    when.stringValue = fullDate.string(from: selected.date)
    repeatLabel.stringValue = selected.repetition.title
    location.stringValue = selected.path; location.toolTip = selected.path
  }

  private func item(for path: String) -> NSMenuItem {
    let item = NSMenuItem()
    item.representedObject = ["path": path]
    return item
  }

  @objc func openSelected() {
    guard let reminder = selectedReminder else { return }
    let button = ModernButton()
    button.identifier = NSUserInterfaceItemIdentifier(reminder.path)
    app.openListedReminder(button)
    if app.currentURL?.path == app.root.appendingPathComponent(reminder.path).path { app.showWindow() }
  }

  @objc func editSelected() {
    guard let reminder = selectedReminder else { return }
    app.contextReminder(item(for: reminder.path))
  }

  @objc func cancelSelected() {
    guard let reminder = selectedReminder else { return }
    app.contextCancelReminder(item(for: reminder.path))
    refresh(app.activeReminders())
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
    guard displayed.indices.contains(row) else { return }
    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    fillMenu(menu)
  }
  private func fillMenu(_ menu: NSMenu) {
    for (title, action) in [
      ("Открыть заметку", #selector(openSelected)),
      ("Изменить время и повтор…", #selector(editSelected)),
      ("Отменить напоминание", #selector(cancelSelected)),
    ] {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = self
      menu.addItem(item)
    }
  }
}

private final class RemindersWindow: NSWindow {
  weak var searchField: NSSearchField?

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command],
      NotesApp.shortcutCharacter(keyCode: UInt32(event.keyCode)) == "f"
    {
      makeFirstResponder(searchField)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}
