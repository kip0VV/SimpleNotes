import Cocoa
import EventKit

struct NoteCalendarChoice: Equatable {
  let id: String
  let title: String
}
enum NoteCalendarAuthorization { case notDetermined, authorized, limited, denied }
struct NoteCalendarEvent: Codable, Equatable {
  var identifier: String?
  var calendarID: String
  var title: String
  var body: String
  var start: Date
  var end: Date
  var allDay: Bool
  var noteURL: URL
}

protocol NoteCalendarBackend: AnyObject {
  var authorization: NoteCalendarAuthorization { get }
  func requestAccess(_ completion: @escaping (Bool, Error?) -> Void)
  func calendars() -> [NoteCalendarChoice]
  func event(identifier: String) -> NoteCalendarEvent?
  func save(_ event: NoteCalendarEvent) throws -> NoteCalendarEvent
  func remove(identifier: String) throws
}

enum NoteCalendarError: LocalizedError {
  case message(String)
  var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}

final class SystemNoteCalendar: NoteCalendarBackend {
  private let store = EKEventStore()
  var authorization: NoteCalendarAuthorization {
    let value = EKEventStore.authorizationStatus(for: .event)
    if #available(macOS 14, *) {
      if value == .fullAccess { return .authorized }
      if value == .writeOnly { return .limited }
    } else if value == .authorized { return .authorized }
    return value == .notDetermined ? .notDetermined : .denied
  }
  func requestAccess(_ completion: @escaping (Bool, Error?) -> Void) {
    let finish: (Bool, Error?) -> Void = { allowed, error in
      DispatchQueue.main.async { completion(allowed, error) }
    }
    if #available(macOS 14, *) { store.requestFullAccessToEvents(completion: finish) }
    else { store.requestAccess(to: .event, completion: finish) }
  }
  func calendars() -> [NoteCalendarChoice] {
    guard authorization == .authorized else { return [] }
    let defaultID = store.defaultCalendarForNewEvents?.calendarIdentifier
    return store.calendars(for: .event).filter(\.allowsContentModifications)
      .sorted { lhs, rhs in
        if (lhs.calendarIdentifier == defaultID) != (rhs.calendarIdentifier == defaultID) {
          return lhs.calendarIdentifier == defaultID
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
      }.map { NoteCalendarChoice(id: $0.calendarIdentifier, title: $0.title + " · " + $0.source.title) }
  }
  func event(identifier: String) -> NoteCalendarEvent? {
    guard authorization == .authorized, let event = store.event(withIdentifier: identifier) else { return nil }
    return NoteCalendarEvent(identifier: event.eventIdentifier, calendarID: event.calendar.calendarIdentifier,
      title: event.title ?? "", body: event.notes ?? "", start: event.startDate, end: event.endDate,
      allDay: event.isAllDay, noteURL: event.url ?? URL(string: "simplenotes://note")!)
  }
  func save(_ value: NoteCalendarEvent) throws -> NoteCalendarEvent {
    guard authorization == .authorized else { throw NoteCalendarError.message("Нет доступа к календарю. Проверь разрешение в настройках SimpleNotes.") }
    let event: EKEvent
    if let identifier = value.identifier {
      guard let existing = store.event(withIdentifier: identifier) else {
        throw NoteCalendarError.message("Событие удалено из календаря. Открой «В календарь», чтобы создать новое.")
      }
      event = existing
    } else { event = EKEvent(eventStore: store) }
    guard let calendar = store.calendar(withIdentifier: value.calendarID), calendar.allowsContentModifications else {
      throw NoteCalendarError.message("Выбранный календарь недоступен для записи. Выбери другой календарь.")
    }
    event.calendar = calendar
    event.title = value.title
    event.notes = value.body
    event.startDate = value.start
    event.endDate = value.end
    event.isAllDay = value.allDay
    event.url = value.noteURL
    try store.save(event, span: .thisEvent, commit: true)
    var result = value
    result.identifier = event.eventIdentifier
    return result
  }
  func remove(identifier: String) throws {
    guard authorization == .authorized else { throw NoteCalendarError.message("Нет доступа к календарю.") }
    guard let event = store.event(withIdentifier: identifier) else { return }
    try store.remove(event, span: .thisEvent, commit: true)
  }
}

struct NoteCalendarLink: Codable, Equatable {
  var event: NoteCalendarEvent
  /// Last content written by SimpleNotes. External calendar edits are not pulled into the note.
  var noteTitle: String
  var noteBody: String
}

enum NoteCalendarText {
  static func readable(_ markdown: String) -> String {
    var text = markdown
    let substitutions = [
      (#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
      (#"\[([^\]]+)\]\(([^)]+)\)"#, "$1 ($2)"),
      (#"(?m)^\s{0,3}#{1,6}\s+"#, ""),
      (#"(?m)^\s*>\s?"#, ""),
      (#"(?m)^\s*[-*+]\s+\[x\]\s*"#, "✓ "),
      (#"(?m)^\s*[-*+]\s+\[ \]\s*"#, "☐ "),
      (#"(?m)^\s*```[^\n]*\n?"#, ""),
      (#"\*\*([^*]+)\*\*|__([^_]+)__"#, "$1$2"),
      (#"`([^`]+)`"#, "$1"),
    ]
    for (pattern, replacement) in substitutions {
      text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  static func eventTitle(_ title: String) -> String {
    let value = readable(title).components(separatedBy: .newlines).joined(separator: " ")
    return value.isEmpty ? "Заметка SimpleNotes" : String(value.prefix(200))
  }
  static func eventBody(_ body: String, path: String) -> String {
    let text = readable(body)
    let excerpt = String(text.prefix(12_000)) + (text.count > 12_000 ? "\n…Полный текст — в заметке." : "")
    return "Заметка из SimpleNotes\n\n" + excerpt + "\n\nЗаметка: " + path + "\nОткрой ссылку события, чтобы вернуться к заметке."
  }
  static func link(root: URL, path: String) -> URL {
    var components = URLComponents()
    components.scheme = "simplenotes"
    components.host = "note"
    components.queryItems = [URLQueryItem(name: "library", value: root.standardizedFileURL.path), URLQueryItem(name: "path", value: path)]
    return components.url!
  }
  static func destination(_ link: URL) -> (URL, String)? {
    guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
      parts.scheme?.lowercased() == "simplenotes", parts.host == "note",
      let library = parts.queryItems?.first(where: { $0.name == "library" })?.value,
      let path = parts.queryItems?.first(where: { $0.name == "path" })?.value,
      library.hasPrefix("/"), !path.isEmpty, !path.hasPrefix("/"),
      !path.components(separatedBy: "/").contains("..") else { return nil }
    let root = URL(fileURLWithPath: library, isDirectory: true).standardizedFileURL
    let target = root.appendingPathComponent(path).standardizedFileURL
    guard target.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
      ["md", "markdown", "txt"].contains(target.pathExtension.lowercased()) else { return nil }
    return (root, path)
  }
}
