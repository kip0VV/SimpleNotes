import Cocoa
import SwiftUI
import UniformTypeIdentifiers
import Darwin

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

/// One portable, versioned transaction document for a real library. Missing
/// sections are legacy-compatible; an explicit write completes migration of
/// all three sections. Reads neither create files nor change old preferences.
private struct PortablePlanningDocument: Codable {
  var version = 1
  var revision: Int? = nil // Absent in pre-revision fixtures means zero.
  var cards: [DateBoardCard]? = nil
  var tasks: [DayPlanTask]? = nil
  var carry: [DayPlanCarryDecision]? = nil

  static func validateCards(_ cards: [DateBoardCard]) throws {
    let identities = cards.map { UUID(uuidString: $0.id).map { "uuid:" + $0.uuidString } ?? "raw:" + $0.id }
    guard Set(identities).count == cards.count,
      cards.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.y >= 0 && ($0.scale?.isFinite ?? true) && ($0.width?.isFinite ?? true) && ($0.height?.isFinite ?? true) && ($0.fontSize?.isFinite ?? true) && ($0.backgroundOpacity?.isFinite ?? true) }) else { throw PortablePlanningStore.invalid }
  }
  static func validateTasks(_ tasks: [DayPlanTask]) throws {
    guard tasks.allSatisfy(\.isValid), Set(tasks.map(\.id)).count == tasks.count else { throw PortablePlanningStore.invalid }
  }
  static func validateCarry(_ carry: [DayPlanCarryDecision]) throws {
    guard Set(carry.map(\.toDay)).count == carry.count,
      carry.allSatisfy({ $0.fromDay < $0.toDay }) else { throw PortablePlanningStore.invalid }
  }
  func validate() throws {
    guard version == 1, (revision ?? 0) >= 0 else { throw PortablePlanningStore.invalid }
    if let cards { try Self.validateCards(cards) }
    if let tasks { try Self.validateTasks(tasks) }
    if let carry { try Self.validateCarry(carry) }
  }
}

private enum LegacyPlanning {
  static let cardsKey = "dateBoards"
  static let tasksKey = "simpleNotesDayPlans"
  static let carryKey = "simpleNotesLocalDayPlanCarry"
  static func key(_ library: URL) -> String { library.standardizedFileURL.resolvingSymlinksInPath().path }
  static func raw(_ defaults: UserDefaults, library: URL) throws -> [String: Any] {
    var result: [String: Any] = [:]
    for key in [cardsKey, tasksKey, carryKey] {
      guard let object = defaults.object(forKey: key) else { continue }
      guard let dictionary = object as? [String: Any] else { throw PortablePlanningStore.invalid }
      if let entry = dictionary[self.key(library)] { result[key] = entry }
    }
    return result
  }
  static func decode<T: Decodable>(_ type: T.Type, key: String, raw: [String: Any]) throws -> T? {
    guard let entry = raw[key] else { return nil }
    guard let data = entry as? Data else { throw PortablePlanningStore.invalid }
    return try JSONDecoder().decode(type, from: data)
  }
  static func cards(_ defaults: UserDefaults, library: URL) throws -> [DateBoardCard] {
    let cards = try decode([DateBoardCard].self, key: cardsKey, raw: raw(defaults, library: library)) ?? []
    try PortablePlanningDocument.validateCards(cards); return cards
  }
  static func tasks(_ defaults: UserDefaults, library: URL) throws -> [DayPlanTask] {
    let tasks = try decode([DayPlanTask].self, key: tasksKey, raw: raw(defaults, library: library)) ?? []
    try PortablePlanningDocument.validateTasks(tasks); return tasks
  }
  static func carry(_ defaults: UserDefaults, library: URL) throws -> [DayPlanCarryDecision] {
    let decisions = try decode([DayPlanCarryDecision].self, key: carryKey, raw: raw(defaults, library: library)) ?? []
    try PortablePlanningDocument.validateCarry(decisions); return decisions
  }
}

private enum PlanningJournals {
  static func mergedCarry(local: [DayPlanCarryDecision], shared: [DayPlanCarryDecision], preferLocal: Bool) -> [DayPlanCarryDecision] {
    var result: [String: DayPlanCarryDecision] = [:]
    for decision in preferLocal ? shared : local { result[decision.toDay] = decision }
    for decision in preferLocal ? local : shared { result[decision.toDay] = decision }
    return result.values.sorted { $0.toDay < $1.toDay }
  }
  static func effective(_ tasks: [DayPlanTask], carry: [DayPlanCarryDecision],
    completions: [UUID: WidgetBoardBridge.DayCompletion]) -> [DayPlanTask] {
    let completed = tasks.map { task -> DayPlanTask in
      guard let override = completions[task.id], override.generation != task.appliedWidgetCompletion else { return task }
      var updated = task
      updated.completed = override.completed
      updated.appliedWidgetCompletion = override.generation
      return updated
    }
    return DayPlanCarry.applied(carry, to: completed)
  }
}

private struct PortablePlanningStore {
  let root: URL
  init(_ root: URL) { self.root = root.standardizedFileURL.resolvingSymlinksInPath() }
  private var folder: URL { root.appendingPathComponent(".simplenotes", isDirectory: true) }
  private var file: URL { folder.appendingPathComponent("planning.json") }
  private var lockFile: URL { folder.appendingPathComponent(".planning.lock") }
  private var backup: URL { folder.appendingPathComponent("planning-legacy-backup.plist") }
  private let fm = FileManager.default
  static var invalid: Error { NoteCalendarError.message("Не удалось прочитать данные планирования или их версия не поддерживается. Исходные данные не изменены.") }
  static var conflict: Error { NoteCalendarError.message("План изменился в другом окне или извне. Обнови его перед повторной записью.") }
  static var inaccessible: Error { NoteCalendarError.message("Папка планирования недоступна или её путь небезопасен. Исходные данные не изменены.") }

