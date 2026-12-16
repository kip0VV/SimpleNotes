import Cocoa

/// Day-only dates stay stable across time zone changes. Text and note links are independent.
struct DateBoardCard: Codable, Equatable {
  var id = UUID().uuidString
  var day: String
  var text: String
  var notePath: String?
  var x: Double
  var y: Double
  var completed = false
  var priority: Int? = nil
  static let colors: [NSColor] = [.systemGray, .systemBlue, .systemOrange, .systemRed]
  var priorityColor: NSColor {
    guard let priority, Self.colors.indices.contains(priority), priority > 0 else { return ModernPalette.accent }
    return Self.colors[priority]
  }
  var scale: Double? = nil
  var width: Double? = nil
  var height: Double? = nil
  var fontSize: Double? = nil
  var cardWidth: Double { min(1000, max(150, width ?? 214 * displayScale)) }
  var cardHeight: Double { min(1000, max(110, height ?? 188 * displayScale)) }
  var textSize: Double { min(48, max(10, fontSize ?? 13 * displayScale)) }
  var displayScale: Double { min(2, max(0.65, scale ?? 1)) }

  static func day(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
  }
  var date: Date {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return formatter.date(from: day) ?? Date()
  }
}

/// Separate namespace per canonical library root; does not alter Markdown files or calendar events.
final class DateBoardStore {
  let defaults: UserDefaults
  init(defaults: UserDefaults) { self.defaults = defaults }
  func key(_ library: URL) -> String { library.standardizedFileURL.resolvingSymlinksInPath().path }
  func load(_ library: URL) throws -> [DateBoardCard] {
    guard let data = (defaults.dictionary(forKey: "dateBoards") as? [String: Data])?[key(library)] else { return [] }
    let cards = try JSONDecoder().decode([DateBoardCard].self, from: data)
    guard Set(cards.map(\.id)).count == cards.count,
      cards.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.y >= 0 && ($0.scale?.isFinite ?? true) && ($0.width?.isFinite ?? true) && ($0.height?.isFinite ?? true) && ($0.fontSize?.isFinite ?? true) }) else {
      throw NoteCalendarError.message("Не удалось прочитать расположение карточек. Сохранённые данные не изменены.")
    }
    return cards
  }
  func save(_ cards: [DateBoardCard], library: URL) throws {
    let data = try JSONEncoder().encode(cards)
    var boards = defaults.dictionary(forKey: "dateBoards") as? [String: Data] ?? [:]
    boards[key(library)] = data
    defaults.set(boards, forKey: "dateBoards")
    WidgetBoardBridge.publish(cards)
  }
  func remap(from source: String, to target: String, library: URL) throws {
    var cards = try load(library)
    var changed = false
    for i in cards.indices {
      if let path = cards[i].notePath, path == source || path.hasPrefix(source + "/") {
        cards[i].notePath = target + path.dropFirst(source.count)
        changed = true
      }
    }
    if changed { try save(cards, library: library) }
  }
  static func noteURL(path: String, library: URL) -> URL? {
    guard !path.isEmpty, !path.hasPrefix("/"), !path.components(separatedBy: "/").contains("..") else { return nil }
    let root = library.standardizedFileURL.resolvingSymlinksInPath()
    let url = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
    guard url.path.hasPrefix(root.path + "/"), ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) else { return nil }
    return url
  }
}

final class DateBoardCanvas: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    ModernPalette.canvas.setFill(); dirtyRect.fill()
    NSColor(calibratedWhite: ModernPalette.dark ? 0.25 : 0.87, alpha: 1).setFill()
    let step: CGFloat = 18
    for y in stride(from: floor(dirtyRect.minY / step) * step + 9, to: dirtyRect.maxY, by: step) {
      for x in stride(from: floor(dirtyRect.minX / step) * step + 9, to: dirtyRect.maxX, by: step) {
        NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 1, height: 1)).fill()
      }
    }
  }
}

