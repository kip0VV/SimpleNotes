import AppIntents
import Foundation
import Security
import WidgetKit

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

struct WidgetDayTask: Codable, Identifiable, DayPlanCarryItem {
  let id: UUID
  var day: String
  let text: String
  let time: String
  var completed: Bool
  let priority: Int?
  let fontSize: Double?
  var appliedWidgetCompletion: UUID? = nil
  var appliedWidgetCarryDay: String? = nil
  var manuallyOrdered: Bool? = nil
  var textSwatches: [UInt32]? = nil
}

struct DayPlanSnapshot: Codable {
  let libraryKey: String
  let tasks: [WidgetDayTask]
}

struct DayPlanCompletion: Codable {
  let generation: UUID
  let completed: Bool
}

struct DayPlanNavigation: Codable {
  let baseDay: String
  let tomorrow: Bool
}

enum DayPlanWidgetFiles {
  static func day(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
  }

  static func snapshot() -> DayPlanSnapshot? {
    try? loadSnapshot(in: container())
  }

  static func container() -> URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: simpleNotesSignedAppGroup())
  }

  private static func loadSnapshot(in root: URL?) throws -> DayPlanSnapshot {
    guard let root else { throw DayPlanWidgetFailure.containerUnavailable }
    let bytes: Data
    do { bytes = try Data(contentsOf: root.appendingPathComponent("day-plan.json")) }
    catch { throw DayPlanWidgetFailure.snapshotUnreadable }
    do { return try JSONDecoder().decode(DayPlanSnapshot.self, from: bytes) }
    catch { throw DayPlanWidgetFailure.snapshotInvalid }
  }

  static func setCompletion(libraryKey: String, id: UUID, completed: Bool, root: URL?) throws {
    let snapshot = try loadSnapshot(in: root)
    guard snapshot.libraryKey == libraryKey else { throw DayPlanWidgetFailure.libraryChanged }
    guard snapshot.tasks.contains(where: { $0.id == id }) else { throw DayPlanWidgetFailure.missingTask }
    guard let destination = completionFile(libraryKey, id, root: root) else {
      throw DayPlanWidgetFailure.invalidDestination
    }
    do { try write(DayPlanCompletion(generation: UUID(), completed: completed), to: destination) }
    catch { throw DayPlanWidgetFailure.writeFailed }
  }

  private static func libraryDirectory(_ key: String, folder: String, root: URL? = container()) -> URL? {
    guard key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      let root else { return nil }
    return root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(key, isDirectory: true)
  }

  static func completionFile(_ key: String, _ taskID: UUID, root: URL? = container()) -> URL? {
    libraryDirectory(key, folder: "day-plan-completions", root: root)?.appendingPathComponent(taskID.uuidString + ".json")
  }

  static func carryFolder(_ key: String) -> URL? {
    libraryDirectory(key, folder: "day-plan-carry")
  }

  static func effectiveTasks(_ snapshot: DayPlanSnapshot, carry: [DayPlanCarryDecision],
    root: URL? = container()) -> [WidgetDayTask] {
    let updated = snapshot.tasks.map { original -> WidgetDayTask in
      var task = original
      if let edit = read(DayPlanCompletion.self, from: completionFile(snapshot.libraryKey, task.id, root: root)),
         edit.generation != task.appliedWidgetCompletion {
        task.completed = edit.completed
      }
      return task
    }
    return DayPlanCarry.applied(carry, to: updated)
  }

  static func navigationFile(_ key: String) -> URL? {
    libraryDirectory(key, folder: "day-plan-navigation")?.appendingPathComponent("display.json")
  }

  static func read<Value: Decodable>(_ type: Value.Type, from url: URL?) -> Value? {
    guard let url, let bytes = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(type, from: bytes)
  }

  static func write<Value: Encodable>(_ value: Value, to url: URL?) throws {
    guard let url else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
  }
}