  private func type(_ url: URL) throws -> FileAttributeType? {
    do { return try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
    catch let error as NSError where
      (error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)) ||
      (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT)) { return nil }
  }
  /// Nonexistent fixture/virtual roots remain legacy-only. Never create a
  /// library root; an existing inaccessible or unsafe path is an error.
  func rootAvailable() throws -> Bool {
    guard root.isFileURL else { throw Self.inaccessible }
    guard let kind = try type(root) else { return false }
    guard kind == .typeDirectory else { throw Self.inaccessible }
    return true
  }
  private func directory(create: Bool = false) throws -> Bool {
    guard try rootAvailable() else { return false }
    if try type(folder) == nil {
      guard create else { return false }
      do { try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: NSNumber(value: 0o700)]) }
      catch { guard try type(folder) == .typeDirectory else { throw error } }
    }
    guard try type(folder) == .typeDirectory, folder.resolvingSymlinksInPath().path == folder.path else { throw Self.inaccessible }
    if let kind = try type(file), kind != .typeRegular { throw Self.inaccessible }
    return true
  }
  private func bytes() throws -> Data? {
    guard try directory(), try type(file) != nil else { return nil }
    let attrs = try fm.attributesOfItem(atPath: file.path)
    guard let size = (attrs[.size] as? NSNumber)?.intValue, size <= 64 * 1024 * 1024 else { throw Self.invalid }
    return try Data(contentsOf: file)
  }
  private func decode(_ data: Data?) throws -> PortablePlanningDocument {
    guard let data else { return PortablePlanningDocument() }
    let document = try JSONDecoder().decode(PortablePlanningDocument.self, from: data)
    try document.validate(); return document
  }
  func read() throws -> PortablePlanningDocument? {
    guard let raw = try bytes() else { return nil }
    return try decode(raw)
  }
  private func encode(_ document: PortablePlanningDocument) throws -> Data {
    try document.validate()
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(document)
  }
  private func preserveLegacyBackup(_ raw: [String: Any]) throws {
    guard !raw.isEmpty else { return }
    let encoded = try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
    var destination = backup
    if let existing = try type(backup) {
      guard existing == .typeRegular else { throw Self.inaccessible }
      if let old = try? Data(contentsOf: backup),
         let decoded = try? PropertyListSerialization.propertyList(from: old, options: [], format: nil) as? [String: Any],
         NSDictionary(dictionary: decoded).isEqual(to: raw) { return }
      // A prior interrupted migration may have saved different legacy bytes.
      // Retain that backup and make a distinct exact copy for this transaction.
      destination = folder.appendingPathComponent("planning-legacy-backup-" + UUID().uuidString + ".plist")
    }
    let stage = folder.appendingPathComponent(".planning-backup-" + UUID().uuidString)
    defer { try? fm.removeItem(at: stage) }
    try encoded.write(to: stage, options: .withoutOverwriting)
    try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: stage.path)
    guard renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw Self.conflict }
  }
  private func commit(_ data: Data, expected: Data?) throws {
    let stage = folder.appendingPathComponent(".planning-" + UUID().uuidString + ".tmp")
    var keepStage = false
    defer { if !keepStage { try? fm.removeItem(at: stage) } }
    try data.write(to: stage, options: .withoutOverwriting)
    try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: stage.path)
    guard try bytes() == expected else { throw Self.conflict }
    let flags = expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
    guard renamex_np(stage.path, file.path, flags) == 0 else { throw Self.conflict }
    if let expected {
      keepStage = true
      do {
        guard try Data(contentsOf: stage) == expected else { throw Self.conflict }
        keepStage = false
      } catch {
        // If a non-cooperating writer raced the swap, restore the displaced
        // bytes only when the live file is still our candidate; otherwise
        // retain both files for recovery.
        if (try? bytes()) == data, renamex_np(stage.path, file.path, UInt32(RENAME_SWAP)) == 0 { keepStage = false }
        throw Self.conflict
      }
    }
  }
  /// The lock covers the full read/validate/merge/commit; separate sections
  /// from concurrent writers cannot erase each other. No lock is created by
  /// ordinary reads. A busy writer returns a retryable conflict, not a hang.
  func update<Result>(defaults: UserDefaults, migrate: Bool,
    migrationOverlay: ((inout PortablePlanningDocument, Bool) -> Void)? = nil,
    _ transform: (inout PortablePlanningDocument) throws -> Result) throws -> Result? {
    guard try directory(create: migrate) else { return nil }
    let fd = Darwin.open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
    guard fd >= 0 else { throw Self.inaccessible }
    defer { Darwin.close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw Self.inaccessible }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Self.conflict }
    defer { _ = flock(fd, LOCK_UN) }
    let expected = try bytes()
    guard migrate || expected != nil else { return nil }
    var document = try decode(expected)
    let original = try encode(document)
    var migrationRaw: [String: Any]?
    if migrate && (document.cards == nil || document.tasks == nil || document.carry == nil) {
      let raw = try LegacyPlanning.raw(defaults, library: root)
      let hadCarry = document.carry != nil
      if document.cards == nil { document.cards = try LegacyPlanning.decode([DateBoardCard].self, key: LegacyPlanning.cardsKey, raw: raw) ?? [] }
      if document.tasks == nil { document.tasks = try LegacyPlanning.decode([DayPlanTask].self, key: LegacyPlanning.tasksKey, raw: raw) ?? [] }
      if document.carry == nil { document.carry = try LegacyPlanning.decode([DayPlanCarryDecision].self, key: LegacyPlanning.carryKey, raw: raw) ?? [] }
      if let migrationOverlay { migrationOverlay(&document, hadCarry) }
      else {
        let carry = PlanningJournals.mergedCarry(local: document.carry ?? [],
          shared: WidgetBoardBridge.dayPlanCarryDecisions(library: root), preferLocal: hadCarry)
        document.carry = carry
        document.tasks = PlanningJournals.effective(document.tasks ?? [], carry: carry,
          completions: WidgetBoardBridge.dayPlanCompletions(library: root))
      }
      try document.validate()
      migrationRaw = raw
    }
    let result = try transform(&document)
    let data = try encode(document)
    if expected == nil || data != original {
      guard (document.revision ?? 0) < Int.max else { throw Self.invalid }
      document.revision = (document.revision ?? 0) + 1
      if let migrationRaw { try preserveLegacyBackup(migrationRaw) }
      try commit(try encode(document), expected: expected)
    }
    return result
  }
}