final class DateBoardDragHandle: NSView {
  override var isFlipped: Bool { true }
  var onMove: ((NSPoint) -> Void)?
  var onFinish: (() -> Void)?
  private var previous: NSPoint?
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  override func mouseDown(with event: NSEvent) { previous = event.locationInWindow; NSCursor.closedHand.push() }
  override func mouseDragged(with event: NSEvent) {
    guard let previous = previous else { return }
    let next = event.locationInWindow
    onMove?(NSPoint(x: next.x - previous.x, y: previous.y - next.y))
    self.previous = next
  }
  override func mouseUp(with event: NSEvent) { previous = nil; NSCursor.pop(); onFinish?() }
}

final class DateBoardCardView: NSView {
  override var isFlipped: Bool { true }
  let card: DateBoardCard
  let handle = DateBoardDragHandle()
  let body = NSTextField(wrappingLabelWithString: "")
  private let day = NSTextField(labelWithString: "")
  private let weekday = NSTextField(labelWithString: "")
  private let actions = ModernButton(image: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
    NSColor.white.setFill()
    for x in [CGFloat(1), 6.5, 12] { NSBezierPath(ovalIn: NSRect(x: x, y: 6.5, width: 3, height: 3)).fill() }
    return true
  }, target: nil, action: nil)
  private let accent = NSView()
  private var noteButton: NSButton?
  var onEdit: (() -> Void)?
  var onPriority: ((Int) -> Void)?
  var onComplete: (() -> Void)?
  var onDelete: (() -> Void)?
  var onOpen: (() -> Void)?
  var onResize: ((Double) -> Void)?
  var onGeometry: ((NSRect) -> Void)?
  var onFont: ((Double) -> Void)?
  private var start: NSPoint?
  private var initial = NSRect.zero
  private var resizeEdges: WorkspaceResizeEdges = []
  init(card: DateBoardCard) {
    self.card = card
    super.init(frame: NSRect(x: card.x, y: card.y, width: card.cardWidth, height: card.cardHeight))
    wantsLayer = true; layer?.backgroundColor = ModernPalette.surface.cgColor
    layer?.borderColor = ModernPalette.line.cgColor; layer?.borderWidth = 1
    layer?.cornerRadius = 12; layer?.masksToBounds = true
    accent.wantsLayer = true
    accent.layer?.backgroundColor = (card.completed ? NSColor.systemGray : card.priorityColor).cgColor
    let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ru_RU"); formatter.dateFormat = "d MMMM"
    day.stringValue = formatter.string(from: card.date)
    day.font = .systemFont(ofSize: 17, weight: .semibold); day.textColor = ModernPalette.text
    formatter.dateFormat = "EEEE · yyyy"; weekday.stringValue = formatter.string(from: card.date)
    weekday.font = .systemFont(ofSize: 10); weekday.textColor = ModernPalette.muted
    body.stringValue = card.text; body.font = .systemFont(ofSize: card.textSize)
    body.textColor = card.completed ? ModernPalette.muted : ModernPalette.text
    body.maximumNumberOfLines = 0; body.lineBreakMode = .byWordWrapping; body.toolTip = card.text
    handle.setAccessibilityLabel("Переместить карточку за дату")
    actions.role = .plain; actions.setButtonType(.momentaryChange)
    actions.setAccessibilityLabel("Действия карточки")
    actions.toolTip = "Действия карточки"; actions.imagePosition = .imageOnly
    actions.font = .systemFont(ofSize: 10); actions.target = self; actions.action = #selector(showActions(_:))
    for view in [accent, day, weekday, body, handle, actions] { addSubview(view) }
    if let path = card.notePath {
      let note = NSButton(title: "↗ " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
        target: self, action: #selector(openNote))
      note.isBordered = false; note.alignment = .left; note.font = .systemFont(ofSize: 11)
      note.lineBreakMode = .byTruncatingTail; note.toolTip = "Открыть заметку: " + path
      noteButton = note; addSubview(note)
    }
    let menu = NSMenu()
    func item(_ title: String, _ action: Selector) { let entry = NSMenuItem(title: title, action: action, keyEquivalent: ""); entry.target = self; menu.addItem(entry) }
    item(card.completed ? "Вернуть в дела" : "Готово", #selector(toggleComplete))
    item("Изменить…", #selector(editCard)); menu.addItem(.separator())
    let priorities = NSMenu()
    menu.addItem(withTitle: "Приоритет", action: nil, keyEquivalent: "").submenu = priorities
    for (index, name) in ["Без приоритета", "Низкий", "Средний", "Высокий"].enumerated() {
      let option = priorities.addItem(withTitle: name, action: #selector(setPriority(_:)), keyEquivalent: "")
      option.tag = index; option.target = self
      option.state = (card.priority ?? 0) == index ? .on : .off
      option.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
        DateBoardCard.colors[index].setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
        return true
      }
    }
    item("Шрифт…", #selector(chooseFont)); menu.addItem(.separator())
    item("Удалить", #selector(deleteCard)); self.menu = menu
    layoutContent()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() { super.layout(); layoutContent() }
  override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); layoutContent(); window?.invalidateCursorRects(for: self) }
  private func layoutContent() {
    let w = bounds.width, h = bounds.height
    accent.frame = NSRect(x: 12, y: 0, width: max(0, w - 24), height: 3)
    day.frame = NSRect(x: 14, y: 12, width: w - 62, height: 24)
    weekday.frame = NSRect(x: 14, y: 36, width: w - 28, height: 16)
    handle.frame = NSRect(x: 8, y: 6, width: w - 16, height: 48)
    actions.frame = NSRect(x: max(8, w - 38), y: 12, width: 28, height: 24)
    let footer: CGFloat = noteButton == nil ? 12 : 38
    body.frame = NSRect(x: 14, y: 61, width: w - 28, height: max(16, h - 61 - footer))
    noteButton?.frame = NSRect(x: 10, y: h - 30, width: w - 20, height: 22)
  }
  private func edges(at p: NSPoint) -> WorkspaceResizeEdges {
    var result: WorkspaceResizeEdges = []
    let corner = (p.x < 14 || p.x > bounds.width - 14) && (p.y < 14 || p.y > bounds.height - 14)
    let inset: CGFloat = corner ? 14 : 7
    if p.x < inset { result.insert(.left) }; if p.x > bounds.width - inset { result.insert(.right) }
    if p.y < inset { result.insert(.top) }; if p.y > bounds.height - inset { result.insert(.bottom) }
    return result
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    guard bounds.contains(local), !isHidden else { return nil }
    if !edges(at: local).isEmpty { return self }
    return super.hitTest(point) ?? self
  }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .arrow)
    for x in [CGFloat(0), bounds.width - 7] { addCursorRect(NSRect(x: x, y: 14, width: 7, height: max(0, bounds.height - 28)), cursor: .resizeLeftRight) }
    for y in [CGFloat(0), bounds.height - 7] { addCursorRect(NSRect(x: 14, y: y, width: max(0, bounds.width - 28), height: 7), cursor: .resizeUpDown) }
    if #available(macOS 15.0, *) {
      for x in [CGFloat(0), bounds.width - 14] { for y in [CGFloat(0), bounds.height - 14] {
        let position: NSCursor.FrameResizePosition = x == 0 ? (y == 0 ? .topLeft : .bottomLeft) : (y == 0 ? .topRight : .bottomRight)
        addCursorRect(NSRect(x: x, y: y, width: 14, height: 14), cursor: .frameResize(position: position, directions: .all))
      } }
    }
  }
  override func mouseDown(with event: NSEvent) {
    resizeEdges = edges(at: convert(event.locationInWindow, from: nil))
    if !resizeEdges.isEmpty { start = event.locationInWindow; initial = frame }
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start = start else { return }
    let dx = event.locationInWindow.x - start.x, dy = start.y - event.locationInWindow.y
    var next = initial
    if resizeEdges.contains(.left) { next.size.width = min(1000, max(150, initial.width - dx)); next.origin.x = max(0, initial.maxX - next.width) }
    if resizeEdges.contains(.right) { next.size.width = min(1000, max(150, initial.width + dx)) }
    if resizeEdges.contains(.top) { next.size.height = min(1000, max(110, initial.height - dy)); next.origin.y = max(0, initial.maxY - next.height) }
    if resizeEdges.contains(.bottom) { next.size.height = min(1000, max(110, initial.height + dy)) }
    frame = next; layoutContent()
  }
  override func mouseUp(with event: NSEvent) { guard start != nil else { return }; start = nil; onGeometry?(frame) }
  @objc private func showActions(_ sender: NSButton) { menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender) }
  @objc private func chooseFont() {
    let alert = NSAlert(); alert.messageText = "Размер текста карточки"; alert.informativeText = "От 10 до 48 пт. Размер карточки не изменится."
    let input = NSTextField(string: String(Int(card.textSize))); input.frame = NSRect(x: 0, y: 0, width: 160, height: 26)
    alert.accessoryView = input; alert.addButton(withTitle: "Применить"); alert.addButton(withTitle: "Отмена")
    guard let window = window else { return }
    alert.beginSheetModal(for: window) { [weak self] response in
      if response == .alertFirstButtonReturn, let value = Double(input.stringValue.replacingOccurrences(of: ",", with: ".")), value.isFinite { self?.onFont?(min(48, max(10, value))) }
    }
  }
  @objc private func setPriority(_ sender: NSMenuItem) { onPriority?(sender.tag) }
  @objc private func editCard() { onEdit?() }
  @objc private func toggleComplete() { onComplete?() }
  @objc private func deleteCard() { onDelete?() }
  @objc private func openNote() { onOpen?() }
}

