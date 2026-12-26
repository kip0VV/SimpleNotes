import Foundation

// These types are shared by the host and WidgetKit. The host owns the plan;
// the widget writes one immutable decision for each local calendar day.
protocol DayPlanCarryItem {
  var id: UUID { get }
  var day: String { get set }
  var completed: Bool { get }
  var appliedWidgetCarryDay: String? { get set }
}

struct DayPlanCarryDecision: Codable, Equatable {
  let id: UUID
  let fromDay: String
  let toDay: String
  let taskIDs: [UUID] // Empty means dismissed (no task changes).
}

enum DayPlanCarry {
  static func days(at date: Date, calendar: Calendar = .current) -> (yesterday: String, today: String)? {
    guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: date)) else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    return (formatter.string(from: yesterday), formatter.string(from: date))
  }

  static func pendingIDs<Item: DayPlanCarryItem>(_ tasks: [Item], yesterday: String) -> [UUID] {
    tasks.filter { $0.day == yesterday && !$0.completed }.map(\.id)
  }

  static func applied<Item: DayPlanCarryItem>(_ decisions: [DayPlanCarryDecision], to tasks: [Item]) -> [Item] {
    var result = tasks
    for decision in decisions.sorted(by: { $0.toDay < $1.toDay }) where !decision.taskIDs.isEmpty {
      let ids = Set(decision.taskIDs)
      var carried: [Item] = []
      result.removeAll { task in
        guard task.day == decision.fromDay, ids.contains(task.id), task.appliedWidgetCarryDay.map({ $0 < decision.toDay }) ?? true else { return false }
        var updated = task
        updated.day = decision.toDay
        updated.appliedWidgetCarryDay = decision.toDay
        carried.append(updated)
        return true
      }
      result.append(contentsOf: carried)
    }
    return result
  }
}

enum DayPlanCarryFiles {
  static func decision(in folder: URL, day: String) -> DayPlanCarryDecision? {
    let url = folder.appendingPathComponent(day + ".json")
    guard let data = try? Data(contentsOf: url),
          let item = try? JSONDecoder().decode(DayPlanCarryDecision.self, from: data),
          item.toDay == day, item.fromDay < item.toDay else { return nil }
    return item
  }

  static func decisions(in folder: URL) -> [DayPlanCarryDecision] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles])) ?? []
    return files.filter { $0.pathExtension == "json" }
      .compactMap { decision(in: folder, day: $0.deletingPathExtension().lastPathComponent) }
  }

  // A cross-process, no-overwrite publish: a late second tap cannot change
  // today's answer and the host never reads a partially written decision.
  static func record(_ decision: DayPlanCarryDecision, in folder: URL) throws {
    let manager = FileManager.default
    let final = folder.appendingPathComponent(decision.toDay + ".json")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let staging = folder.appendingPathComponent("." + UUID().uuidString)
    defer { try? manager.removeItem(at: staging) }
    try JSONEncoder().encode(decision).write(to: staging)
    do { try manager.linkItem(at: staging, to: final) }
    catch {
      guard self.decision(in: folder, day: decision.toDay) != nil else { throw error }
    }
  }
}