/// Separate namespace per canonical library root; does not alter Markdown files or calendar events.
final class DateBoardStore {
  let defaults: UserDefaults
  private let allowLegacyVirtualRoots: Bool
  private var observed: [String: [DateBoardCard]] = [:]
  private let observedLock = NSLock()
  private func observedCards(_ key: String) -> [DateBoardCard]? { observedLock.lock(); defer { observedLock.unlock() }; return observed[key] }
  private func remember(_ cards: [DateBoardCard], key: String) { observedLock.lock(); defer { observedLock.unlock() }; observed[key] = cards }
  init(defaults: UserDefaults, allowLegacyVirtualRoots: Bool = false) {
    self.defaults = defaults; self.allowLegacyVirtualRoots = allowLegacyVirtualRoots
  }
  func key(_ library: URL) -> String { LegacyPlanning.key(library) }
  func load(_ library: URL) throws -> [DateBoardCard] {
    let store = PortablePlanningStore(library)
    let document = try store.read()
    guard try store.rootAvailable() || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let cards = try (document?.cards ?? LegacyPlanning.cards(defaults, library: library)).map(\.normalizedAppearance)
    remember(cards, key: key(library))
    return cards
  }
  func save(_ input: [DateBoardCard], library: URL) throws {
    let cards = input.map(\.normalizedAppearance)
    try PortablePlanningDocument.validateCards(cards)
    let previous = observedCards(key(library))
    let store = PortablePlanningStore(library)
    guard try store.rootAvailable() || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    if try store.update(defaults: defaults, migrate: true, { document -> Bool in
      let current = (document.cards ?? []).map(\.normalizedAppearance)
      if let previous, current != previous { throw PortablePlanningStore.conflict }
      document.cards = cards
      return true
    }) == nil {
      // Only an explicitly opted-in fixture can write legacy virtual roots.
      guard allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
      let current = try LegacyPlanning.cards(defaults, library: library).map(\.normalizedAppearance)
      if let previous, current != previous { throw PortablePlanningStore.conflict }
      var boards = defaults.dictionary(forKey: LegacyPlanning.cardsKey) ?? [:]
      boards[key(library)] = try JSONEncoder().encode(cards)
      defaults.set(boards, forKey: LegacyPlanning.cardsKey)
    }
    remember(cards, key: key(library))
    WidgetBoardBridge.publish(cards, library: library)
  }
  func ensurePortableSource(id: String, library: URL) throws {
    guard try PortablePlanningStore(library).update(defaults: defaults, migrate: true, { document -> Bool in
      guard let uuid = UUID(uuidString: id), (document.cards ?? []).filter({ UUID(uuidString: $0.id) == uuid }).count == 1 else {
        throw NoteCalendarError.message("Карточка для вложения больше не существует.")
      }
      return true
    }) != nil else { throw PortablePlanningStore.inaccessible }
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
  var onAttachments: (() -> Void)?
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
      let note = ModernButton(title: "↗ " + URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
        target: self, action: #selector(openNote))
      note.isBordered = false; note.alignment = .left; note.font = .systemFont(ofSize: 11)
      note.lineBreakMode = .byTruncatingTail; note.toolTip = "Открыть заметку: " + path
      noteButton = note; addSubview(note)
    }
    let menu = NSMenu()
    func item(_ title: String, _ action: Selector) { let entry = NSMenuItem(title: title, action: action, keyEquivalent: ""); entry.target = self; menu.addItem(entry) }
    item(card.completed ? "Вернуть в дела" : "Готово", #selector(toggleComplete))
    item("Изменить…", #selector(editCard))
    item("Материалы…", #selector(showAttachments))
    menu.addItem(.separator())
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
  @objc private func showAttachments() { onAttachments?() }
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
  let undoDelete = ModernButton(title: "Вернуть удалённое", target: nil, action: nil)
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
    panel.title = "Полотно дат · knota"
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
    toolbar.spacing = ModernSpacing.sm
    todayLabel.font = .systemFont(ofSize: 11, weight: .semibold)
    todayLabel.textColor = .secondaryLabelColor
    todayLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    countdownItems.orientation = .horizontal
    countdownItems.alignment = .centerY
    countdownItems.spacing = ModernSpacing.controlGap
    let hotbar = NSStackView(views: [todayLabel, countdownItems, NSView()])
    hotbar.alignment = .centerY
    hotbar.spacing = ModernSpacing.sm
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
    footer.spacing = ModernSpacing.controlGap
    scroll.documentView = canvas; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
    scroll.drawsBackground = true; scroll.backgroundColor = ModernPalette.canvas
    scroll.minMagnification = 0.02; scroll.maxMagnification = 3; scroll.allowsMagnification = true
    scroll.onViewportChange = { [weak self] in self?.updateZoomControls() }
    for view in [toolbar, hotbar, scroll, footer] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
    NSLayoutConstraint.activate([
      toolbar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: ModernSpacing.panelInset),
      toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -ModernSpacing.panelInset),
      toolbar.heightAnchor.constraint(equalToConstant: 30),
      hotbar.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: ModernSpacing.xs),
      hotbar.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
      hotbar.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: hotbar.bottomAnchor, constant: ModernSpacing.sm),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
      footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: ModernSpacing.panelInset),
      footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -ModernSpacing.panelInset),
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
      view.onAttachments = { [weak self, weak view] in
        guard let self, let owner = view?.window ?? self.window, self.library == self.app.root,
          let id = UUID(uuidString: card.id), let current = self.cards.first(where: { $0.id == card.id }) else { return }
        let capturedLibrary = self.library
        self.app.showAttachments(for: AttachmentSource(kind: .dateCard, id: id), title: current.text, owner: owner) { [weak self] in
          guard let self else { return false }
          return self.library == capturedLibrary && self.app.root == capturedLibrary && self.cards.contains { $0.id == card.id }
        }
      }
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