private final class CardTextView: NSTextView {
  override func didChangeText() {
    super.didChangeText()
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard string.isEmpty else { return }
    ("Что запланировано?" as NSString).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height),
      withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 14), .foregroundColor: ModernPalette.muted])
  }
}

final class DateBoardEditor: NSWindowController {
  let date = NSDatePicker()
  let monthPicker = NSDatePicker()
  private var calendarPopover: NSPopover?
  let text: NSTextView = CardTextView()
  let priority = NSPopUpButton()
  let note = NSPopUpButton()
  let errorLabel = NSTextField(labelWithString: "")
  let original: DateBoardCard
  var onSave: ((DateBoardCard) throws -> Void)?
  var onClose: (() -> Void)?
  init(card: DateBoardCard, notes: [(String, String)]) {
    original = card
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 238),
      styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = "Дата и запись"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.styleMask.insert(.fullSizeContentView)
    panel.appearance = NSApp.appearance
    super.init(window: panel)
    let content = panel.contentView!
    content.wantsLayer = true
    content.layer?.backgroundColor = ModernPalette.surface.cgColor
    date.datePickerStyle = .textField
    date.locale = Locale(identifier: "ru_RU")
    date.datePickerElements = [.yearMonthDay]; date.dateValue = card.date
    date.setAccessibilityLabel("Дата события")
    date.isBordered = false; date.drawsBackground = false
    date.font = .systemFont(ofSize: 14, weight: .semibold)
    date.frame = NSRect(x: 16, y: 197, width: 104, height: 24)
    let calendarButton = ModernButton(image: NSImage(systemSymbolName: "calendar", accessibilityDescription: "Выбрать день в календаре")!, target: self, action: #selector(showMonth(_:)))
    calendarButton.imagePosition = .imageOnly; calendarButton.role = .secondary
    calendarButton.frame = NSRect(x: 119, y: 196, width: 30, height: 28)
    content.addSubview(calendarButton)
    priority.addItems(withTitles: ["Без приоритета", "Низкий", "Средний", "Высокий"])
    priority.setAccessibilityLabel("Приоритет")
    for (index, item) in priority.itemArray.enumerated() {
      item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
        DateBoardCard.colors[index].setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
        return true
      }
    }
    priority.selectItem(at: min(3, max(0, card.priority ?? 0)))
    priority.frame = NSRect(x: 166, y: 197, width: 158, height: 25)
    priority.isBordered = false; priority.font = .systemFont(ofSize: 12)
    let scroll = NSScrollView(frame: NSRect(x: 16, y: 95, width: 308, height: 91))
    scroll.borderType = .noBorder; scroll.hasVerticalScroller = true
    scroll.wantsLayer = true; scroll.layer?.cornerRadius = 10
    scroll.backgroundColor = ModernPalette.canvas
    text.backgroundColor = ModernPalette.canvas; text.textColor = ModernPalette.text
    text.insertionPointColor = ModernPalette.accent
    text.isRichText = false; text.font = .systemFont(ofSize: 14)
    text.textContainerInset = NSSize(width: 8, height: 8)
    text.isVerticallyResizable = true
    text.autoresizingMask = [.width]
    text.frame = scroll.bounds; text.string = card.text
    text.textContainer?.containerSize = NSSize(width: 280, height: CGFloat.greatestFiniteMagnitude)
    text.textContainer?.widthTracksTextView = true
    text.setAccessibilityLabel("Текст события")
    scroll.documentView = text
    let link = NSImageView(image: NSImage(systemSymbolName: "link", accessibilityDescription: nil)!)
    link.contentTintColor = ModernPalette.muted; link.frame = NSRect(x: 18, y: 64, width: 16, height: 16)
    note.frame = NSRect(x: 40, y: 59, width: 284, height: 26)
    note.font = .systemFont(ofSize: 12); note.isBordered = false
    note.cell?.lineBreakMode = .byTruncatingMiddle
    note.addItem(withTitle: "Связать с заметкой…")
    for (path, title) in notes { note.addItem(withTitle: title); note.lastItem?.representedObject = path }
    if let path = card.notePath {
      if let item = note.itemArray.first(where: { $0.representedObject as? String == path }) { note.select(item) }
      else { note.addItem(withTitle: "Не найдена: " + path); note.lastItem?.representedObject = path; note.select(note.lastItem) }
    }
    note.setAccessibilityLabel("Связать с заметкой")
    errorLabel.font = .systemFont(ofSize: 11); errorLabel.textColor = .systemRed
    errorLabel.frame = NSRect(x: 16, y: 15, width: 126, height: 32)
    errorLabel.maximumNumberOfLines = 2; errorLabel.cell?.wraps = true
    let cancel = ModernButton(title: "Отмена", target: self, action: #selector(cancelEditor))
    cancel.keyEquivalent = "\u{1b}"
    cancel.frame = NSRect(x: 144, y: 13, width: 76, height: 30)
    let save = ModernButton(title: "Сохранить", target: self, action: #selector(saveEditor))
    save.role = .primary; save.keyEquivalent = "\r"
    save.frame = NSRect(x: 226, y: 13, width: 98, height: 30)
    for view in [date, priority, scroll, link, note, errorLabel, cancel, save] { content.addSubview(view) }
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func showMonth(_ sender: NSButton) {
    if calendarPopover?.isShown == true { calendarPopover?.close(); return }
    monthPicker.datePickerStyle = .clockAndCalendar
    monthPicker.datePickerElements = [.yearMonthDay]; monthPicker.datePickerMode = .single
    monthPicker.locale = Locale(identifier: "ru_RU"); monthPicker.dateValue = date.dateValue
    monthPicker.target = self; monthPicker.action = #selector(selectDay)
    monthPicker.sizeToFit()
    let controller = NSViewController()
    controller.view = NSView(frame: NSRect(x: 0, y: 0, width: monthPicker.frame.width + 24, height: monthPicker.frame.height + 24))
    monthPicker.setFrameOrigin(NSPoint(x: 12, y: 12)); controller.view.addSubview(monthPicker)
    let popover = NSPopover(); popover.behavior = .transient; popover.animates = false
    popover.contentViewController = controller; popover.contentSize = controller.view.frame.size
    calendarPopover = popover
    popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
  }
  @objc private func selectDay() {
    date.dateValue = monthPicker.dateValue
    calendarPopover?.close()
  }
  @objc func saveEditor() {
    let value = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { errorLabel.stringValue = "Напиши, что будет в эту дату"; return }
    var card = original
    card.day = DateBoardCard.day(date.dateValue)
    card.text = value
    card.priority = priority.indexOfSelectedItem > 0 ? priority.indexOfSelectedItem : nil
    card.notePath = note.selectedItem?.representedObject as? String
    do { try onSave?(card); finish() }
    catch { errorLabel.stringValue = error.localizedDescription }
  }
  @objc func cancelEditor() { finish() }
  private func finish() {
    if let window = window, let parent = window.sheetParent { parent.endSheet(window) }
    window?.orderOut(nil); onClose?()
  }
}

final class DateBoardController: NSWindowController, NSWindowDelegate {
  unowned let app: NotesApp
  let store: DateBoardStore
  let canvas = DateBoardCanvas()
  let scroll = NSScrollView()
  let status = NSTextField(labelWithString: "")
  let undoDelete = NSButton(title: "Вернуть удалённое", target: nil, action: nil)
  private(set) var cards: [DateBoardCard] = []
  private(set) var library: URL
  private var loaded = false
  private var lastDeleted: DateBoardCard?
  private(set) var editor: DateBoardEditor?
  init(app: NotesApp) {
    self.app = app; store = DateBoardStore(defaults: app.defaults); library = app.root
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    panel.title = "Полотно дат · SimpleNotes"
    panel.appearance = NSApp.appearance
    panel.minSize = NSSize(width: 350, height: 300)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.fullScreenAuxiliary]
    panel.titlebarAppearsTransparent = true
    super.init(window: panel)
    panel.delegate = self
    let content = panel.contentView!
    content.wantsLayer = true; content.layer?.backgroundColor = ModernPalette.surface.cgColor
    let add = ModernButton(title: "+ Дата", target: self, action: #selector(addCard))
    add.role = .primary; add.keyEquivalent = "n"
    add.setAccessibilityLabel("Добавить дату")
    let arrange = ModernButton(title: "Упорядочить", target: self, action: #selector(arrangeCards))
    arrange.role = .plain; arrange.toolTip = "Разложить карточки по датам под ширину окна"
    for button in [add, arrange] { button.font = .systemFont(ofSize: 12) }
    let toolbar = NSStackView(views: [add, arrange, NSView()])
    toolbar.spacing = 6
    undoDelete.target = self; undoDelete.action = #selector(restoreDeleted); undoDelete.isBordered = false
    undoDelete.font = .systemFont(ofSize: 11); undoDelete.isHidden = true
    status.font = .systemFont(ofSize: 10); status.textColor = .gray
    status.lineBreakMode = .byTruncatingMiddle
    status.cell?.usesSingleLineMode = true
    status.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    status.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    let footer = NSStackView(views: [NSView(), undoDelete])
    footer.spacing = 5
    scroll.documentView = canvas; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
    scroll.drawsBackground = true; scroll.backgroundColor = ModernPalette.canvas
    for view in [toolbar, scroll, footer, status] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
    NSLayoutConstraint.activate([
      toolbar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      toolbar.heightAnchor.constraint(equalToConstant: 30),
      scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
      footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      footer.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -5),
      status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
    ])
    panel.center(); panel.setFrameAutosaveName("SimpleNotes.DateBoard")
    reloadLibrary()
  }
  required init?(coder: NSCoder) { fatalError() }
  func reloadLibrary() {
    guard editor == nil else { return }
    library = app.root
    lastDeleted = nil; undoDelete.isHidden = true
    do { cards = try store.load(library); loaded = true; render() }
    catch { loaded = false; cards = []; render(); status.stringValue = error.localizedDescription }
  }
  private func ready() -> Bool {
    if library.standardizedFileURL != app.root.standardizedFileURL {
      reloadLibrary()
      return false
    }
    return loaded
  }
  func persist(_ updated: [DateBoardCard]) throws {
    guard ready() else { throw NoteCalendarError.message("Библиотека изменилась. Открой запись заново.") }
    try store.save(updated, library: library)
    cards = updated; render()
  }
  func render() {
    canvas.subviews.forEach { $0.removeFromSuperview() }
    if cards.isEmpty {
      let message = NSTextField(wrappingLabelWithString: "Здесь будут твои даты\n\nНажми «+ Дата», выбери день и напиши, что будет.\nКарточки можно двигать за дату.")
      message.font = .systemFont(ofSize: 14); message.textColor = .gray
      message.frame = NSRect(x: 24, y: 45, width: 260, height: 130); canvas.addSubview(message)
    }
    for card in cards {
      let view = DateBoardCardView(card: card)
      view.onResize = { [weak self] scale in
        guard let self = self else { return }; var updated = self.cards
        guard let i = updated.firstIndex(where: { $0.id == card.id }) else { return }
        updated[i].scale = scale; self.performSave(updated)
      }
      view.onGeometry = { [weak self] rect in
        guard let self = self else { return }; var updated = self.cards
        guard let i = updated.firstIndex(where: { $0.id == card.id }) else { return }
        updated[i].x = rect.minX; updated[i].y = rect.minY
        updated[i].width = rect.width; updated[i].height = rect.height
        updated[i].fontSize = card.textSize
        self.performSave(updated)
      }
      view.onFont = { [weak self] size in
        guard let self = self else { return }; var updated = self.cards
        guard let i = updated.firstIndex(where: { $0.id == card.id }) else { return }
        updated[i].fontSize = size; self.performSave(updated)
      }
      view.onEdit = { [weak self] in self?.edit(card) }
      view.onDelete = { [weak self] in self?.delete(card.id) }
      view.onOpen = { [weak self] in self?.openNote(card) }
      view.onPriority = { [weak self] value in
        guard let self, let i = self.cards.firstIndex(where: { $0.id == card.id }) else { return }
        var updated = self.cards
        updated[i].priority = value == 0 ? nil : value
        self.performSave(updated)
      }
      view.onComplete = { [weak self] in
        guard let self = self else { return }; var updated = self.cards
        guard let i = updated.firstIndex(where: { $0.id == card.id }) else { return }
        updated[i].completed.toggle(); self.performSave(updated)
      }
      view.handle.onMove = { [weak self, weak view] delta in
        guard let self = self, let view = view else { return }
        let origin = NSPoint(x: max(0, view.frame.minX + delta.x), y: max(0, view.frame.minY + delta.y))
        view.setFrameOrigin(origin)
        self.resizeCanvas(extra: view.frame)
      }
      view.handle.onFinish = { [weak self, weak view] in
        guard let self = self, let view = view else { return }; var updated = self.cards
        guard let i = updated.firstIndex(where: { $0.id == card.id }) else { return }
        updated[i].x = view.frame.minX; updated[i].y = view.frame.minY
        self.performSave(updated)
      }
      canvas.addSubview(view)
    }
    resizeCanvas()
    status.stringValue = "\(cards.count) записей · " + library.lastPathComponent + " · сохранено локально"
    status.toolTip = "Перемещай карточки за дату. Если карточки за краем окна, прокрути полотно или нажми «Упорядочить»."
  }
  private func resizeCanvas(extra: NSRect = .zero) {
    let width = max(scroll.contentSize.width, (canvas.subviews.map { $0.frame.maxX }.max() ?? 0) + 20, extra.maxX + 20)
    let height = max(scroll.contentSize.height, (canvas.subviews.map { $0.frame.maxY }.max() ?? 0) + 20, extra.maxY + 20)
    canvas.setFrameSize(NSSize(width: width, height: height))
  }
  private func performSave(_ updated: [DateBoardCard]) {
    do { try persist(updated) } catch { status.stringValue = error.localizedDescription }
  }
  @objc func addCard() {
    guard ready() else { return }
    let y = (cards.map { $0.y + 188 }.max() ?? -2) + 18
    edit(DateBoardCard(day: DateBoardCard.day(Date()), text: "", x: 18, y: y))
  }
  func edit(_ card: DateBoardCard) {
    guard ready(), editor == nil, let window = window else { return }
    let capturedLibrary = library
    var choices: [(String, String)] = []
    func gather(_ nodes: [NoteNode]) {
      for node in nodes {
        if node.isFolder { gather(node.children) }
        else { let path = app.relativePath(node.url); choices.append((path, path)) }
      }
    }
    gather(app.allNotes)
    let controller = DateBoardEditor(card: card, notes: choices.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending })
    controller.onSave = { [weak self] updated in
      guard let self = self, capturedLibrary == self.app.root else { throw NoteCalendarError.message("Библиотека изменилась. Закрой форму и открой её заново.") }
      var cards = self.cards
      if let i = cards.firstIndex(where: { $0.id == updated.id }) { cards[i] = updated } else { cards.append(updated) }
      try self.persist(cards)
      if let view = self.canvas.subviews.first(where: { ($0 as? DateBoardCardView)?.card.id == updated.id }) {
        self.canvas.scrollToVisible(view.frame.insetBy(dx: -10, dy: -10))
      }
    }
    controller.onClose = { [weak self] in
      self?.editor = nil
      if self?.library != self?.app.root { self?.reloadLibrary() }
    }
    editor = controller
    window.beginSheet(controller.window!)
    controller.window?.makeFirstResponder(controller.text)
  }
  func delete(_ id: String) {
    guard ready(), let card = cards.first(where: { $0.id == id }) else { return }
    do {
      try persist(cards.filter { $0.id != id })
      lastDeleted = card; undoDelete.isHidden = false
      status.stringValue = "Карточка удалена. Связанная заметка сохранена."
    } catch { status.stringValue = error.localizedDescription }
  }
  @objc func restoreDeleted() {
    guard ready(), let card = lastDeleted, !cards.contains(where: { $0.id == card.id }) else { return }
    do { try persist(cards + [card]); lastDeleted = nil; undoDelete.isHidden = true }
    catch { status.stringValue = error.localizedDescription }
  }
  @objc func arrangeCards() {
    guard ready() else { return }
    var updated = cards.sorted { $0.day == $1.day ? $0.id < $1.id : $0.day < $1.day }
    var x: Double = 18, y: Double = 18, rowHeight: Double = 0
    for i in updated.indices {
      let width = updated[i].cardWidth, height = updated[i].cardHeight
      if x > 18 && x + width > Double(scroll.contentSize.width) - 18 { x = 18; y += rowHeight + 18; rowHeight = 0 }
      updated[i].x = x; updated[i].y = y
      x += width + 18; rowHeight = max(rowHeight, height)
    }
    performSave(updated)
    scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
  }
  func openNote(_ card: DateBoardCard) {
    guard ready(), let path = card.notePath, let url = DateBoardStore.noteURL(path: path, library: library),
      FileManager.default.fileExists(atPath: url.path) else {
      status.stringValue = "Заметка не найдена. Нажми «Изменить», чтобы выбрать другую."; return
    }
    if app.quickMode { app.expandQuickNote() }
    app.showWindow(); app.openNote(url)
  }
  func windowDidResize(_ notification: Notification) { resizeCanvas() }
  func windowDidBecomeKey(_ notification: Notification) { if editor == nil { reloadLibrary() } }
}

extension NotesApp {
  @objc func showDateBoard() {
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    dateBoardController?.reloadLibrary()
    dateBoardController?.showWindow(nil)
    dateBoardController?.window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc func addCurrentNoteToDateBoard() {
    guard !saveInProgress else { return }
    if dirty || currentURL == nil { guard saveCurrent(preservingExistingFile: true) else { return } }
    guard let url = currentURL else { return }
    let path = relativePath(url)
    let text = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    showDateBoard()
    dateBoardController?.edit(DateBoardCard(day: DateBoardCard.day(Date()), text: text.isEmpty ? url.deletingPathExtension().lastPathComponent : text,
      notePath: path, x: 18, y: (dateBoardController?.cards.map { $0.y + 188 }.max() ?? -2) + 18))
  }
}
