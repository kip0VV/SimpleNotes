import AppKit
import CryptoKit
import Foundation
import WidgetKit
import Security

private func simpleNotesSignedAppGroup() -> String {
  let configured = Bundle.main.object(forInfoDictionaryKey: "SimpleNotesAppGroup") as? String
  if let task = SecTaskCreateFromSelf(nil),
    let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String],
    let signed = groups.first(where: { !$0.hasPrefix(".") && $0.hasSuffix(".io.github.kip0vv.SimpleNotes") })
  {
    return signed
  }
  if let configured, !configured.hasPrefix("."), configured.hasSuffix(".io.github.kip0vv.SimpleNotes") {
    return configured
  }
  return "group.io.github.kip0vv.SimpleNotes"
}

enum WidgetBoardBridge {
  struct FavoriteNote: Codable {
    let id: String
    let title: String
    let libraryKey: String?

    init(id: String, title: String, libraryKey: String? = nil) {
      self.id = id
      self.title = title
      self.libraryKey = libraryKey
    }
  }

  typealias DayTask = WidgetDayTask
  typealias DayCompletion = DayPlanCompletion

  // Keep the note's local path out of the desktop snapshot.
  private struct Card: Encodable {
    let id: String
    let day: String
    let text: String
    let completed: Bool
    let priority: Int?
    let x: Double
    let y: Double
    let width: Double?
    let height: Double?
    let scale: Double?
    let fontSize: Double?
    let priorityTint: [Double]?
    let backgroundOpacity: Double?
    let canvasPalette: [[Double]]?

    init(_ card: DateBoardCard) {
      id = card.id; day = card.day; text = card.text; completed = card.completed
      priority = card.priority; x = card.x; y = card.y; width = card.width
      height = card.height; scale = card.scale; fontSize = card.fontSize
      let appearance = NSApp.appearance ?? NSApp.effectiveAppearance
      var channels: [Double]?
      var palette: [[Double]]?
      appearance.performAsCurrentDrawingAppearance {
        if let color = card.priorityColor.usingColorSpace(.sRGB) {
          channels = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        }
        let colors = [ModernPalette.surface, ModernPalette.line, ModernPalette.text, ModernPalette.muted]
          .compactMap { $0.usingColorSpace(.sRGB) }
        if colors.count == 4 { palette = colors.map { [$0.redComponent, $0.greenComponent, $0.blueComponent] } }
      }
      canvasPalette = palette
      priorityTint = channels
      backgroundOpacity = card.normalizedBackgroundOpacity
    }
  }

  private enum Snapshot: String, CaseIterable {
    case board = "date-board.json"
    case favorites = "favorites.json"
    case dayPlan = "day-plan.json"

    var kinds: [String] {
      switch self {
      case .board: return ["SimpleNotesDateBoard", "SimpleNotesCanvas"]
      case .favorites: return ["SimpleNotesFavorites"]
      case .dayPlan: return ["SimpleNotesDayPlan"]
      }
    }

    func reload() { kinds.forEach { WidgetCenter.shared.reloadTimelines(ofKind: $0) } }
  }