  /// Open the exact calendar card, not a card with the same title.
  func revealMaterialCard(id: UUID) {
    guard let index = cards.firstIndex(where: { UUID(uuidString: $0.id) == id }),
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
  var existingDayPlanWindow: NSWindow? { dayPlan?.window }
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
  func showDayPlanFromWidget(day: String?) {
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    guard let board = dateBoardController else { return }
    let controller = board.sharedDayPlanController()
    guard controller.restoreStandalone(), let window = controller.window else {
      if self.window.attachedSheet != nil {
        floatingWorkspace?.deferUtilityWidgetUntilSheetEnds { [weak self] in self?.showDayPlanFromWidget(day: day) }
      }
      return
    }
    floatingWorkspace?.windowTabs.separateForUtilityWidget(window)
    if window.isMiniaturized { window.deminiaturize(nil) }
    floatingWorkspace?.installStandalonePlanningReturn(.today, window: window)
    board.presentDayPlan(day: day)
    floatingWorkspace?.refreshExternalPlanningPage()
  }
  func showDateBoardFromWidget() {
    if dateBoardController == nil { dateBoardController = DateBoardController(app: self) }
    guard let controller = dateBoardController, let board = controller.window else { return }
    controller.reloadLibrary()
    defer { controller.refreshHostedLayout() }
    if floatingWorkspace?.presentWidgetBoard(controller) == true { return }
    floatingWorkspace?.installStandalonePlanningReturn(.board, window: board)
    if board.isMiniaturized { board.deminiaturize(nil) }
    controller.showWindow(nil)
    board.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    floatingWorkspace?.refreshExternalPlanningPage()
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

private final class DayPlanObservedSections {
  private let lock = NSLock()
  private var values: [String: [DayPlanTask]] = [:]
  func get(_ key: String) -> [DayPlanTask]? { lock.lock(); defer { lock.unlock() }; return values[key] }
  func set(_ tasks: [DayPlanTask], for key: String) { lock.lock(); defer { lock.unlock() }; values[key] = tasks }
}

/// One local plan per library and civil date. No Markdown files or calendar events are modified.
struct DateDayPlanStore {
  let defaults: UserDefaults
  private let allowLegacyVirtualRoots: Bool
  private let storageKey = "simpleNotesDayPlans"
  private let localCarryKey = "simpleNotesLocalDayPlanCarry"
  private let readCompletions: (URL) -> [UUID: WidgetBoardBridge.DayCompletion]
  private let readCarryDecisions: (URL) -> [DayPlanCarryDecision]
  private let recordSharedCarry: (DayPlanCarryDecision, URL) throws -> Bool
  private let observed = DayPlanObservedSections()

  init(defaults: UserDefaults, allowLegacyVirtualRoots: Bool = false, readCompletions: @escaping (URL) -> [UUID: WidgetBoardBridge.DayCompletion] =
    WidgetBoardBridge.dayPlanCompletions(library:),
    readCarryDecisions: @escaping (URL) -> [DayPlanCarryDecision] = WidgetBoardBridge.dayPlanCarryDecisions(library:),
    recordSharedCarry: @escaping (DayPlanCarryDecision, URL) throws -> Bool = WidgetBoardBridge.recordDayPlanCarryDecision(_:library:)) {
    self.defaults = defaults
    self.allowLegacyVirtualRoots = allowLegacyVirtualRoots
    self.readCompletions = readCompletions
    self.readCarryDecisions = readCarryDecisions
    self.recordSharedCarry = recordSharedCarry
  }

  private func key(_ library: URL) -> String { LegacyPlanning.key(library) }
  private func checkedStore(_ library: URL) throws -> PortablePlanningStore {
    let store = PortablePlanningStore(library)
    guard try store.rootAvailable() || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    return store
  }

  private func legacyWrite(_ tasks: [DayPlanTask], library: URL) throws {
    var plans = defaults.dictionary(forKey: storageKey) ?? [:]
    plans[key(library)] = try JSONEncoder().encode(tasks)
    defaults.set(plans, forKey: storageKey)
  }

  private func carry(in document: PortablePlanningDocument?, library: URL) throws -> [DayPlanCarryDecision] {
    let local = try document?.carry ?? LegacyPlanning.carry(defaults, library: library)
    return PlanningJournals.mergedCarry(local: local, shared: readCarryDecisions(library), preferLocal: document?.carry != nil)
  }

  private func prepareMigration(_ document: inout PortablePlanningDocument, hadCarry: Bool, library: URL) {
    let decisions = PlanningJournals.mergedCarry(local: document.carry ?? [], shared: readCarryDecisions(library), preferLocal: hadCarry)
    document.carry = decisions
    document.tasks = PlanningJournals.effective(document.tasks ?? [], carry: decisions, completions: readCompletions(library))
  }

  /// Existing portable carry decisions are authoritative and travel in the
  /// snapshot; never copy the previous library's widget journal to a new key.
  func carryDecisions(_ library: URL) throws -> [DayPlanCarryDecision] {
    let store = try checkedStore(library)
    let document = try store.read()
    if try store.rootAvailable() { return try carry(in: document, library: library) }
    guard allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    // Preserve legacy fixture semantics for deliberately nonexistent roots.
    let local = try LegacyPlanning.carry(defaults, library: library)
    let existingDays = Set(readCarryDecisions(library).map(\.toDay))
    for decision in local where !existingDays.contains(decision.toDay) {
      if (try? recordSharedCarry(decision, library)) != true { break }
    }
    return PlanningJournals.mergedCarry(local: local, shared: readCarryDecisions(library), preferLocal: false)
  }

  @discardableResult
  func decideCarry(_ accept: Bool, library: URL, now: Date = Date()) throws -> [DayPlanTask] {
    let tasks = try load(library)
    guard let days = DayPlanCarry.days(at: now),
      !(try carryDecisions(library)).contains(where: { $0.toDay == days.today }) else { return tasks }
    let store = try checkedStore(library)
    guard !DayPlanCarry.pendingIDs(tasks, yesterday: days.yesterday).isEmpty else { return tasks }
    if let result = try store.update(defaults: defaults, migrate: true,
      migrationOverlay: { prepareMigration(&$0, hadCarry: $1, library: library) }, { document -> ([DayPlanTask], [DayPlanCarryDecision]) in
      var decisions = try carry(in: document, library: library)
      let effective = PlanningJournals.effective(document.tasks ?? [], carry: decisions, completions: readCompletions(library))
      if !decisions.contains(where: { $0.toDay == days.today }) {
        let pending = DayPlanCarry.pendingIDs(effective, yesterday: days.yesterday)
        if !pending.isEmpty {
          let candidate = DayPlanCarryDecision(id: UUID(), fromDay: days.yesterday, toDay: days.today, taskIDs: accept ? pending : [])
          if try recordSharedCarry(candidate, library) {
            // A simultaneous widget tap may have won the immutable journal.
            decisions = try carry(in: document, library: library)
            if !decisions.contains(where: { $0.toDay == days.today }) { throw PortablePlanningStore.conflict }
          } else {
            decisions.append(candidate)
          }
        }
      }
      decisions.sort { $0.toDay < $1.toDay }
      let merged = PlanningJournals.effective(effective, carry: decisions, completions: readCompletions(library))
      document.tasks = merged; document.carry = decisions
      return (merged, decisions)
    }) {
      observed.set(result.0, for: key(library))
      publishTasks(result.0, library: library, carry: result.1)
      return result.0
    }
    // Legacy virtual root only, explicitly enabled by synthetic tests.
    guard allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let ids = DayPlanCarry.pendingIDs(tasks, yesterday: days.yesterday)
    let decision = DayPlanCarryDecision(id: UUID(), fromDay: days.yesterday, toDay: days.today, taskIDs: accept ? ids : [])
    if try !recordSharedCarry(decision, library) {
      var journal = try LegacyPlanning.carry(defaults, library: library)
      guard !journal.contains(where: { $0.toDay == days.today }) else { return try load(library) }
      journal.append(decision)
      var entries = defaults.dictionary(forKey: localCarryKey) ?? [:]
      entries[key(library)] = try JSONEncoder().encode(journal)
      defaults.set(entries, forKey: localCarryKey)
    }
    return try load(library)
  }

  /// Read-only Home preview: no journal reconciliation, migration or writes.
  func previewTasks(_ library: URL) throws -> [DayPlanTask] {
    let store = try checkedStore(library)
    let document = try store.read()
    guard try store.rootAvailable() || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let saved = try document?.tasks ?? LegacyPlanning.tasks(defaults, library: library)
    return PlanningJournals.effective(saved, carry: try carry(in: document, library: library), completions: readCompletions(library))
  }

  func load(_ library: URL) throws -> [DayPlanTask] {
    let store = try checkedStore(library)
    let document = try store.read()
    let saved = try document?.tasks ?? LegacyPlanning.tasks(defaults, library: library)
    let rootExists = try store.rootAvailable()
    guard rootExists || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let decisions = rootExists ? try carry(in: document, library: library) : try carryDecisions(library)
    let effective = PlanningJournals.effective(saved, carry: decisions, completions: readCompletions(library))
    var result = effective
    var actualCarry = decisions
    if let document, document.tasks != nil,
       effective != saved || (document.carry != nil && document.carry != decisions) {
      // Reconcile only an already-portable section, using the current file
      // inside the lock; a read never seeds a missing legacy section.
      guard let reconciled = try store.update(defaults: defaults, migrate: false, { current -> ([DayPlanTask], [DayPlanCarryDecision]) in
        guard let latest = current.tasks else { throw PortablePlanningStore.conflict }
        let mergedCarry = try carry(in: current, library: library)
        let merged = PlanningJournals.effective(latest, carry: mergedCarry, completions: readCompletions(library))
        current.tasks = merged
        if current.carry != nil { current.carry = mergedCarry }
        return (merged, mergedCarry)
      }) else { throw PortablePlanningStore.conflict }
      result = reconciled.0; actualCarry = reconciled.1
    } else if !rootExists, effective != saved {
      try legacyWrite(effective, library: library)
    }
    observed.set(result, for: key(library))
    if result != saved || (document?.carry != nil && document?.carry != actualCarry) { publishTasks(result, library: library, carry: actualCarry) }
    return result
  }

  private func mergeRequested(_ tasks: [DayPlanTask], latest: [DayPlanTask], appCompletion: UUID?) -> [DayPlanTask] {
    let saved = Dictionary(uniqueKeysWithValues: latest.map { ($0.id, $0) })
    let positions = Dictionary(uniqueKeysWithValues: latest.enumerated().map { ($0.element.id, $0.offset) })
    var carried: [DayPlanTask] = []
    let merged = tasks.compactMap { task -> DayPlanTask? in
      var updated = task
      if let previous = saved[task.id] {
        updated.appliedWidgetCompletion = previous.appliedWidgetCompletion
        if task.id != appCompletion { updated.completed = previous.completed }
        if task.appliedWidgetCarryDay != previous.appliedWidgetCarryDay {
          updated.day = previous.day
          updated.appliedWidgetCarryDay = previous.appliedWidgetCarryDay
          updated.manuallyOrdered = previous.manuallyOrdered
          carried.append(updated)
          return nil
        }
      }
      return updated
    }
    // The authoritative widget move appends to the destination day's slots.
    // A stale edit must not put that task back into its original row position.
    return merged + carried.sorted { (positions[$0.id] ?? 0) < (positions[$1.id] ?? 0) }
  }
  @discardableResult
  func save(_ tasks: [DayPlanTask], library: URL, appCompletion: UUID? = nil) throws -> [DayPlanTask] {
    try PortablePlanningDocument.validateTasks(tasks)
    let previous = observed.get(key(library))
    let store = try checkedStore(library)
    if let committed = try store.update(defaults: defaults, migrate: true,
      migrationOverlay: { prepareMigration(&$0, hadCarry: $1, library: library) }, { document -> ([DayPlanTask], [DayPlanCarryDecision]) in
      let decisions = try carry(in: document, library: library)
      let completions = readCompletions(library)
      let latest = PlanningJournals.effective(document.tasks ?? [], carry: decisions, completions: completions)
      // Widget completion/carry overlays are authoritative and may arrive while
      // editing. Only these overlays may differ from the observed task array.
      if let previous, PlanningJournals.effective(previous, carry: decisions, completions: completions) != latest {
        throw PortablePlanningStore.conflict
      }
      let merged = mergeRequested(tasks, latest: latest, appCompletion: appCompletion)
      document.tasks = merged; document.carry = decisions
      return (merged, decisions)
    }) {
      observed.set(committed.0, for: key(library))
      publishTasks(committed.0, library: library, carry: committed.1)
      return committed.0
    }
    guard allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let decisions = try carryDecisions(library)
    let completions = readCompletions(library)
    let latest = PlanningJournals.effective(try LegacyPlanning.tasks(defaults, library: library), carry: decisions, completions: completions)
    if let previous, PlanningJournals.effective(previous, carry: decisions, completions: completions) != latest { throw PortablePlanningStore.conflict }
    let merged = mergeRequested(tasks, latest: latest, appCompletion: appCompletion)
    try legacyWrite(merged, library: library)
    observed.set(merged, for: key(library))
    publishTasks(merged, library: library, carry: decisions)
    return merged
  }

  func ensurePortableSource(id: UUID, library: URL) throws {
    guard try PortablePlanningStore(library).update(defaults: defaults, migrate: true,
      migrationOverlay: { prepareMigration(&$0, hadCarry: $1, library: library) }, { document -> Bool in
      guard (document.tasks ?? []).contains(where: { $0.id == id }) else {
        throw NoteCalendarError.message("Дело для вложения больше не существует.")
      }
      let decisions = try carry(in: document, library: library)
      document.tasks = PlanningJournals.effective(document.tasks ?? [], carry: decisions, completions: readCompletions(library))
      document.carry = decisions
      return true
    }) != nil else { throw PortablePlanningStore.inaccessible }
  }

  func publish(_ library: URL) throws { publishTasks(try load(library), library: library, carry: try carryDecisions(library)) }

  private func widgetTasks(_ tasks: [DayPlanTask]) -> [WidgetBoardBridge.DayTask] {
    let ordered = Dictionary(grouping: tasks, by: \.day)
    let snapshot = ordered.keys.sorted().flatMap { DayPlanTask.ordered(ordered[$0] ?? [], day: $0) }
    return snapshot.map {
      var item = WidgetBoardBridge.DayTask(id: $0.id, day: $0.day, text: $0.text, time: $0.time,
        completed: $0.completed, priority: nil, fontSize: $0.fontSize)
      item.appliedWidgetCompletion = $0.appliedWidgetCompletion
      item.appliedWidgetCarryDay = $0.appliedWidgetCarryDay
      item.manuallyOrdered = $0.manuallyOrdered
      item.textSwatches = $0.textColor?.swatches
      return item
    }
  }
  /// Pure encoding seam used by the desktop publication and isolated widget
  /// journal tests. It observes effective tasks but never writes files.
  func widgetSnapshot(_ library: URL) throws -> DayPlanSnapshot {
    let store = try checkedStore(library)
    let document = try store.read()
    guard try store.rootAvailable() || allowLegacyVirtualRoots else { throw PortablePlanningStore.inaccessible }
    let decisions = try carry(in: document, library: library)
    let raw = try document?.tasks ?? LegacyPlanning.tasks(defaults, library: library)
    let tasks = PlanningJournals.effective(raw, carry: decisions, completions: readCompletions(library))
    return DayPlanSnapshot(libraryKey: WidgetBoardBridge.libraryKey(library), tasks: widgetTasks(tasks),
      carryDecisions: decisions.isEmpty ? nil : decisions)
  }
  private func publishTasks(_ tasks: [DayPlanTask], library: URL, carry: [DayPlanCarryDecision]) {
    WidgetBoardBridge.publishDayPlan(widgetTasks(tasks), library: library, carryDecisions: carry)
  }
}

func ensurePortablePlanningSource(_ source: AttachmentSource, root: URL, defaults: UserDefaults) throws {
  switch source.kind {
  case .note: return
  case .dateCard: try DateBoardStore(defaults: defaults).ensurePortableSource(id: source.id.uuidString, library: root)
  case .dayTask: try DateDayPlanStore(defaults: defaults).ensurePortableSource(id: source.id, library: root)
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
  var onAttachments: ((DayPlanTask) -> Void)?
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
  func containsMaterialTask(_ id: UUID, library: URL) -> Bool {
    ready && self.library == library && currentLibrary() == library && tasks.contains { $0.id == id }
  }
  func showAttachments(for task: DayPlanTask) {
    guard containsMaterialTask(task.id, library: library), let latest = tasks.first(where: { $0.id == task.id }) else { return }
    onAttachments?(latest)
  }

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
  func update(_ task: DayPlanTask, original: DayPlanTask? = nil) -> Bool {
    guard let index = tasks.firstIndex(where: { $0.id == task.id }) else {
      error = "Это дело больше не открыто в текущей библиотеке."
      return false
    }
    var next = tasks
    if let original {
      let latest = tasks[index]
      guard original.id == task.id, latest.text == original.text, latest.time == original.time,
        latest.fontSize == original.fontSize, latest.textColor == original.textColor else {
        error = "Дело изменилось в другом окне. Твой черновик не перезаписан. Открой актуальное дело и повтори изменение."
        return false
      }
      // A completion or carry update is not an edit-sheet conflict. Keep all
      // latest non-edit fields rather than restoring the sheet's stale copy.
      next[index].text = task.text; next[index].time = task.time
      next[index].fontSize = task.fontSize; next[index].textColor = task.textColor
    } else { next[index] = task }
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
        .buttonStyle(ModernSwiftButtonStyle(role: .row, accent: accent))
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
          .buttonStyle(ModernSwiftButtonStyle(role: .plain, accent: accent))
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
    .buttonStyle(ModernSwiftButtonStyle(role: .icon, accent: accent)).accessibilityLabel(label).help(label)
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
  @Published var fullWorkspace = false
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
  private var compact: Bool { presentation.embedded && !presentation.fullWorkspace }

  var body: some View {
    let tasks = model.dayTasks
    let done = tasks.filter(\.completed).count
    VStack(alignment: .leading, spacing: compact ? ModernSpacing.sm : ModernSpacing.md) {
      if compact {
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
          .buttonStyle(ModernSwiftButtonStyle(role: .icon, accent: accent))
          .accessibilityLabel(showsQuickEntry && draft.isEmpty ? "Скрыть ввод дела" : "Новое дело")
        }
      } else {
        VStack(alignment: .leading, spacing: 8) {
          if !presentation.embedded {
            Text("План на день").font(.system(size: 24, weight: .semibold))
              .accessibilityAddTraits(.isHeader)
          }
          DayPlanDateBar(date: $model.date, taskDays: Set(model.tasks.map(\.day)), accent: accent)
        }
      }
      if !compact || showsQuickEntry || !draft.isEmpty {
        HStack(spacing: compact ? ModernSpacing.dense : ModernSpacing.sm) {
          quickEntryField.frame(maxWidth: .infinity)
          Button(action: addDraft) {
            if compact { Image(systemName: "checkmark") }
            else { Label("Добавить", systemImage: "plus") }
          }
          .buttonStyle(ModernSwiftButtonStyle(role: .primary, accent: accent))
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
        LazyVStack(alignment: .leading, spacing: ModernSpacing.rowGap) {
          if model.pendingCarryCount > 0 && DayPlanCalendar.calendar.isDateInToday(model.date) {
            VStack(alignment: .leading, spacing: 7) {
              Text("Незавершённые дела за вчера: \(model.pendingCarryCount)")
                .font(.subheadline.weight(.medium))
              HStack(spacing: 12) {
                Button("Перенести на сегодня") { model.decideCarry(true) }
                  .buttonStyle(ModernSwiftButtonStyle(role: .secondary, accent: accent)).disabled(!model.ready)
                Button("Оставить") { model.decideCarry(false) }
                  .buttonStyle(ModernSwiftButtonStyle(role: .plain, accent: accent)).disabled(!model.ready)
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
                Button("Материалы…") { model.showAttachments(for: task) }
                Divider()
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
    .padding(compact ? ModernSpacing.md : (presentation.embedded ? ModernSpacing.panelInset : ModernSpacing.xl))
    .frame(minWidth: presentation.embedded ? 0 : 420, minHeight: presentation.embedded ? 0 : 360)
    .sheet(item: $editing) { task in
      DayPlanEditSheet(task: task, failureMessage: { model.error }) { model.update($0, original: task) }
    }
    .onAppear { if !presentation.embedded { entryFocused = true } }
    .onReceive(completionRefresh) { _ in if model.windowVisible { model.refreshCompletions() } }
  }

  // Keep the native field and actual keyboard focus; replace only its chrome.
  // macOS 13 retains the native focus indicator as an accessibility fallback.
  @ViewBuilder private var quickEntryField: some View {
    let field = TextField("Новое дело", text: $draft)
      .textFieldStyle(.plain)
      .focused($entryFocused).onSubmit(addDraft)
      .accessibilityLabel("Новое дело")
    Group {
      if #available(macOS 14.0, *) {
        field.focusEffectDisabled()
      } else {
        field
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 27)
    .background(Color(nsColor: ModernPalette.surface), in: RoundedRectangle(cornerRadius: 6))
    .overlay {
      RoundedRectangle(cornerRadius: 6)
        .strokeBorder(entryFocused ? accent : Color(nsColor: ModernPalette.line),
                      lineWidth: entryFocused ? 1.25 : 1)
        .allowsHitTesting(false)
    }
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
      HStack(alignment: .top, spacing: 2) {
        Button { editing = task } label: {
          DayPlanTaskLabel(task: task, compact: presentation.embedded)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(ModernSwiftButtonStyle(role: .row, accent: accent))
          .frame(maxWidth: .infinity, alignment: .leading)
          .disabled(!model.ready)
          .accessibilityLabel("Изменить дело: " + task.text)
          .accessibilityValue(task.time.isEmpty ? "Без времени" : task.time)
          .accessibilityHint("Изменить текст, время или шрифт")
        if model.onAttachments != nil {
          Button { model.showAttachments(for: task) } label: {
            Image(systemName: "paperclip").font(.system(size: 12, weight: .medium))
              .foregroundStyle(.secondary).frame(width: 28, height: lineHeight)
              .contentShape(Rectangle())
          }.buttonStyle(ModernSwiftButtonStyle(role: .icon, accent: accent)).disabled(!model.ready)
            .accessibilityLabel("Материалы дела: " + task.text)
            .accessibilityIdentifier("dayPlan.attachments." + task.id.uuidString)
            .help("Материалы")
        }
        if reorderable {
          Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary).frame(width: 28, height: lineHeight)
            .contentShape(Rectangle()).help("Перетащи, чтобы изменить порядок")
            .accessibilityLabel("Ручка перетаскивания")
            .onDrag {
              NSItemProvider(object: ("simplenotes-day-plan:\(dragScope.uuidString):\(task.id.uuidString)") as NSString)
            }
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, compact ? 0 : ModernSpacing.rowInset).padding(.vertical, compact ? ModernSpacing.micro : ModernSpacing.xs)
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
    return HStack(alignment: .top, spacing: ModernSpacing.iconGap) {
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

      Image(systemName: "pencil").font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(width: 28, height: height, alignment: .center)
        .accessibilityHidden(true)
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
          ModernSwiftPicker(label: "Размер текста", choices: sizes.map { ("\(Int($0)) пт", $0) }, selection: $task.fontSize)
            .frame(width: 86)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text("Цвет текста").font(.caption).foregroundStyle(.secondary)
          ModernSwiftPicker(label: "Цвет текста", choices: [("Обычный", nil as DayPlanTextColor?)] +
            DayPlanTextColor.allCases.map { ($0.title, Optional($0)) }, selection: $task.textColor).frame(width: 132)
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
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ModernSwiftButtonStyle(role: .plain, accent: accent))
        Button("Сохранить") {
          guard let formatted = DayPlanTask.normalizedTime(time) else { return }
          task.text = task.text.trimmingCharacters(in: .whitespacesAndNewlines)
          task.time = formatted
          if save(task) { dismiss() }
          else { failure = failureMessage() ?? "Не удалось сохранить дело. Повтори попытку." }
        }
        .keyboardShortcut(.defaultAction).buttonStyle(ModernSwiftButtonStyle(role: .primary, accent: accent))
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
    panel.title = "План на день · knota"
    panel.minSize = NSSize(width: 450, height: 390)
    panel.isReleasedWhenClosed = false
    panel.appearance = NSApp.appearance
    panel.contentView = hosting
    super.init(window: panel)
    panel.delegate = self
    model.onAttachments = { [weak self, weak app, weak model] task in
      guard let self, let app, let model, let owner = self.hosting.window ?? self.window else { return }
      let capturedLibrary = app.root
      guard model.containsMaterialTask(task.id, library: capturedLibrary) else { return }
      app.showAttachments(for: AttachmentSource(kind: .dayTask, id: task.id), title: task.text, owner: owner) { [weak app, weak model] in
        app?.root == capturedLibrary && model?.containsMaterialTask(task.id, library: capturedLibrary) == true
      }
    }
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
  func host(in target: NSView, fullWorkspace: Bool = false) -> Bool {
    guard let window else { return false }
    if contentHost === target && hosting.superview === target {
      if presentation.fullWorkspace != fullWorkspace { presentation.fullWorkspace = fullWorkspace }
      return true
    }
    guard window.attachedSheet == nil, hosting.window?.attachedSheet == nil else { return false }
    presentation.embedded = true
    presentation.fullWorkspace = fullWorkspace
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
    presentation.fullWorkspace = false
    presentation.reminders = []
    presentation.openReminder = nil
    return true
  }

  var isHostedInWorkspace: Bool { contentHost != nil && hosting.superview === contentHost }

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