// Log only stage names: no paths, task content, UUIDs, or library keys.
enum DayPlanWidgetFailure: String, LocalizedError {
  case invalidTaskID, containerUnavailable, snapshotUnreadable, snapshotInvalid
  case libraryChanged, missingTask, invalidDestination, writeFailed

  var errorDescription: String? { "Не удалось изменить отметку в плане на день." }
}

@available(macOS 14, *)
struct SetDayPlanCompletionIntent: AppIntent {
  static var title: LocalizedStringResource = "Отметить дело в плане"
  static var isDiscoverable: Bool { false }

  @Parameter(title: "Библиотека") var libraryKey: String
  @Parameter(title: "Дело") var taskID: String
  @Parameter(title: "Выполнено") var completed: Bool

  init() {}
  init(libraryKey: String, taskID: UUID, completed: Bool) {
    self.libraryKey = libraryKey
    self.taskID = taskID.uuidString
    self.completed = completed
  }

  func perform() async throws -> some IntentResult {
    NSLog("Day Plan widget completion started")
    do {
      guard let id = UUID(uuidString: taskID) else { throw DayPlanWidgetFailure.invalidTaskID }
      try DayPlanWidgetFiles.setCompletion(libraryKey: libraryKey, id: id, completed: completed,
        root: DayPlanWidgetFiles.container())
    } catch let failure as DayPlanWidgetFailure {
      NSLog("Day Plan widget completion failed: %@", failure.rawValue)
      throw failure
    }
    NSLog("Day Plan widget completion persisted")
    return .result()
  }
}

@available(macOS 14, *)
struct MoveDayPlanIntent: AppIntent {
  static var title: LocalizedStringResource = "Другой день плана"
  static var isDiscoverable: Bool { false }

  @Parameter(title: "Библиотека") var libraryKey: String
  @Parameter(title: "Показать завтра") var tomorrow: Bool

  init() {}
  init(libraryKey: String, tomorrow: Bool) {
    self.libraryKey = libraryKey
    self.tomorrow = tomorrow
  }

  func perform() async throws -> some IntentResult {
    guard DayPlanWidgetFiles.snapshot()?.libraryKey == libraryKey else { return .result() }
    do {
      try DayPlanWidgetFiles.write(DayPlanNavigation(baseDay: DayPlanWidgetFiles.day(.now), tomorrow: tomorrow),
        to: DayPlanWidgetFiles.navigationFile(libraryKey))
    } catch { NSLog("Day Plan widget navigation failed: %@", error.localizedDescription) }
    return .result()
  }
}

@available(macOS 14, *)
struct DecideDayPlanCarryIntent: AppIntent {
  static var title: LocalizedStringResource = "Перенос вчерашних дел"
  static var isDiscoverable: Bool { false }

  @Parameter(title: "Библиотека") var libraryKey: String
  @Parameter(title: "День") var shownDay: String
  @Parameter(title: "Перенести") var accept: Bool

  init() {}
  init(libraryKey: String, day: String, accept: Bool) {
    self.libraryKey = libraryKey
    self.shownDay = day
    self.accept = accept
  }

  func perform() async throws -> some IntentResult {
    guard let days = DayPlanCarry.days(at: .now), days.today == shownDay,
      let snapshot = DayPlanWidgetFiles.snapshot(), snapshot.libraryKey == libraryKey,
      let folder = DayPlanWidgetFiles.carryFolder(libraryKey),
      DayPlanCarryFiles.decision(in: folder, day: shownDay) == nil else { return .result() }
    let tasks = DayPlanWidgetFiles.effectiveTasks(snapshot, carry: DayPlanCarryFiles.decisions(in: folder))
    let ids = accept ? DayPlanCarry.pendingIDs(tasks, yesterday: days.yesterday) : []
    try DayPlanCarryFiles.record(.init(id: UUID(), fromDay: days.yesterday, toDay: days.today, taskIDs: ids), in: folder)
    WidgetCenter.shared.reloadTimelines(ofKind: "SimpleNotesDayPlan")
    return .result()
  }
}