  static var group: String { simpleNotesSignedAppGroup() }
  private static var directory: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }

  static var available: Bool {
    guard let extensions = Bundle.main.builtInPlugInsURL,
      FileManager.default.fileExists(atPath: extensions.appendingPathComponent("SimpleNotesDateBoard.appex").path) else { return false }
    return directory != nil
  }

  static func publish(_ cards: [DateBoardCard], library: URL) {
    guard UserDefaults.standard.bool(forKey: "widgetEnabled"), available, isActiveLibrary(library) else { return }
    write(cards.map(Card.init), snapshot: .board)
  }

  static func publishFavorites(_ notes: [FavoriteNote], library: URL) {
    guard isActiveLibrary(library) else { return }
    let expected = libraryKey(library)
    guard notes.allSatisfy({ $0.libraryKey == expected }) else { return }
    write(notes, snapshot: .favorites)
  }

  static func libraryKey(_ library: URL) -> String {
    let path = library.standardizedFileURL.resolvingSymlinksInPath().path
    return SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  // A stale date/plan controller may still persist its old library, but only
  // the currently selected library is ever allowed to reach desktop snapshots.
  static func isActiveLibrary(_ library: URL, defaults: UserDefaults = .standard) -> Bool {
    guard let activePath = defaults.string(forKey: "notesDirectory"), !activePath.isEmpty else { return false }
    let active = URL(fileURLWithPath: activePath, isDirectory: true)
    return active.standardizedFileURL.resolvingSymlinksInPath().path ==
      library.standardizedFileURL.resolvingSymlinksInPath().path
  }

  static func publishDayPlan(_ tasks: [DayTask], library: URL, carryDecisions: [DayPlanCarryDecision] = []) {
    guard isActiveLibrary(library) else { return }
    write(DayPlanSnapshot(libraryKey: libraryKey(library), tasks: tasks,
      carryDecisions: carryDecisions.isEmpty ? nil : carryDecisions), snapshot: .dayPlan)
  }

  static func dayPlanCarryDecisions(library: URL) -> [DayPlanCarryDecision] {
    guard available, let directory else { return [] }
    let folder = directory.appendingPathComponent("day-plan-carry", isDirectory: true)
      .appendingPathComponent(libraryKey(library), isDirectory: true)
    return DayPlanCarryFiles.decisions(in: folder)
  }

  // The host and WidgetKit use the same immutable per-day decision when
  // publishing is enabled. Always reread decisions to resolve a racing tap.
  @discardableResult
  static func recordDayPlanCarryDecision(_ decision: DayPlanCarryDecision, library: URL) throws -> Bool {
    guard UserDefaults.standard.bool(forKey: "widgetEnabled"), available, isActiveLibrary(library), let directory else { return false }
    let datePattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#
    guard decision.fromDay.range(of: datePattern, options: .regularExpression) != nil,
      decision.toDay.range(of: datePattern, options: .regularExpression) != nil,
      decision.fromDay < decision.toDay else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let folder = directory.appendingPathComponent("day-plan-carry", isDirectory: true)
      .appendingPathComponent(libraryKey(library), isDirectory: true)
    try DayPlanCarryFiles.record(decision, in: folder)
    Snapshot.dayPlan.reload()
    return true
  }

  static func dayPlanCompletions(library: URL) -> [UUID: DayCompletion] {
    guard available, let directory else { return [:] }
    let folder = directory.appendingPathComponent("day-plan-completions", isDirectory: true)
      .appendingPathComponent(libraryKey(library), isDirectory: true)
    guard let files = try? FileManager.default.contentsOfDirectory(at: folder,
      includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [:] }
    var result: [UUID: DayCompletion] = [:]
    for url in files {
      guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
        let bytes = try? Data(contentsOf: url), let change = try? JSONDecoder().decode(DayCompletion.self, from: bytes) else { continue }
      result[id] = change
    }
    return result
  }

  static func dayPlanCompletion(for taskID: UUID, library: URL) -> DayCompletion? {
    dayPlanCompletions(library: library)[taskID]
  }

  static func requestRefresh() {
    guard available else { return }
    Snapshot.allCases.forEach { $0.reload() }
  }

  static func clearSnapshots() {
    guard available, let directory else { return }
    for snapshot in Snapshot.allCases {
      let url = directory.appendingPathComponent(snapshot.rawValue)
      do {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
      } catch {
        NSLog("Widget snapshot removal: %@", error.localizedDescription)
      }
      snapshot.reload()
    }
  }

  private static func write<Value: Encodable>(_ value: Value, snapshot: Snapshot) {
    guard UserDefaults.standard.bool(forKey: "widgetEnabled"), available, let directory else { return }
    let url = directory.appendingPathComponent(snapshot.rawValue)
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .sortedKeys
      let data = try encoder.encode(value)
      guard (try? Data(contentsOf: url)) != data else { return }
      try data.write(to: url, options: .atomic)
      snapshot.reload()
    } catch { NSLog("Widget snapshot: %@", error.localizedDescription) }
  }
}
