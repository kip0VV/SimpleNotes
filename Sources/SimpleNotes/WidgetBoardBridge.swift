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
  struct FavoriteNote: Encodable {
    let id: String
    let title: String
  }

  struct DayTask: Encodable {
    let id: UUID
    let day: String
    let text: String
    let time: String
    let completed: Bool
    let priority: Int?
    let fontSize: Double?
    var appliedWidgetCompletion: UUID? = nil
    var appliedWidgetCarryDay: String? = nil
    var manuallyOrdered: Bool? = nil
    var textSwatches: [UInt32]? = nil
  }

  struct DayCompletion: Codable {
    let generation: UUID
    let completed: Bool
  }

  private struct DayPlanSnapshot: Encodable {
    let libraryKey: String
    let tasks: [DayTask]
  }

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

  static func publish(_ cards: [DateBoardCard]) {
    guard UserDefaults.standard.bool(forKey: "widgetEnabled"), available else { return }
    write(cards.map(Card.init), snapshot: .board)
  }

  static func publishFavorites(_ notes: [FavoriteNote]) {
    write(notes, snapshot: .favorites)
  }

  private static func libraryKey(_ library: URL) -> String {
    let path = library.standardizedFileURL.resolvingSymlinksInPath().path
    return SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  static func publishDayPlan(_ tasks: [DayTask], library: URL) {
    write(DayPlanSnapshot(libraryKey: libraryKey(library), tasks: tasks), snapshot: .dayPlan)
  }

  static func dayPlanCarryDecisions(library: URL) -> [DayPlanCarryDecision] {
    guard available, let directory else { return [] }
    let folder = directory.appendingPathComponent("day-plan-carry", isDirectory: true)
      .appendingPathComponent(libraryKey(library), isDirectory: true)
    return DayPlanCarryFiles.decisions(in: folder)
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
