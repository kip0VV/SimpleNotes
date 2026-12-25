import Cocoa
import SwiftUI
import UniformTypeIdentifiers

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
  // A missing value keeps the existing default in both the app and the widget.
  var backgroundOpacity: Double? = nil
  var normalizedBackgroundOpacity: Double? {
    guard let value = backgroundOpacity, value.isFinite else { return nil }
    return min(1, max(0, value))
  }
  var normalizedAppearance: Self {
    var card = self
    card.backgroundOpacity = normalizedBackgroundOpacity
    return card
  }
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

struct DateBoardCountdown {
  let card: DateBoardCard
  let days: Int

  var label: String {
    switch days {
    case 0: return "Сегодня"
    case 1: return "Завтра"
    default:
      let last = days % 10
      let ending = (11...14).contains(days % 100) ? "дней"
        : last == 1 ? "день" : (2...4).contains(last) ? "дня" : "дней"
      return "Через \(days) \(ending)"
    }
  }

  static func upcoming(_ cards: [DateBoardCard], now: Date = Date(),
                       calendar: Calendar = DayPlanCalendar.calendar) -> [Self] {
    let today = calendar.startOfDay(for: now)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return cards.compactMap { card -> Self? in
      guard !card.completed, let date = formatter.date(from: card.day),
            formatter.string(from: date) == card.day,
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day,
            days >= 0 else { return nil }
      return Self(card: card, days: days)
    }.sorted {
      if $0.days != $1.days { return $0.days < $1.days }
      if ($0.card.priority ?? 0) != ($1.card.priority ?? 0) {
        return ($0.card.priority ?? 0) > ($1.card.priority ?? 0)
      }
      return $0.card.id < $1.card.id
    }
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
    return cards.map(\.normalizedAppearance)
  }
  func save(_ input: [DateBoardCard], library: URL) throws {
    let cards = input.map(\.normalizedAppearance)
    let data = try JSONEncoder().encode(cards)
    var boards = defaults.dictionary(forKey: "dateBoards") as? [String: Data] ?? [:]
    boards[key(library)] = data
    defaults.set(boards, forKey: "dateBoards")
    WidgetBoardBridge.publish(cards, library: library)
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

final class DateBoardScrollView: NSScrollView {
  var onViewportChange: (() -> Void)?

  override func reflectScrolledClipView(_ clipView: NSClipView) {
    super.reflectScrolledClipView(clipView)
    onViewportChange?()
  }
}

final class DateBoardCanvas: NSView {
  var onAppearanceChange: (() -> Void)?
  override var isFlipped: Bool { true }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
    onAppearanceChange?()
  }
  override func draw(_ dirtyRect: NSRect) {
    ModernPalette.canvas.setFill(); dirtyRect.fill()
    NSColor(calibratedWhite: ModernPalette.dark ? 0.25 : 0.87, alpha: 1).setFill()
    let zoom = enclosingScrollView?.magnification ?? 1
    let step: CGFloat = 18 * max(1, ceil(8 / max(0.01, zoom) / 18))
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
    let from = convert(previous, from: nil), to = convert(next, from: nil)
    onMove?(NSPoint(x: to.x - from.x, y: to.y - from.y))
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
    wantsLayer = true
    layer?.backgroundColor = ModernPalette.surface.withAlphaComponent(card.normalizedBackgroundOpacity ?? 1).cgColor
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
  func applyStyle() {
    layer?.backgroundColor = ModernPalette.surface.withAlphaComponent(card.normalizedBackgroundOpacity ?? 1).cgColor
    layer?.borderColor = ModernPalette.line.cgColor
    accent.layer?.backgroundColor = (card.completed ? NSColor.systemGray : card.priorityColor).cgColor
    day.textColor = ModernPalette.text
    weekday.textColor = ModernPalette.muted
    body.textColor = card.completed ? ModernPalette.muted : ModernPalette.text
    actions.needsDisplay = true
    noteButton?.needsDisplay = true
  }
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
    let from = convert(start, from: nil), to = convert(event.locationInWindow, from: nil)
    let dx = to.x - from.x, dy = to.y - from.y
    var next = initial
    if resizeEdges.contains(.left) { next.size.width = min(1000, max(150, initial.width - dx)); next.origin.x = max(0, initial.maxX - next.width) }
    if resizeEdges.contains(.right) { next.size.width = min(1000, max(150, initial.width + dx)) }
    if resizeEdges.contains(.top) { next.size.height = min(1000, max(110, initial.height - dy)); next.origin.y = max(0, initial.maxY - next.height) }
    if resizeEdges.contains(.bottom) { next.size.height = min(1000, max(110, initial.height + dy)) }
    frame = next; layoutContent()
  }
  override func mouseUp(with event: NSEvent) { guard start != nil else { return }; start = nil; onGeometry?(frame) }
  @objc private func showActions(_ sender: NSButton) {
    if let menu { ModernDropdown.present(menu: menu, anchor: sender) }
  }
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
  let priority = ModernPopUpButton(frame: .zero, pullsDown: false)
  let note = ModernPopUpButton(frame: .zero, pullsDown: false)
  let opacitySlider = NSSlider()
  let opacityValue = NSTextField(labelWithString: "")
  private var editedOpacity: Double?
  let errorLabel = NSTextField(labelWithString: "")
  let original: DateBoardCard
  var onSave: ((DateBoardCard) throws -> Void)?
  var onClose: (() -> Void)?
  init(card: DateBoardCard, notes: [(String, String)]) {
    original = card
    editedOpacity = card.normalizedBackgroundOpacity
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 274),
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
    date.frame = NSRect(x: 16, y: 233, width: 104, height: 24)
    let calendarButton = ModernButton(image: NSImage(systemSymbolName: "calendar", accessibilityDescription: "Выбрать день в календаре")!, target: self, action: #selector(showMonth(_:)))
    calendarButton.imagePosition = .imageOnly; calendarButton.role = .secondary
    calendarButton.frame = NSRect(x: 119, y: 232, width: 30, height: 28)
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
    priority.frame = NSRect(x: 166, y: 233, width: 158, height: 25)
    priority.isBordered = false; priority.font = .systemFont(ofSize: 12)
    let scroll = NSScrollView(frame: NSRect(x: 16, y: 131, width: 308, height: 91))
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
    link.contentTintColor = .secondaryLabelColor; link.frame = NSRect(x: 18, y: 100, width: 16, height: 16)
    note.frame = NSRect(x: 40, y: 95, width: 284, height: 26)
    note.font = .systemFont(ofSize: 12); note.isBordered = false
    note.cell?.lineBreakMode = .byTruncatingMiddle
    note.addItem(withTitle: "Связать с заметкой…")
    for (path, title) in notes { note.addItem(withTitle: title); note.lastItem?.representedObject = path }
    if let path = card.notePath {
      if let item = note.itemArray.first(where: { $0.representedObject as? String == path }) { note.select(item) }
      else { note.addItem(withTitle: "Не найдена: " + path); note.lastItem?.representedObject = path; note.select(note.lastItem) }
    }
    note.setAccessibilityLabel("Связать с заметкой")
    let opacityLabel = NSTextField(labelWithString: "Непрозрачность фона")
    opacityLabel.font = .systemFont(ofSize: 11)
    opacityLabel.textColor = .labelColor
    opacityLabel.frame = NSRect(x: 16, y: 62, width: 126, height: 18)
    opacitySlider.minValue = 0; opacitySlider.maxValue = 100
    opacitySlider.isContinuous = true
    opacitySlider.controlSize = .small
    opacitySlider.setAccessibilityLabel("Непрозрачность фона")
    opacitySlider.toolTip = "0% — только текст и контур, 100% — плотный фон"
    opacitySlider.target = self; opacitySlider.action = #selector(changeOpacity(_:))
    opacitySlider.frame = NSRect(x: 145, y: 60, width: 106, height: 22)
    opacityValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    opacityValue.textColor = ModernPalette.muted
    opacityValue.alignment = .right
    opacityValue.frame = NSRect(x: 250, y: 62, width: 41, height: 18)
    let resetOpacityButton = ModernButton(
      image: NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)!,
      target: self, action: #selector(resetOpacity))
    resetOpacityButton.imagePosition = .imageOnly
    resetOpacityButton.controlSize = .small
    resetOpacityButton.role = .plain
    resetOpacityButton.toolTip = "Вернуть исходный фон"
    resetOpacityButton.setAccessibilityLabel("Вернуть непрозрачность по умолчанию")
    resetOpacityButton.frame = NSRect(x: 295, y: 57, width: 30, height: 27)
    updateOpacityPresentation()

    errorLabel.font = .systemFont(ofSize: 11); errorLabel.textColor = .systemRed
    errorLabel.frame = NSRect(x: 16, y: 15, width: 126, height: 32)
    errorLabel.maximumNumberOfLines = 2; errorLabel.cell?.wraps = true
    let cancel = ModernButton(title: "Отмена", target: self, action: #selector(cancelEditor))
    cancel.keyEquivalent = "\u{1b}"
    cancel.frame = NSRect(x: 144, y: 13, width: 76, height: 30)
    let save = ModernButton(title: "Сохранить", target: self, action: #selector(saveEditor))
    save.role = .primary; save.keyEquivalent = "\r"
    save.frame = NSRect(x: 226, y: 13, width: 98, height: 30)
    for view in [date, priority, scroll, link, note, opacityLabel, opacitySlider, opacityValue, resetOpacityButton, errorLabel, cancel, save] { content.addSubview(view) }
  }
  required init?(coder: NSCoder) { fatalError() }
  func applyStyle() {
    window?.appearance = nil
    window?.backgroundColor = ModernPalette.surface
    window?.contentView?.layer?.backgroundColor = ModernPalette.surface.cgColor
    text.enclosingScrollView?.backgroundColor = ModernPalette.canvas
    text.backgroundColor = ModernPalette.canvas
    text.textColor = ModernPalette.text
    text.insertionPointColor = ModernPalette.accent
    opacityValue.textColor = ModernPalette.muted
    window?.contentView?.subviews.forEach { $0.needsDisplay = true }
    calendarPopover?.appearance = nil
  }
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
  private func updateOpacityPresentation() {
    let percent = Int(((editedOpacity ?? 1) * 100).rounded())
    opacitySlider.doubleValue = Double(percent)
    opacityValue.stringValue = editedOpacity == nil ? "Авто" : "\(percent)%"
  }

  @objc func changeOpacity(_ sender: NSSlider) {
    editedOpacity = min(1, max(0, sender.doubleValue.rounded() / 100))
    updateOpacityPresentation()
  }

  @objc func resetOpacity() {
    editedOpacity = nil
    updateOpacityPresentation()
  }

  @objc func saveEditor() {
    let value = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { errorLabel.stringValue = "Напиши, что будет в эту дату"; return }
    var card = original
    card.day = DateBoardCard.day(date.dateValue)
    card.text = value
    card.backgroundOpacity = editedOpacity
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
  let scroll = DateBoardScrollView()
  let zoomControls = NSStackView()
  private let planButton = ModernButton(title: "План на день", target: nil, action: nil)
  private let zoomOut = ModernButton(title: "−", target: nil, action: nil)
  private let zoomValue = ModernButton(title: "100%", target: nil, action: nil)
  private let zoomIn = ModernButton(title: "+", target: nil, action: nil)
  private let fitCards = ModernButton(title: "", target: nil, action: nil)
  let status = NSTextField(labelWithString: "")
  let todayLabel = NSTextField(labelWithString: "")
  let countdownItems = NSStackView()
  private var countdownCardID: String?
  let undoDelete = NSButton(title: "Вернуть удалённое", target: nil, action: nil)
  private(set) var cards: [DateBoardCard] = []
  private(set) var library: URL
  private var loaded = false
  private var dayPlan: DayPlanWindowController?
  private var lastDeleted: DateBoardCard?
  private weak var contentHost: NSView?
  private weak var appliedStyleWindow: NSWindow?
  private var appliedStyleKey: String?
  private var applyingStyle = false
  private(set) var editor: DateBoardEditor?
  var didCloseWidgetWindow: (() -> Void)?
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
    contentHost = content
    content.identifier = NSUserInterfaceItemIdentifier("dateBoardContentHost")
    content.wantsLayer = true; content.layer?.backgroundColor = ModernPalette.surface.cgColor
    let add = ModernButton(title: "+ Дата", target: self, action: #selector(addCard))
    add.role = .primary; add.keyEquivalent = "n"
    add.setAccessibilityLabel("Добавить дату")
    let arrange = ModernButton(title: "Упорядочить", target: self, action: #selector(arrangeCards))
    arrange.role = .plain; arrange.toolTip = "Разложить карточки по датам под ширину окна"
    planButton.target = self; planButton.action = #selector(showDayPlan)
    planButton.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: nil)
    planButton.imagePosition = .imageLeading; planButton.role = .secondary
    for button in [add, arrange, planButton] { button.font = .systemFont(ofSize: 12) }
    let toolbar = NSStackView(views: [add, arrange, planButton, NSView()])
    toolbar.spacing = 6
    todayLabel.font = .systemFont(ofSize: 11, weight: .semibold)
    todayLabel.textColor = .secondaryLabelColor
    todayLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    countdownItems.orientation = .horizontal
    countdownItems.alignment = .centerY
    countdownItems.spacing = 4
    let hotbar = NSStackView(views: [todayLabel, countdownItems, NSView()])
    hotbar.alignment = .centerY
    hotbar.spacing = 8
    hotbar.heightAnchor.constraint(equalToConstant: 28).isActive = true
    undoDelete.target = self; undoDelete.action = #selector(restoreDeleted); undoDelete.isBordered = false
    undoDelete.font = .systemFont(ofSize: 11); undoDelete.isHidden = true
    status.font = .systemFont(ofSize: 10); status.textColor = .secondaryLabelColor
    status.lineBreakMode = .byTruncatingTail
    status.cell?.usesSingleLineMode = true
    status.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    status.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    configureZoomControls()
    let footer = NSStackView(views: [status, undoDelete, zoomControls])
    footer.alignment = .centerY
    footer.spacing = 5
    scroll.documentView = canvas; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
    scroll.drawsBackground = true; scroll.backgroundColor = ModernPalette.canvas
    scroll.minMagnification = 0.02; scroll.maxMagnification = 3; scroll.allowsMagnification = true
    scroll.onViewportChange = { [weak self] in self?.updateZoomControls() }
    for view in [toolbar, hotbar, scroll, footer] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
    NSLayoutConstraint.activate([
      toolbar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      toolbar.heightAnchor.constraint(equalToConstant: 30),
      hotbar.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 3),
      hotbar.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
      hotbar.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: hotbar.bottomAnchor, constant: 7),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
      footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
      footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
      footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
    ])
    for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
      NotificationCenter.default.addObserver(self, selector: #selector(dateContextChanged(_:)), name: name, object: nil)
    }
    canvas.onAppearanceChange = { [weak self] in self?.applyStyle() }
    panel.center(); panel.setFrameAutosaveName("SimpleNotes.DateBoard")
    applyStyle()
    reloadLibrary()
  }
  required init?(coder: NSCoder) { fatalError() }
  /// Repaint the same hosted/independent view, including extant cards. Theme
  /// changes never reload stores, move a card, or disturb a gesture/draft.
  func applyStyle() {
    let key = "\(ModernPalette.dark)|\(app.defaults.string(forKey: "appearance") ?? "system")|\(ModernPalette.reduceTransparency)"
    let actualWindow = contentHost?.window
    guard !applyingStyle, appliedStyleKey != key || appliedStyleWindow !== actualWindow else { return }
    applyingStyle = true
    defer { applyingStyle = false }
    appliedStyleKey = key
    appliedStyleWindow = actualWindow
    window?.appearance = nil
    window?.backgroundColor = ModernPalette.surface
    contentHost?.appearance = nil
    contentHost?.layer?.backgroundColor = ModernPalette.surface.cgColor
    scroll.backgroundColor = ModernPalette.canvas
    canvas.needsDisplay = true
    for view in canvas.subviews {
      (view as? DateBoardCardView)?.applyStyle()
      view.needsDisplay = true
    }
    updateZoomControls()
    func invalidate(_ view: NSView) {
      view.needsDisplay = true
      view.subviews.forEach(invalidate)
    }
    if let contentHost { invalidate(contentHost) }
    editor?.applyStyle()
    dayPlan?.applyStyle()
  }
  func reloadLibrary() {
    guard editor == nil else { return }
    if library.standardizedFileURL != app.root.standardizedFileURL {
      lastDeleted = nil
    }
    library = app.root
    try? DateDayPlanStore(defaults: app.defaults).publish(library)
    dayPlan?.model.reload()
    do {
      cards = try store.load(library); loaded = true
      if let deleted = lastDeleted, cards.contains(where: { $0.id == deleted.id }) {
        lastDeleted = nil
      }
      undoDelete.isHidden = lastDeleted == nil
      render()
      WidgetBoardBridge.publish(cards, library: library)
    } catch {
      // Preserve same-library undo on a failed read, but don't offer it until loaded.
      undoDelete.isHidden = true
      loaded = false; cards = []; render(); status.stringValue = error.localizedDescription
    }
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
    cards = updated.map(\.normalizedAppearance); render()
  }
  func render() {
    refreshCountdown()
    canvas.subviews.forEach { $0.removeFromSuperview() }
    if cards.isEmpty {
      let message = NSTextField(wrappingLabelWithString: "Пока нет дат. Нажми «+ Дата», чтобы создать карточку.")
      message.font = .systemFont(ofSize: 14); message.textColor = .secondaryLabelColor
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
    let count = cards.count, lastTwo = count % 100
    let noun = (11...14).contains(lastTwo) ? "записей" :
      (count % 10 == 1 ? "запись" : (2...4).contains(count % 10) ? "записи" : "записей")
    status.stringValue = "\(count) \(noun) · " + library.lastPathComponent + " · сохранено локально"
    status.toolTip = "Перемещай карточки за дату."
    updateZoomControls()
  }
  private func configureZoomControls() {
    zoomControls.spacing = 1
    zoomControls.alignment = .centerY
    zoomControls.edgeInsets = NSEdgeInsets(top: 2, left: 3, bottom: 2, right: 3)
    zoomControls.wantsLayer = true
    zoomControls.layer?.borderWidth = 0.5
    zoomControls.layer?.cornerRadius = 8
    fitCards.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
    fitCards.imagePosition = .imageOnly
    let controls: [(ModernButton, String, Selector, CGFloat)] = [
      (fitCards, "Показать все карточки", #selector(fitAllCards), 27),
      (zoomOut, "Уменьшить масштаб", #selector(decreaseZoom), 24),
      (zoomValue, "Сбросить масштаб", #selector(resetZoom), 48),
      (zoomIn, "Увеличить масштаб", #selector(increaseZoom), 24),
    ]
    for (button, label, action, width) in controls {
      button.role = .muted
      button.controlSize = .small
      button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
      button.setAccessibilityLabel(label)
      button.target = self; button.action = action
      zoomControls.addArrangedSubview(button)
      button.widthAnchor.constraint(equalToConstant: width).isActive = true
      button.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }
    fitCards.toolTip = "Показать все карточки"
    zoomControls.setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  private func updateZoomControls() {
    zoomControls.layer?.backgroundColor = ModernPalette.surface.cgColor
    zoomControls.layer?.borderColor = ModernPalette.line.withAlphaComponent(0.7).cgColor
    let zoom = scroll.magnification
    let title = "\(Int((zoom * 100).rounded()))%"
    if zoomValue.title != title { zoomValue.title = title }
    zoomValue.setAccessibilityLabel("Масштаб \(title). Сбросить масштаб")
    fitCards.isEnabled = !cards.isEmpty
    zoomOut.isEnabled = zoom > scroll.minMagnification + 0.001
    zoomIn.isEnabled = zoom < scroll.maxMagnification - 0.001
  }

  @objc func decreaseZoom() { changeZoom(to: scroll.magnification / 1.2) }
  @objc func increaseZoom() { changeZoom(to: scroll.magnification * 1.2) }
  @objc func resetZoom() { changeZoom(to: 1) }

  private func changeZoom(to requested: CGFloat, around pivot: NSPoint? = nil) {
    let visible = scroll.documentVisibleRect
    let scale = min(scroll.maxMagnification, max(scroll.minMagnification, requested))
    scroll.setMagnification(scale, centeredAt: pivot ?? NSPoint(x: visible.midX, y: visible.midY))
    canvas.needsDisplay = true
    updateZoomControls()
  }

  @objc func fitAllCards() {
    let frames = canvas.subviews.compactMap { ($0 as? DateBoardCardView)?.frame }
    guard let first = frames.first else { return }
    let area = frames.dropFirst().reduce(first) { $0.union($1) }
    let visible = scroll.documentVisibleRect
    let width = visible.width * scroll.magnification, height = visible.height * scroll.magnification
    guard width > 1, height > 1 else { return }
    let scale = min(1, max(1, width - 32) / area.width, max(1, height - 32) / area.height)
    let center = NSPoint(x: area.midX, y: area.midY)
    changeZoom(to: scale, around: center)
    centerViewport(on: center)
  }

  private func centerViewport(on point: NSPoint) {
    let visible = scroll.documentVisibleRect
    let destination = NSPoint(x: max(0, point.x - visible.width / 2),
                              y: max(0, point.y - visible.height / 2))
    scroll.contentView.scroll(to: destination)
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  @objc private func dateContextChanged(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in self?.refreshCountdown() }
  }

  private func refreshCountdown() {
    let now = Date()
    todayLabel.stringValue = DayPlanCalendar.label(now, template: "EEEE d MMMM")
    todayLabel.setAccessibilityLabel("Текущая дата: " + todayLabel.stringValue)
    countdownItems.arrangedSubviews.forEach {
      countdownItems.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    let upcoming = DateBoardCountdown.upcoming(cards, now: now).first
    countdownCardID = upcoming?.card.id
    if let entry = upcoming {
      let fullTitle = entry.card.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      let shortTitle = fullTitle.count > 14 ? String(fullTitle.prefix(13)) + "…" : fullTitle
      let button = ModernButton(title: entry.label + " · " + shortTitle, target: self, action: #selector(revealCountdownCard(_:)))
      button.role = .secondary
      button.controlSize = .small
      button.font = .systemFont(ofSize: 11, weight: .semibold)
      button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      button.toolTip = entry.label + ": " + fullTitle
      button.setAccessibilityLabel(button.toolTip)
      countdownItems.addArrangedSubview(button)
    }
  }

  @objc func revealCountdownCard(_ sender: NSButton) {
    guard let id = countdownCardID, let index = cards.firstIndex(where: { $0.id == id }),
          canvas.subviews.indices.contains(index) else { return }
    let card = canvas.subviews[index]
    centerViewport(on: NSPoint(x: card.frame.midX, y: card.frame.midY))
  }

  private func resizeCanvas(extra: NSRect = .zero) {
    let width = max(scroll.contentSize.width, (canvas.subviews.map { $0.frame.maxX }.max() ?? 0) + 20, extra.maxX + 20)
    let height = max(scroll.contentSize.height, (canvas.subviews.map { $0.frame.maxY }.max() ?? 0) + 20, extra.maxY + 20)
    canvas.setFrameSize(NSSize(width: width, height: height))
  }
  private func performSave(_ updated: [DateBoardCard]) {
    do { try persist(updated) } catch { status.stringValue = error.localizedDescription }
  }
  @objc func showDayPlan() { app.showDayPlan() }
  func sharedDayPlanController() -> DayPlanWindowController {
    if let dayPlan { return dayPlan }
    let controller = DayPlanWindowController(app: app)
    dayPlan = controller
    return controller
  }
  func presentDayPlan(day: String?) {
    let controller = sharedDayPlanController()
    guard controller.restoreStandalone() else { return }
    controller.model.reload()
    if let day, let date = DayPlanCalendar.date(for: day) { controller.model.date = date }
    controller.applyStyle()
    controller.model.windowVisible = true
    controller.showWindow(nil)
    controller.window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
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
    (scroll.window ?? window).beginSheet(controller.window!)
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
      if x > 18 && x + width > Double(scroll.documentVisibleRect.width) - 18 { x = 18; y += rowHeight + 18; rowHeight = 0 }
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
    if app.currentURL == url { app.floatingWorkspace?.recordActiveNote() }
  }
  func windowWillClose(_ notification: Notification) {
    let finish = didCloseWidgetWindow
    didCloseWidgetWindow = nil
    finish?()
  }
  func windowDidResize(_ notification: Notification) { refreshHostedLayout() }
  /// The standard workspace already exposes Today in its main navigation.
  /// A separately presented board must retain its own link to the day plan.
  func setHostedInWorkspace(_ hosted: Bool) { planButton.isHidden = hosted; applyStyle() }
  func refreshHostedLayout() {
    scroll.superview?.layoutSubtreeIfNeeded()
    scroll.tile()
    resizeCanvas()
    restoreVisibleCardIfNeeded()
  }

  func restoreVisibleCardIfNeeded() {
    let visible = scroll.documentVisibleRect
    guard visible.width > 1, visible.height > 1, !cards.isEmpty else { return }
    let views = canvas.subviews.compactMap { $0 as? DateBoardCardView }
    // A smaller viewport can strand the scroll position between distant cards.
    // Recover the viewport without changing any of the saved card positions.
    guard !views.contains(where: { $0.frame.intersects(visible) }),
      let nearest = views.min(by: { lhs, rhs in
        hypot(lhs.frame.midX - visible.midX, lhs.frame.midY - visible.midY)
          < hypot(rhs.frame.midX - visible.midX, rhs.frame.midY - visible.midY)
      }) else { return }
    centerViewport(on: NSPoint(x: nearest.frame.midX, y: nearest.frame.midY))
  }
  func windowDidBecomeKey(_ notification: Notification) {
    guard editor == nil else { return }
    reloadLibrary()
    refreshHostedLayout()
  }
}

extension NotesApp {
  @objc func showDayPlan() { showDayPlan(day: nil) }
  func showDayPlan(day: String?) {
    if floatingWorkspace?.showStandardPlanning(.today, day: day) == true { return }
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    dateBoardController?.presentDayPlan(day: day)
  }
  func showDateBoardFromWidget() {
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    guard let controller = dateBoardController, let board = controller.window else { return }
    controller.reloadLibrary()
    defer { controller.refreshHostedLayout() }
    if floatingWorkspace?.presentWidgetBoard(controller) == true { return }
    if board.isMiniaturized { board.deminiaturize(nil) }
    controller.showWindow(nil)
    board.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc func showDateBoard() {
    if floatingWorkspace?.showStandardPlanning(.board) == true { return }
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    dateBoardController?.reloadLibrary()
    defer { dateBoardController?.refreshHostedLayout() }
    if floatingWorkspace?.presentEmbedded("board") == true { return }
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

enum DayPlanTextColor: String, Codable, CaseIterable {
  case purple, blue, green, amber, red

  var title: String {
    switch self {
    case .purple: return "Фиолетовый"
    case .blue: return "Голубой"
    case .green: return "Зелёный"
    case .amber: return "Янтарный"
    case .red: return "Красный"
    }
  }

  // sRGB text shades for the light and dark surfaces, in that order.
  var swatches: [UInt32] {
    switch self {
    case .purple: return [0x613BA7, 0xCAB5FF]
    case .blue: return [0x145D9D, 0x8DCAFF]
    case .green: return [0x286747, 0x9BDAB5]
    case .amber: return [0x815313, 0xF1C175]
    case .red: return [0x992A45, 0xFF9EB2]
    }
  }

  func color(in scheme: ColorScheme) -> Color {
    let rgb = swatches[scheme == .dark ? 1 : 0]
    return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: 1)
  }
}

struct DayPlanTask: Codable, Equatable, Identifiable, DayPlanCarryItem {
  var id = UUID()
  var day: String
  var text: String
  var time = ""
  var completed = false
  var appliedWidgetCompletion: UUID? = nil
  var appliedWidgetCarryDay: String? = nil
  var manuallyOrdered: Bool? = nil
  var fontSize: Double = 15
  var textColor: DayPlanTextColor? = nil

  var isValid: Bool {
    let parts = time.split(separator: ":", omittingEmptySubsequences: false)
    let validTime = time.isEmpty || (time.utf8.count == 5 && parts.count == 2 &&
      parts.allSatisfy { $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } } &&
      (0...23).contains(Int(parts[0]) ?? -1) && (0...59).contains(Int(parts[1]) ?? -1))
    return day.utf8.count == 10 && validTime && (12...24).contains(fontSize) &&
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  static func normalizedTime(_ input: String) -> String? {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "" }
    guard trimmed.range(of: #"^[0-9]{1,2}:[0-9]{2}$"#, options: .regularExpression) != nil else { return nil }
    let clock = trimmed.split(separator: ":")
    guard let hour = Int(clock[0]), let minute = Int(clock[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return String(format: "%02d:%02d", hour, minute)
  }

  static func quickEntry(_ input: String, day: String) -> Self? {
    let line = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else { return nil }
    let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
    if parts.count == 2, let time = normalizedTime(String(parts[0])), !time.isEmpty {
      return Self(day: day, text: String(parts[1]), time: time)
    }
    return Self(day: day, text: line)
  }

  static func ordered(_ tasks: [Self], day: String) -> [Self] {
    let dayTasks = tasks.filter { $0.day == day }
    let timed = dayTasks.enumerated().filter { !$0.element.time.isEmpty }.sorted { lhs, rhs in
      lhs.element.time == rhs.element.time ? lhs.offset < rhs.offset : lhs.element.time < rhs.element.time
    }.map(\.element)
    guard dayTasks.contains(where: { $0.manuallyOrdered == true }) else {
      return timed + dayTasks.filter { $0.time.isEmpty }
    }
    // Date and time edits must keep the timed subsequence chronological without
    // sending undated-time entries back to the bottom after a manual placement.
    var orderedTimes = timed.makeIterator()
    return dayTasks.map { $0.time.isEmpty ? $0 : orderedTimes.next() ?? $0 }
  }
}

/// One local plan per library and civil date. No Markdown files or calendar events are modified.
struct DateDayPlanStore {
  let defaults: UserDefaults
  private let storageKey = "simpleNotesDayPlans"
  private let localCarryKey = "simpleNotesLocalDayPlanCarry"
  private let readCompletions: (URL) -> [UUID: WidgetBoardBridge.DayCompletion]
  private let readCarryDecisions: (URL) -> [DayPlanCarryDecision]
  private let recordSharedCarry: (DayPlanCarryDecision, URL) throws -> Bool

  init(defaults: UserDefaults, readCompletions: @escaping (URL) -> [UUID: WidgetBoardBridge.DayCompletion] =
    WidgetBoardBridge.dayPlanCompletions(library:),
    readCarryDecisions: @escaping (URL) -> [DayPlanCarryDecision] = WidgetBoardBridge.dayPlanCarryDecisions(library:),
    recordSharedCarry: @escaping (DayPlanCarryDecision, URL) throws -> Bool = WidgetBoardBridge.recordDayPlanCarryDecision(_:library:)) {
    self.defaults = defaults
    self.readCompletions = readCompletions
    self.readCarryDecisions = readCarryDecisions
    self.recordSharedCarry = recordSharedCarry
  }

  private func key(_ library: URL) -> String { DateBoardStore(defaults: defaults).key(library) }

  private func read(_ library: URL) throws -> [DayPlanTask] {
    guard let entry = defaults.dictionary(forKey: storageKey)?[key(library)] else { return [] }
    guard let data = entry as? Data else {
      throw NoteCalendarError.message("Не удалось прочитать план. Сохранённые данные не изменены.")
    }
    let tasks = try JSONDecoder().decode([DayPlanTask].self, from: data)
    guard tasks.allSatisfy(\.isValid), Set(tasks.map(\.id)).count == tasks.count else {
      throw NoteCalendarError.message("Не удалось прочитать план. Сохранённые данные не изменены.")
    }
    return tasks
  }

  private func write(_ tasks: [DayPlanTask], library: URL) throws {
    var plans = defaults.dictionary(forKey: storageKey) ?? [:]
    plans[key(library)] = try JSONEncoder().encode(tasks)
    defaults.set(plans, forKey: storageKey)
  }

  private func localCarry(_ library: URL) throws -> [DayPlanCarryDecision] {
    guard let entry = defaults.dictionary(forKey: localCarryKey)?[key(library)] else { return [] }
    guard let data = entry as? Data else {
      throw NoteCalendarError.message("Не удалось прочитать решения о переносе. Сохранённые данные не изменены.")
    }
    let decisions = try JSONDecoder().decode([DayPlanCarryDecision].self, from: data)
    guard Set(decisions.map(\.toDay)).count == decisions.count,
      decisions.allSatisfy({ $0.fromDay < $0.toDay }) else {
      throw NoteCalendarError.message("Не удалось прочитать решения о переносе. Сохранённые данные не изменены.")
    }
    return decisions
  }

  /// The app and widget use the same immutable decision when widget publishing is
  /// enabled. Otherwise local decisions remain per-library and are reconciled
  /// into the shared journal the next time it becomes available.
  func carryDecisions(_ library: URL) throws -> [DayPlanCarryDecision] {
    let local = try localCarry(library)
    let initialShared = readCarryDecisions(library)
    let existingDays = Set(initialShared.map(\.toDay))
    for decision in local where !existingDays.contains(decision.toDay) {
      // A failure to synchronize must never make the existing local plan unusable.
      // False means publishing is unavailable; avoid retrying every old day.
      if (try? recordSharedCarry(decision, library)) != true { break }
    }
    var byDay = Dictionary(uniqueKeysWithValues: local.map { ($0.toDay, $0) })
    for decision in readCarryDecisions(library) { byDay[decision.toDay] = decision }
    return byDay.values.sorted { $0.toDay < $1.toDay }
  }

  @discardableResult
  func decideCarry(_ accept: Bool, library: URL, now: Date = Date()) throws -> [DayPlanTask] {
    let tasks = try load(library)
    guard let days = DayPlanCarry.days(at: now),
      !(try carryDecisions(library)).contains(where: { $0.toDay == days.today }) else { return tasks }
    let ids = DayPlanCarry.pendingIDs(tasks, yesterday: days.yesterday)
    guard !ids.isEmpty else { return tasks }
    let decision = DayPlanCarryDecision(id: UUID(), fromDay: days.yesterday, toDay: days.today,
      taskIDs: accept ? ids : [])
    if try !recordSharedCarry(decision, library) {
      var journal = try localCarry(library)
      guard !journal.contains(where: { $0.toDay == days.today }) else { return try load(library) }
      journal.append(decision)
      var entries = defaults.dictionary(forKey: localCarryKey) ?? [:]
      entries[key(library)] = try JSONEncoder().encode(journal)
      defaults.set(entries, forKey: localCarryKey)
    }
    // A widget may have won the race. Read the persisted answer, never assume
    // this candidate was written; load applies completions before any move.
    return try load(library)
  }

  /// Home's preview reads the effective plan without reconciling journals,
  /// writing preferences or publishing WidgetKit timelines. The editor's
  /// existing load/save routes remain the only writers.
  func previewTasks(_ library: URL) throws -> [DayPlanTask] {
    let saved = try read(library)
    var decisions = Dictionary(uniqueKeysWithValues: try localCarry(library).map { ($0.toDay, $0) })
    for decision in readCarryDecisions(library) { decisions[decision.toDay] = decision }
    let completions = readCompletions(library)
    let completed = saved.map { task -> DayPlanTask in
      guard let override = completions[task.id], override.generation != task.appliedWidgetCompletion else { return task }
      var updated = task
      updated.completed = override.completed
      updated.appliedWidgetCompletion = override.generation
      return updated
    }
    return DayPlanCarry.applied(decisions.values.sorted { $0.toDay < $1.toDay }, to: completed)
  }

  func load(_ library: URL) throws -> [DayPlanTask] {
    let saved = try read(library)
    let decisions = try carryDecisions(library)
    guard !saved.isEmpty else { return [] }
    let completions = readCompletions(library)
    let completed = saved.map { task -> DayPlanTask in
      guard let override = completions[task.id], override.generation != task.appliedWidgetCompletion else { return task }
      var updated = task
      updated.completed = override.completed
      updated.appliedWidgetCompletion = override.generation
      return updated
    }
    let merged = DayPlanCarry.applied(decisions, to: completed)
    if merged != saved {
      try write(merged, library: library)
      publishTasks(merged, library: library)
    }
    return merged
  }

  @discardableResult
  func save(_ tasks: [DayPlanTask], library: URL, appCompletion: UUID? = nil) throws -> [DayPlanTask] {
    guard tasks.allSatisfy(\.isValid), Set(tasks.map(\.id)).count == tasks.count else {
      throw NoteCalendarError.message("Проверь текст, время и размер шрифта.")
    }
    let saved = Dictionary(uniqueKeysWithValues: try load(library).map { ($0.id, $0) })
    let merged = tasks.map { task -> DayPlanTask in
      var updated = task
      if let previous = saved[task.id] {
        updated.appliedWidgetCompletion = previous.appliedWidgetCompletion
        if task.appliedWidgetCarryDay != previous.appliedWidgetCarryDay {
          updated.day = previous.day // Preserve a widget move over an edit opened before it.
          updated.appliedWidgetCarryDay = previous.appliedWidgetCarryDay
        }
        if task.id != appCompletion { updated.completed = previous.completed }
      }
      return updated
    }
    try write(merged, library: library)
    publishTasks(merged, library: library)
    return merged
  }

  func publish(_ library: URL) throws { publishTasks(try load(library), library: library) }

  private func publishTasks(_ tasks: [DayPlanTask], library: URL) {
    let ordered = Dictionary(grouping: tasks, by: \.day)
    let snapshot = ordered.keys.sorted().flatMap { DayPlanTask.ordered(ordered[$0] ?? [], day: $0) }
    WidgetBoardBridge.publishDayPlan(snapshot.map {
      var item = WidgetBoardBridge.DayTask(id: $0.id, day: $0.day, text: $0.text, time: $0.time,
        completed: $0.completed, priority: nil, fontSize: $0.fontSize)
      item.appliedWidgetCompletion = $0.appliedWidgetCompletion
      item.appliedWidgetCarryDay = $0.appliedWidgetCarryDay
      item.manuallyOrdered = $0.manuallyOrdered
      item.textSwatches = $0.textColor?.swatches
      return item
    }, library: library)
  }
}

final class DayPlanModel: ObservableObject {
  @Published var date = Date()
  @Published var error: String?
  @Published private(set) var ready = false
  @Published private(set) var tasks: [DayPlanTask] = []
  @Published private(set) var removed: DayPlanTask?
  @Published private(set) var pendingCarryCount = 0
  var windowVisible = false
  private let store: DateDayPlanStore
  private var library: URL
  private let currentLibrary: () -> URL

  init(store: DateDayPlanStore, library: URL, currentLibrary: @escaping () -> URL) {
    self.store = store
    self.library = library
    self.currentLibrary = currentLibrary
    reload()
  }

  var day: String { DateBoardCard.day(date) }
  var dayTasks: [DayPlanTask] { DayPlanTask.ordered(tasks, day: day) }

  func reload() {
    let updated = currentLibrary()
    if updated != library { removed = nil }
    library = updated
    do {
      tasks = try store.load(library); ready = true; error = nil
      try updateCarryOffer()
    } catch { tasks = []; ready = false; pendingCarryCount = 0; self.error = error.localizedDescription }
  }

  func refreshCompletions() {
    if library != currentLibrary() { reload(); return }
    guard ready else { return }
    do {
      let latest = try store.load(library)
      if latest != tasks { tasks = latest }
      try updateCarryOffer()
    } catch { self.error = error.localizedDescription }
  }

  private func updateCarryOffer(now: Date = Date()) throws {
    let count: Int
    if let dates = DayPlanCarry.days(at: now),
       !(try store.carryDecisions(library)).contains(where: { $0.toDay == dates.today }) {
      count = DayPlanCarry.pendingIDs(tasks, yesterday: dates.yesterday).count
    } else { count = 0 }
    if pendingCarryCount != count { pendingCarryCount = count }
  }

  func decideCarry(_ accept: Bool) {
    guard ready, library == currentLibrary() else { reload(); return }
    do {
      let latest = try store.decideCarry(accept, library: library)
      if latest != tasks { tasks = latest }
      try updateCarryOffer()
      error = nil
    } catch { self.error = error.localizedDescription }
  }

  @discardableResult
  private func persist(_ result: [DayPlanTask], appCompletion: UUID? = nil) -> Bool {
    guard ready else { return false }
    guard library == currentLibrary() else {
      reload()
      error = "Библиотека изменилась. Открой дело заново."
      return false
    }
    do {
      tasks = try store.save(result, library: library, appCompletion: appCompletion)
      error = nil
      try? updateCarryOffer()
      return true
    } catch { self.error = error.localizedDescription; return false }
  }

  @discardableResult
  func add(_ task: DayPlanTask) -> Bool {
    guard !tasks.contains(where: { $0.id == task.id }) else { return false }
    return persist(tasks + [task])
  }

  @discardableResult
  func update(_ task: DayPlanTask) -> Bool {
    guard let index = tasks.firstIndex(where: { $0.id == task.id }) else {
      error = "Это дело больше не открыто в текущей библиотеке."
      return false
    }
    var next = tasks
    next[index] = task
    return persist(next)
  }

  /// An untimed item can move around scheduled items, but the latter never become draggable.
  @discardableResult
  func moveUntimed(_ source: UUID, onto destination: UUID) -> Bool {
    let slots = tasks.indices.filter { tasks[$0].day == day }
    var arranged = dayTasks
    guard source != destination,
          let from = arranged.firstIndex(where: { $0.id == source && $0.time.isEmpty }),
          let to = arranged.firstIndex(where: { $0.id == destination }) else { return false }
    let moving = arranged.remove(at: from)
    arranged.insert(moving, at: to)
    var next = tasks
    for (index, var task) in zip(slots, arranged) {
      task.manuallyOrdered = true
      next[index] = task
    }
    return persist(next)
  }

  /// Native checkbox supplies its intended value. Only a successful store
  /// write changes the published task state, so a failed write leaves the
  /// checkmark in its last confirmed position and reports the error.
  @discardableResult
  func setCompleted(_ completed: Bool, id: UUID) -> Bool {
    guard let index = tasks.firstIndex(where: { $0.id == id }) else {
      error = "Это дело больше не открыто в текущей библиотеке."
      return false
    }
    guard ready else { return false }
    if tasks[index].completed == completed { return true }
    var next = tasks
    next[index].completed = completed
    return persist(next, appCompletion: id)
  }

  func toggle(_ task: DayPlanTask) {
    guard let actual = tasks.first(where: { $0.id == task.id }) else { return }
    setCompleted(!actual.completed, id: actual.id)
  }

  func remove(_ task: DayPlanTask) {
    if persist(tasks.filter { $0.id != task.id }) { removed = task }
  }

  func undoRemove() {
    if let removed, add(removed) { self.removed = nil }
  }
}


enum DayPlanCalendar {
  static var calendar: Calendar {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = .autoupdatingCurrent
    value.firstWeekday = 2
    return value
  }

  static func date(for key: String) -> Date? {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    guard let date = formatter.date(from: key), formatter.string(from: date) == key else { return nil }
    return date
  }

  static func label(_ date: Date, template: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.calendar = calendar
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter.string(from: date)
  }

  static func shifted(_ date: Date, by amount: Int, unit: Calendar.Component) -> Date {
    calendar.date(byAdding: unit, value: amount, to: date) ?? date
  }

  static func monthStart(_ date: Date) -> Date {
    calendar.dateInterval(of: .month, for: date)?.start ?? date
  }

  static func grid(for date: Date) -> [Date?] {
    let month = monthStart(date)
    let offset = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
    let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
    return (0..<42).map { index in
      let day = index - offset
      return (0..<count).contains(day) ? shifted(month, by: day, unit: .day) : nil
    }
  }
}

private struct DayPlanDateBar: View {
  @Binding var date: Date
  let taskDays: Set<String>
  let accent: Color
  var compact = false
  @State private var choosing = false
  @State private var month = Date()

  var body: some View {
    let today = DayPlanCalendar.calendar.isDateInToday(date)
    HStack(spacing: compact ? 4 : 8) {
      HStack(spacing: 0) {
        arrow("chevron.left", "Предыдущий день") { step(-1) }
          .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
        Divider().frame(height: 15)
        Button {
          month = DayPlanCalendar.monthStart(date)
          choosing.toggle()
        } label: {
          HStack(spacing: 7) {
            if !compact { Image(systemName: "calendar").foregroundStyle(accent) }
            Text(compact && today ? "Сегодня" : DayPlanCalendar.label(date, template: compact ? "d MMM" : "EEE d MMM")).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
          }
          .padding(.horizontal, compact ? 5 : 10).frame(height: 30)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Выбрать дату")
        .accessibilityValue(DayPlanCalendar.label(date, template: "EEEE d MMMM yyyy"))
        .popover(isPresented: $choosing, arrowEdge: .bottom) { monthGrid }
        Divider().frame(height: 15)
        arrow("chevron.right", "Следующий день") { step(1) }
          .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
      }
      .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
      if !compact || !today {
        Button("Сегодня") { select(Date()) }
          .buttonStyle(.borderless)
          .disabled(today)
          .foregroundStyle(today ? Color.secondary : accent)
          .fixedSize()
      }
    }
    .font(.system(size: 12, weight: .medium))
  }

  private func step(_ delta: Int) { select(DayPlanCalendar.shifted(date, by: delta, unit: .day)) }

  private func select(_ day: Date) {
    date = DayPlanCalendar.calendar.startOfDay(for: day)
    choosing = false
  }

  private func arrow(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 10, weight: .semibold))
        .frame(width: compact ? 24 : 30, height: 30).contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel(label).help(label)
  }

  private var monthGrid: some View {
    let weekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
    let grid = DayPlanCalendar.grid(for: month)
    return VStack(spacing: 9) {
      HStack(spacing: 2) {
        arrow("chevron.left", "Предыдущий месяц") { month = DayPlanCalendar.shifted(month, by: -1, unit: .month) }
        Text(DayPlanCalendar.label(month, template: "LLLL yyyy").capitalized)
          .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
          .accessibilityAddTraits(.isHeader)
        arrow("chevron.right", "Следующий месяц") { month = DayPlanCalendar.shifted(month, by: 1, unit: .month) }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 7), spacing: 4) {
        ForEach(weekdays, id: \.self) { Text($0).font(.caption2.weight(.medium)).foregroundStyle(.secondary) }
        ForEach(grid.indices, id: \.self) { index in
          if let day = grid[index] { dayCell(day) }
          else { Color.clear.frame(width: 30, height: 29).accessibilityHidden(true) }
        }
      }
      Button("Перейти к сегодня") { select(Date()) }.buttonStyle(.borderless).foregroundStyle(accent)
    }
    .padding(12).frame(width: 260)
  }

  private func dayCell(_ day: Date) -> some View {
    let calendar = DayPlanCalendar.calendar
    let selected = calendar.isDate(day, inSameDayAs: date)
    let today = calendar.isDateInToday(day)
    let hasTasks = taskDays.contains(DateBoardCard.day(day))
    return Button { select(day) } label: {
      VStack(spacing: 1) {
        Text(String(calendar.component(.day, from: day))).font(.system(size: 12, weight: selected || today ? .semibold : .regular))
        Circle().fill(selected ? Color(nsColor: ModernPalette.accentForeground) : accent)
          .frame(width: 3, height: 3).opacity(hasTasks ? 1 : 0)
      }
      .frame(width: 30, height: 29)
      .background(selected ? accent : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
      .foregroundStyle(selected ? Color(nsColor: ModernPalette.accentForeground) : Color.primary)
      .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(accent.opacity(today && !selected ? 0.6 : 0), lineWidth: 1) }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(DayPlanCalendar.label(day, template: "EEEE d MMMM yyyy"))
    .accessibilityValue(hasTasks ? "Есть дела" : "")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct DayPlanUpcomingReminder: Identifiable, Equatable {
  let path: String
  let date: Date
  var id: String { path }
}

/// Presentation state only; reminders and tasks retain their own models.
private final class DayPlanWorkspacePresentation: ObservableObject {
  @Published var embedded = false
  @Published var reminders: [DayPlanUpcomingReminder] = []
  var openReminder: ((String) -> Void)?
}

private struct DayPlanView: View {
  @ObservedObject var model: DayPlanModel
  @ObservedObject var presentation: DayPlanWorkspacePresentation
  @FocusState private var entryFocused: Bool
  @State private var draft = ""
  @State private var showsQuickEntry = false
  @State private var editing: DayPlanTask?
  @State private var dragScope = UUID()
  private let completionRefresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
  private var accent: Color { Color(nsColor: ModernPalette.accent) }

  var body: some View {
    let tasks = model.dayTasks
    let done = tasks.filter(\.completed).count
    VStack(alignment: .leading, spacing: presentation.embedded ? 8 : 12) {
      if presentation.embedded {
        HStack(spacing: 4) {
          DayPlanDateBar(date: $model.date, taskDays: Set(model.tasks.map(\.day)), accent: accent, compact: true)
          Spacer(minLength: 0)
          Button {
            if showsQuickEntry && draft.isEmpty {
              showsQuickEntry = false
              entryFocused = false
            } else {
              showsQuickEntry = true
              DispatchQueue.main.async { entryFocused = true }
            }
          } label: {
            Image(systemName: "plus").font(.system(size: 14, weight: .medium))
              .frame(width: 28, height: 30).contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .accessibilityLabel(showsQuickEntry && draft.isEmpty ? "Скрыть ввод дела" : "Новое дело")
        }
      } else {
        VStack(alignment: .leading, spacing: 8) {
          Text("План на день").font(.system(size: 24, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
          DayPlanDateBar(date: $model.date, taskDays: Set(model.tasks.map(\.day)), accent: accent)
        }
      }
      if !presentation.embedded || showsQuickEntry || !draft.isEmpty {
        HStack(spacing: presentation.embedded ? 6 : 10) {
          TextField("Новое дело", text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($entryFocused).onSubmit(addDraft)
            .accessibilityLabel("Новое дело")
          Button(action: addDraft) {
            if presentation.embedded { Image(systemName: "checkmark") }
            else { Label("Добавить", systemImage: "plus") }
          }
          .buttonStyle(.borderedProminent).tint(accent)
          .accessibilityLabel("Добавить дело")
          .disabled(!model.ready || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      if !tasks.isEmpty {
        HStack(spacing: 12) {
          ProgressView(value: Double(done), total: Double(tasks.count))
            .tint(accent).accessibilityLabel("Прогресс на день")
          Text("\(done) из \(tasks.count)")
            .font(.subheadline.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
        }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6) {
          if model.pendingCarryCount > 0 && DayPlanCalendar.calendar.isDateInToday(model.date) {
            VStack(alignment: .leading, spacing: 7) {
              Text("Незавершённые дела за вчера: \(model.pendingCarryCount)")
                .font(.subheadline.weight(.medium))
              HStack(spacing: 12) {
                Button("Перенести на сегодня") { model.decideCarry(true) }
                  .buttonStyle(.bordered).disabled(!model.ready)
                Button("Оставить") { model.decideCarry(false) }
                  .buttonStyle(.plain).foregroundStyle(.secondary).disabled(!model.ready)
              }
            }
            .padding(.bottom, 8)
            Divider()
          }
          if tasks.isEmpty {
            Text("На этот день пока нет дел")
              .font(.subheadline).foregroundStyle(.secondary)
              .padding(.vertical, 12)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
              DayPlanDropRow(task: task, scope: dragScope) { id in
                model.moveUntimed(id, onto: task.id)
              } content: {
                taskRow(task, reorderable: task.time.isEmpty)
              }
              .contextMenu {
                if task.time.isEmpty && index > 0 {
                  Button("Поднять") { model.moveUntimed(task.id, onto: tasks[index - 1].id) }
                }
                if task.time.isEmpty && index + 1 < tasks.count {
                  Button("Опустить") { model.moveUntimed(task.id, onto: tasks[index + 1].id) }
                }
                Button("Удалить", role: .destructive) { model.remove(task) }
              }
            }
          }
          if presentation.embedded && !presentation.reminders.isEmpty {
            Divider().padding(.top, 8)
            Text("Ближайшие напоминания")
              .font(.system(size: 14, weight: .semibold))
              .accessibilityAddTraits(.isHeader)
              .padding(.vertical, 4)
            ForEach(presentation.reminders) { reminder in
                Button { presentation.openReminder?(reminder.path) } label: {
                  HStack(spacing: 8) {
                    Image(systemName: "bell").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                      Text(URL(fileURLWithPath: reminder.path).deletingPathExtension().lastPathComponent)
                        .font(.subheadline).lineLimit(1)
                      Text(DayPlanCalendar.label(reminder.date, template: "d MMM HH:mm"))
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                  }
                  .padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть заметку: \(URL(fileURLWithPath: reminder.path).deletingPathExtension().lastPathComponent)")
                .accessibilityValue(DayPlanCalendar.label(reminder.date, template: "d MMM HH:mm"))
            }
          }
        }
      }
      if let error = model.error {
        Label(error, systemImage: "exclamationmark.circle")
          .font(.caption).foregroundStyle(.red)
          .accessibilityLabel("Ошибка плана: " + error)
          .fixedSize(horizontal: false, vertical: true)
      }
      if model.removed?.day == model.day {
        HStack { Spacer(); Button("Вернуть удалённое") { model.undoRemove() }.buttonStyle(.link) }
      }
    }
    .padding(presentation.embedded ? 10 : 20)
    .frame(minWidth: presentation.embedded ? 0 : 420, minHeight: presentation.embedded ? 0 : 360)
    .sheet(item: $editing) { task in
      DayPlanEditSheet(task: task, failureMessage: { model.error }) { model.update($0) }
    }
    .onAppear { if !presentation.embedded { entryFocused = true } }
    .onReceive(completionRefresh) { _ in if model.windowVisible { model.refreshCompletions() } }
  }

  private func taskRow(_ task: DayPlanTask, reorderable: Bool = false) -> some View {
    let lineHeight = DayPlanTaskLabel.firstLineHeight(for: task.fontSize)
    return HStack(alignment: .top, spacing: 8) {
      Toggle(isOn: Binding(
        get: { model.tasks.first(where: { $0.id == task.id })?.completed ?? task.completed },
        set: { _ = model.setCompleted($0, id: task.id) }
      )) {
        Text(task.text)
      }
      .toggleStyle(.checkbox)
      .labelsHidden()
      .tint(accent)
      .frame(width: 28, height: lineHeight)
      .disabled(!model.ready)
      .accessibilityLabel(task.time.isEmpty ? task.text : "\(task.time): \(task.text)")
      Button { editing = task } label: {
        DayPlanTaskLabel(task: task, compact: presentation.embedded)
          .contentShape(Rectangle())
      }.buttonStyle(.plain)
        .disabled(!model.ready)
        .accessibilityLabel("Изменить дело: " + task.text)
        .accessibilityValue(task.time.isEmpty ? "Без времени" : task.time)
        .accessibilityHint("Изменить текст, время или шрифт")
      if reorderable {
        Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .medium))
          .foregroundStyle(.secondary).frame(width: presentation.embedded ? 20 : 24, height: lineHeight)
          .contentShape(Rectangle()).help("Перетащи, чтобы изменить порядок")
          .accessibilityLabel("Ручка перетаскивания")
          .onDrag {
            NSItemProvider(object: ("simplenotes-day-plan:\(dragScope.uuidString):\(task.id.uuidString)") as NSString)
          }
      } else if !presentation.embedded {
        Color.clear.frame(width: 24, height: lineHeight).accessibilityHidden(true)
      }
    }
    .padding(.horizontal, presentation.embedded ? 0 : 8).padding(.vertical, presentation.embedded ? 3 : 5)
    .background(Color.primary.opacity(presentation.embedded ? 0 : 0.025), in: RoundedRectangle(cornerRadius: 6))
  }

  private func addDraft() {
    guard let task = DayPlanTask.quickEntry(draft, day: model.day) else { return }
    if model.add(task) { draft = ""; entryFocused = true }
  }
}

struct DayPlanTaskLabel: View {
  let task: DayPlanTask
  var compact = false
  @Environment(\.colorScheme) private var colorScheme

  private static func textHeight(_ size: CGFloat) -> CGFloat {
    let font = NSFont.systemFont(ofSize: size)
    return ceil(font.ascender - font.descender + font.leading)
  }

  static func firstLineHeight(for size: CGFloat) -> CGFloat {
    max(30, textHeight(size) + 2)
  }

  var body: some View {
    let height = Self.firstLineHeight(for: task.fontSize)
    let inset = (height - Self.textHeight(task.fontSize)) / 2
    return HStack(alignment: .top, spacing: 9) {
      if !compact || !task.time.isEmpty {
        Group {
          if task.time.isEmpty {
            Image(systemName: "minus").font(.system(size: 11, weight: .medium))
          } else {
            Text(task.time).font(.system(size: 12, weight: .regular, design: .monospaced))
              .fixedSize()
          }
        }
        .frame(width: 45, height: height, alignment: .center)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      }

      Text(task.text).font(.system(size: task.fontSize))
        .strikethrough(task.completed)
        .foregroundStyle(task.textColor?.color(in: colorScheme).opacity(task.completed ? 0.74 : 1)
          ?? (task.completed ? Color.secondary : Color.primary))
        .lineLimit(nil).multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, inset)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .layoutPriority(1)

      if !compact {
        Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(.secondary)
          .frame(width: 24, height: height, alignment: .center)
          .accessibilityHidden(true)
      }
    }
  }
}

private struct DayPlanDropRow<Content: View>: View {
  let task: DayPlanTask
  let scope: UUID
  let move: (UUID) -> Bool
  @ViewBuilder let content: () -> Content
  @State private var targeted = false

  var body: some View {
    content()
      .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(
        Color(nsColor: ModernPalette.accent).opacity(targeted ? 0.65 : 0), lineWidth: 1
      ).allowsHitTesting(false) }
      .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers in
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { item, _ in
          let prefix = "simplenotes-day-plan:\(scope.uuidString):"
          guard let value = item as? String, value.hasPrefix(prefix),
                let id = UUID(uuidString: String(value.dropFirst(prefix.count))), id != task.id else { return }
          DispatchQueue.main.async { _ = move(id) }
        }
        return true
      }
  }
}

private struct DayPlanEditSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var task: DayPlanTask
  @State private var time: String
  @State private var failure: String?
  @Environment(\.colorScheme) private var colorScheme
  private let failureMessage: () -> String?
  private let save: (DayPlanTask) -> Bool
  private var accent: Color { Color(nsColor: ModernPalette.accent) }

  init(task: DayPlanTask, failureMessage: @escaping () -> String?, save: @escaping (DayPlanTask) -> Bool) {
    _task = State(initialValue: task)
    _time = State(initialValue: task.time)
    self.failureMessage = failureMessage
    self.save = save
  }

  var body: some View {
    let sizes = Array(Set([12.0, 15, 18, 21, 24, task.fontSize])).sorted()
    let invalidTime = DayPlanTask.normalizedTime(time) == nil
    VStack(alignment: .leading, spacing: 14) {
      Text("Изменить дело").font(.title3.bold())
      TextField("Что нужно сделать", text: $task.text, axis: .vertical)
        .lineLimit(2...6).textFieldStyle(.roundedBorder)
        .font(.system(size: task.fontSize))
        .foregroundStyle(task.textColor?.color(in: colorScheme) ?? Color.primary)
      HStack(alignment: .top, spacing: 14) {
        VStack(alignment: .leading, spacing: 5) {
          Text("Время · необязательно").font(.caption).foregroundStyle(.secondary)
          TextField("09:30", text: $time).textFieldStyle(.roundedBorder)
            .font(.system(size: 13, design: .monospaced))
            .accessibilityLabel("Время в формате часы:минуты").frame(width: 112)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text("Размер текста").font(.caption).foregroundStyle(.secondary)
          Picker("Размер текста", selection: $task.fontSize) {
            ForEach(sizes, id: \.self) { size in Text("\(Int(size)) пт").tag(size) }
          }.labelsHidden().frame(width: 86)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text("Цвет текста").font(.caption).foregroundStyle(.secondary)
          Picker("Цвет текста", selection: $task.textColor) {
            Text("Обычный").tag(nil as DayPlanTextColor?)
            ForEach(DayPlanTextColor.allCases, id: \.self) { swatch in
              Text(swatch.title).tag(Optional(swatch))
            }
          }.labelsHidden().frame(width: 132)
        }
      }
      if invalidTime {
        Text("Введи время от 00:00 до 23:59 или оставь поле пустым.")
          .font(.caption).foregroundStyle(.red)
      }
      if let failure {
        Label(failure, systemImage: "exclamationmark.circle")
          .font(.caption).foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Сохранить") {
          guard let formatted = DayPlanTask.normalizedTime(time) else { return }
          task.text = task.text.trimmingCharacters(in: .whitespacesAndNewlines)
          task.time = formatted
          if save(task) { dismiss() }
          else { failure = failureMessage() ?? "Не удалось сохранить дело. Повтори попытку." }
        }
        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(accent)
        .disabled(invalidTime || task.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(20).frame(width: 410)
  }
}

final class DayPlanWindowController: NSWindowController, NSWindowDelegate {
  let model: DayPlanModel
  private let presentation: DayPlanWorkspacePresentation
  private let hosting: NSView
  private weak var contentHost: NSView?
  private var hostedPins: [NSLayoutConstraint] = []
  private var hostedActive = false

  init(app: NotesApp) {
    let model = DayPlanModel(store: DateDayPlanStore(defaults: app.defaults), library: app.root) { [unowned app] in app.root }
    self.model = model
    let presentation = DayPlanWorkspacePresentation()
    self.presentation = presentation
    let hosting = NSHostingView(rootView: DayPlanView(model: model, presentation: presentation))
    self.hosting = hosting
    let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 510),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    panel.title = "План на день · SimpleNotes"
    panel.minSize = NSSize(width: 450, height: 390)
    panel.isReleasedWhenClosed = false
    panel.appearance = NSApp.appearance
    panel.contentView = hosting
    super.init(window: panel)
    panel.delegate = self
    panel.center()
    panel.setFrameAutosaveName("SimpleNotes.DayPlan")
  }
  required init?(coder: NSCoder) { fatalError() }
  func applyStyle() {
    window?.appearance = nil
    window?.backgroundColor = ModernPalette.canvas
    hosting.appearance = nil
    hosting.needsDisplay = true
    presentation.objectWillChange.send()
  }
  /// Move the same live SwiftUI host between Today and the independent window:
  /// draft entry, sheet state and observed model are not copied.
  @discardableResult
  func host(in target: NSView) -> Bool {
    guard let window else { return false }
    if contentHost === target && hosting.superview === target { return true }
    guard window.attachedSheet == nil, hosting.window?.attachedSheet == nil else { return false }
    presentation.embedded = true
    window.orderOut(nil)
    if window.contentView === hosting { window.contentView = NSView() }
    NSLayoutConstraint.deactivate(hostedPins)
    hosting.removeFromSuperview()
    hosting.translatesAutoresizingMaskIntoConstraints = false
    target.addSubview(hosting)
    hostedPins = [hosting.leadingAnchor.constraint(equalTo: target.leadingAnchor),
      hosting.trailingAnchor.constraint(equalTo: target.trailingAnchor),
      hosting.topAnchor.constraint(equalTo: target.topAnchor),
      hosting.bottomAnchor.constraint(equalTo: target.bottomAnchor)]
    NSLayoutConstraint.activate(hostedPins)
    contentHost = target
    applyStyle()
    return true
  }

  @discardableResult
  func restoreStandalone() -> Bool {
    guard let window else { return false }
    guard window.contentView !== hosting else { return true }
    guard hosting.window?.attachedSheet == nil else { return false }
    NSLayoutConstraint.deactivate(hostedPins)
    hostedPins.removeAll()
    hosting.removeFromSuperview()
    hosting.translatesAutoresizingMaskIntoConstraints = true
    window.contentView = hosting
    contentHost = nil
    hostedActive = false
    presentation.embedded = false
    presentation.reminders = []
    presentation.openReminder = nil
    return true
  }

  func setHostedActive(_ active: Bool) {
    hostedActive = active && contentHost != nil
    model.windowVisible = hostedActive || window?.isVisible == true
    if hostedActive { model.refreshCompletions() }
  }

  func updateReminders(_ items: [DayPlanUpcomingReminder], open: @escaping (String) -> Void) {
    if items != presentation.reminders { presentation.reminders = items }
    presentation.openReminder = open
  }

  func windowWillClose(_ notification: Notification) { model.windowVisible = hostedActive }
  func windowDidBecomeKey(_ notification: Notification) { model.refreshCompletions() }
}
