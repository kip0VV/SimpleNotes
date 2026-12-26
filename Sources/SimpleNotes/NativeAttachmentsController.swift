import Cocoa

/// The resolver belongs to the current library and must verify the live ID
/// before opening. Missing and ambiguous records are never silently rebound.
enum AttachmentTargetResolution { case resolved(URL), missing, ambiguous }

final class NativeAttachmentsController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
  private struct Row {
    let attachment: NoteAttachment
    let title: String
    let detail: String
    let resolution: AttachmentTargetResolution?
    let sourceAvailable: Bool
  }
  private let root: URL
  private var source: AttachmentSource?
  private let currentNote: URL?
  private let sourceTitle: String?
  private let candidates: () -> [URL]
  private let ensureSource: () throws -> AttachmentSource
  private let ensureID: (URL) throws -> UUID
  private let resolve: (UUID) -> AttachmentTargetResolution
  private let openNote: (UUID) -> Bool
  private let describeSource: (AttachmentSource) -> String?
  private let openSource: ((AttachmentSource) -> Void)?
  private let isCurrent: () -> Bool
  private let validateSourceForMutation: (AttachmentSource) -> Bool
  private let onChange: () -> Void
  private let showUsages: Bool
  private let list = NSTableView()
  private let status = NSTextField(labelWithString: "")
  private let mode = ModernSegmentedControl(labels: ["Материалы", "Где используется"], trackingMode: .selectOne, target: nil, action: nil)
  private let add = ModernButton(title: "Прикрепить…", target: nil, action: nil)
  private let open = ModernButton(title: "Открыть", target: nil, action: nil)
  private let remove = ModernButton(title: "Отвязать", target: nil, action: nil)
  private let closeButton = ModernButton(title: "Закрыть", target: nil, action: nil)
  private var rows: [Row] = []
  private var picker: NativeNoteLinkPicker?
  private var readable = true
  private var usagesMode: Bool { showUsages && mode.selectedSegment == 1 }

  init(root: URL, source: AttachmentSource?, currentNote: URL? = nil, title: String = "Прикреплённые заметки",
    sourceTitle: String? = nil, candidates: @escaping () -> [URL], ensureSource: @escaping () throws -> AttachmentSource,
    ensureID: @escaping (URL) throws -> UUID, resolve: @escaping (UUID) -> AttachmentTargetResolution,
    openNote: @escaping (UUID) -> Bool, describeSource: @escaping (AttachmentSource) -> String? = { _ in nil },
    openSource: ((AttachmentSource) -> Void)? = nil, isCurrent: @escaping () -> Bool = { true },
    validateSourceForMutation: @escaping (AttachmentSource) -> Bool = { _ in true },
    onChange: @escaping () -> Void = {}) {
    self.root = root.standardizedFileURL; self.source = source; self.currentNote = currentNote
    self.sourceTitle = sourceTitle; self.candidates = candidates; self.ensureSource = ensureSource; self.ensureID = ensureID
    self.resolve = resolve; self.openNote = openNote; self.describeSource = describeSource; self.openSource = openSource
    self.isCurrent = isCurrent; self.validateSourceForMutation = validateSourceForMutation; self.onChange = onChange
    self.showUsages = currentNote != nil || source?.kind == .note
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init(window: panel)
    panel.title = title; panel.minSize = NSSize(width: 380, height: 300)
    panel.isReleasedWhenClosed = false; panel.delegate = self
    build(in: panel)
    reload()
  }
  required init?(coder: NSCoder) { nil }

  private func build(in panel: NSPanel) {
    let body = NSView()
    body.wantsLayer = true; body.layer?.backgroundColor = ModernPalette.surface.cgColor
    panel.contentView = body
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("attachments.item"))
    column.resizingMask = .autoresizingMask; list.addTableColumn(column)
    list.headerView = nil; list.rowHeight = 44; list.intercellSpacing = NSSize(width: 0, height: 2)
    list.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    list.backgroundColor = ModernPalette.canvas
    list.allowsMultipleSelection = false; list.allowsEmptySelection = true
    list.delegate = self; list.dataSource = self; list.target = self; list.doubleAction = #selector(openSelected)
    list.identifier = NSUserInterfaceItemIdentifier("attachments.list")
    list.setAccessibilityIdentifier("attachments.list"); list.setAccessibilityLabel("Прикрепления")
    let scroll = NSScrollView(); scroll.documentView = list; scroll.borderType = .noBorder
    scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
    scroll.wantsLayer = true; scroll.layer?.cornerRadius = 8; scroll.layer?.masksToBounds = true
    scroll.layer?.borderWidth = 0.5; scroll.layer?.borderColor = ModernPalette.line.cgColor
    scroll.backgroundColor = ModernPalette.canvas
    mode.identifier = NSUserInterfaceItemIdentifier("attachments.mode")
    mode.setAccessibilityIdentifier("attachments.mode"); mode.setAccessibilityLabel("Раздел прикреплений")
    mode.presentation = .tabs
    mode.font = .systemFont(ofSize: 13, weight: .medium)
    mode.selectedSegment = 0; mode.target = self; mode.action = #selector(changeAttachmentMode)
    mode.isHidden = !showUsages
    status.font = .systemFont(ofSize: 12); status.textColor = ModernPalette.muted
    status.lineBreakMode = .byTruncatingTail; status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    status.identifier = NSUserInterfaceItemIdentifier("attachments.feedback"); status.setAccessibilityIdentifier("attachments.feedback")
    let definitions: [(ModernButton, String, Selector, ModernButton.Role)] = [
      (add, "attachments.add", #selector(addAttachment), .primary),
      (open, "attachments.open", #selector(openSelected), .plain),
      (remove, "attachments.remove", #selector(removeSelected), .plain),
      (closeButton, "attachments.close", #selector(closeClicked), .plain)]
    for (button, id, action, role) in definitions {
      button.role = role; button.target = self; button.action = action
      button.isBordered = false; button.focusRingType = .default
      button.identifier = NSUserInterfaceItemIdentifier(id); button.setAccessibilityIdentifier(id)
      button.setAccessibilityLabel(button.title)
      button.font = .systemFont(ofSize: 13, weight: .medium)
      button.controlSize = .small
    }
    closeButton.keyEquivalent = "\u{1b}"
    let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let controls = NSStackView(views: [add, open, remove, spacer, closeButton]); controls.orientation = .horizontal
    controls.alignment = .centerY; controls.spacing = ModernSpacing.controlGap
    let content = NSStackView(views: showUsages ? [mode, scroll, status, controls] : [scroll, status, controls])
    content.orientation = .vertical; content.alignment = .leading; content.spacing = ModernSpacing.md
    content.translatesAutoresizingMaskIntoConstraints = false; body.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 16),
      content.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -16),
      content.topAnchor.constraint(equalTo: body.topAnchor, constant: ModernSpacing.panelInset),
      content.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -ModernSpacing.panelInset),
      scroll.widthAnchor.constraint(equalTo: content.widthAnchor), scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 130),
      status.widthAnchor.constraint(equalTo: content.widthAnchor), controls.widthAnchor.constraint(equalTo: content.widthAnchor),
      controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 30),
    ])
    list.nextKeyView = add; add.nextKeyView = open; open.nextKeyView = remove; remove.nextKeyView = closeButton
    closeButton.nextKeyView = showUsages ? mode : list; mode.nextKeyView = list
  }

  func present(owner: NSWindow) {
    guard let panel = window else { return }
    panel.appearance = owner.effectiveAppearance
    let size = panel.frame.size
    panel.setFrameOrigin(NSPoint(x: owner.frame.midX - size.width / 2, y: owner.frame.midY - size.height / 2))
    if let screen = owner.screen { panel.setFrame(panel.constrainFrameRect(panel.frame, to: screen), display: false) }
    reload()
    showWindow(nil); panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(rows.isEmpty && !usagesMode ? add : list)
  }

  // A note panel is tied to both its captured path and the identity it began
  // with (or explicitly allocated afterwards). A new file at the same path
  // must not inherit the previous panel's attachment mutations.
  private func validSource() -> Bool {
    guard isCurrent() else { return false }
    guard let source, source.kind == .note, let currentNote else { return true }
    guard case .resolved(let current) = resolve(source.id) else { return false }
    return current.standardizedFileURL == currentNote.standardizedFileURL
  }

  func reload() {
    let old = selected?.attachment
    rows = []; readable = true
    guard validSource() else {
      readable = false; status.stringValue = "Библиотека или источник изменились. Открой прикрепления заново."
      status.textColor = .systemOrange; list.reloadData(); updateButtons(); return
    }
    do {
      let store = AttachmentStore(root: root)
      if let source {
        if usagesMode {
          rows = try store.usages(of: source.id).map { record in
            let description = describeSource(record.source)
            let kindName: String
            switch record.source.kind { case .note: kindName = "Заметка"; case .dayTask: kindName = "Дело"; case .dateCard: kindName = "Карточка даты" }
            return Row(attachment: record, title: description ?? record.sourceTitle ?? record.source.id.uuidString,
              detail: description == nil ? kindName + " · источник недоступен" : kindName,
              resolution: nil, sourceAvailable: description != nil)
          }
        } else {
          rows = try store.list(for: source).map { record in
            let resolution = resolve(record.target)
            let title: String, detail: String
            switch resolution {
            case .resolved(let url):
              title = url.deletingPathExtension().lastPathComponent
              let prefix = root.path == "/" ? "/" : root.path + "/"
              detail = url.standardizedFileURL.path.hasPrefix(prefix) ? String(url.standardizedFileURL.path.dropFirst(prefix.count)) : "Заметка"
            case .missing: title = record.targetTitle ?? record.target.uuidString; detail = "Заметка недоступна"
            case .ambiguous: title = record.targetTitle ?? record.target.uuidString; detail = "Неоднозначный идентификатор"
            }
            return Row(attachment: record, title: title, detail: detail, resolution: resolution, sourceAvailable: false)
          }
        }
      }
      status.stringValue = rows.isEmpty ? (usagesMode ? "Эта заметка пока нигде не прикреплена" : "Прикреплённых заметок пока нет") : ""
      status.textColor = ModernPalette.muted
    } catch { readable = false; status.stringValue = error.localizedDescription; status.textColor = .systemOrange }
    status.toolTip = status.stringValue
    list.reloadData()
    if let old, let index = rows.firstIndex(where: { $0.attachment.source == old.source && $0.attachment.target == old.target }) {
      list.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    } else if !rows.isEmpty { list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    else { list.deselectAll(nil) }
    updateButtons()
  }

  private var selected: Row? { rows.indices.contains(list.selectedRow) ? rows[list.selectedRow] : nil }
  private func updateButtons() {
    list.setAccessibilityLabel(usagesMode ? "Где используется заметка" : "Прикреплённые заметки")
    let valid = readable && validSource()
    add.isEnabled = valid && !usagesMode && picker == nil
    remove.isEnabled = valid && !usagesMode && selected != nil
    if valid, let row = selected {
      if usagesMode { open.isEnabled = readable && row.sourceAvailable && openSource != nil }
      else if case .resolved? = row.resolution { open.isEnabled = readable }
      else { open.isEnabled = false }
    } else { open.isEnabled = false }
  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ModernRowView() }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
    guard rows.indices.contains(index) else { return nil }
    let row = rows[index]
    let cell = NSTableCellView()
    let title = NSTextField(labelWithString: row.title)
    title.font = .systemFont(ofSize: 13, weight: .medium); title.textColor = .labelColor; title.lineBreakMode = .byTruncatingTail
    let detail = NSTextField(labelWithString: row.detail)
    detail.font = .systemFont(ofSize: 11); detail.textColor = .secondaryLabelColor; detail.lineBreakMode = .byTruncatingTail
    for label in [title, detail] { label.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(label) }
    cell.textField = title
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: ModernSpacing.rowInset), title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -ModernSpacing.rowInset),
      title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5), detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
      detail.trailingAnchor.constraint(equalTo: title.trailingAnchor), detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
      detail.bottomAnchor.constraint(lessThanOrEqualTo: cell.bottomAnchor, constant: -4),
    ])
    cell.setAccessibilityLabel(row.title + ", " + row.detail)
    cell.toolTip = row.title + " — " + row.detail
    return cell
  }

  @objc private func changeAttachmentMode() { reload() }
  @objc private func closeClicked() { close() }
  func windowWillClose(_ notification: Notification) { picker?.cancel(); picker = nil }
  @objc private func addAttachment() {
    guard readable, validSource(), picker == nil, let owner = window else { reload(); return }
    let picker = NativeNoteLinkPicker(owner: owner, candidates: candidates(), current: currentNote, root: root,
      title: "Прикрепить заметку", confirmTitle: "Прикрепить", emptyTitle: "Нет заметок для прикрепления") { [weak self] selected in
      guard let self else { return }; self.picker = nil
      guard let selected else { self.updateButtons(); return }
      guard self.validSource() else { self.reload(); return }
      do {
        let store = AttachmentStore(root: self.root)
        // Don't allocate either identity if the relationship file is already
        // known to be corrupt or unsupported. The store rechecks under its lock.
        _ = try store.all()
        // Both identities are allocated only after this explicit confirmation.
        let source = try self.ensureSource()
        guard self.source == nil || self.source == source else { throw self.staleSource() }
        self.source = source
        guard self.validSource() else { throw self.staleSource() }
        let target = try self.ensureID(selected)
        // Fresh source uniqueness/existence check belongs only to a confirmed
        // mutation, never to row rendering or a reload of the panel.
        guard self.validSource(), self.validateSourceForMutation(source) else { throw self.staleSource() }
        let added = try store.add(source: source, target: target,
          sourceTitle: self.describeSource(source) ?? self.sourceTitle, targetTitle: selected.deletingPathExtension().lastPathComponent)
        self.onChange(); self.reload()
        if !added { self.status.stringValue = "Эта заметка уже прикреплена" }
      } catch { self.onChange(); self.reload(); self.show(error) }
    }
    self.picker = picker; updateButtons(); picker.present()
  }
  @objc private func removeSelected() {
    guard !usagesMode, readable, validSource(), let row = selected else { reload(); return }
    do {
      guard validateSourceForMutation(row.attachment.source) else { throw staleSource() }
      _ = try AttachmentStore(root: root).remove(source: row.attachment.source, target: row.attachment.target)
      onChange(); reload()
    } catch { reload(); show(error) }
  }
  @objc private func openSelected() {
    guard readable, validSource(), let row = selected else { reload(); return }
    if usagesMode {
      guard describeSource(row.attachment.source) != nil, let openSource else { reload(); return }
      close(); openSource(row.attachment.source)
    } else {
      guard case .resolved = resolve(row.attachment.target) else { reload(); return }
      // Pass the original UUID, not a path and not the ID read from a new file
      // at that path. The root performs a fresh uniqueness check before open.
      if openNote(row.attachment.target) { close() }
      else {
        reload()
        status.stringValue = "Не удалось открыть заметку или открытие отменено."
        status.textColor = .systemOrange
      }
    }
  }
  private func staleSource() -> NSError {
    NSError(domain: "SimpleNotes.Attachments", code: 2, userInfo: [NSLocalizedDescriptionKey: "Источник прикрепления изменился. Открой материалы заново."])
  }
  private func show(_ error: Error) {
    status.stringValue = error.localizedDescription; status.toolTip = status.stringValue; status.textColor = .systemOrange
  }
}
