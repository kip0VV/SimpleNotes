import Foundation
import WidgetKit

enum WidgetBoardBridge {
  static var group: String { Bundle.main.object(forInfoDictionaryKey: "SimpleNotesAppGroup") as? String ?? "group.io.github.kip0vv.SimpleNotes" }
  static var available: Bool {
    guard let extensions = Bundle.main.builtInPlugInsURL,
      FileManager.default.fileExists(atPath: extensions.appendingPathComponent("SimpleNotesDateBoard.appex").path) else { return false }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
  }
  static func publish(_ cards: [DateBoardCard]) {
    guard UserDefaults.standard.bool(forKey: "widgetEnabled"), let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
      let data = try? JSONEncoder().encode(cards) else { return }
    do {
      try data.write(to: directory.appendingPathComponent("date-board.json"), options: .atomic)
      WidgetCenter.shared.reloadTimelines(ofKind: "SimpleNotesDateBoard")
      WidgetCenter.shared.reloadTimelines(ofKind: "SimpleNotesCanvas")
    } catch { NSLog("Widget snapshot: %@", error.localizedDescription) }
  }
}
