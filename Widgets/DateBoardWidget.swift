import WidgetKit
import SwiftUI

private struct WidgetCard: Decodable, Identifiable {
  let id: String
  let day: String
  let text: String
  let completed: Bool
  let scale: Double?
  let fontSize: Double?
  var textSize: Double { min(26, max(11, fontSize ?? 13 * (scale ?? 1))) }
  var dateLabel: String {
    let input = DateFormatter(); input.locale = Locale(identifier: "en_US_POSIX"); input.dateFormat = "yyyy-MM-dd"
    guard let date = input.date(from: day) else { return day }
    let output = DateFormatter(); output.locale = Locale(identifier: "ru_RU"); output.dateFormat = "d MMMM"
    return output.string(from: date)
  }
}
struct BoardEntry: TimelineEntry {
  let date: Date
  fileprivate let cards: [WidgetCard]
}
struct BoardProvider: TimelineProvider {
  func placeholder(in context: Context) -> BoardEntry { BoardEntry(date: .now, cards: []) }
  func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) { completion(load()) }
  func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
    completion(Timeline(entries: [load()], policy: .after(.now.addingTimeInterval(900))))
  }
  private func load() -> BoardEntry {
    let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bundle.main.object(forInfoDictionaryKey: "SimpleNotesAppGroup") as? String ?? "group.io.github.kip0vv.SimpleNotes")
    let cards = root.flatMap { try? Data(contentsOf: $0.appendingPathComponent("date-board.json")) }
      .flatMap { try? JSONDecoder().decode([WidgetCard].self, from: $0) } ?? []
    return BoardEntry(date: .now, cards: cards.filter { !$0.completed }.sorted { $0.day < $1.day })
  }
}
struct BoardWidgetView: View {
  let entry: BoardEntry
  @Environment(\.widgetFamily) private var family
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Полотно дат").font(.headline)
      if entry.cards.isEmpty { Text("Добавь дату в SimpleNotes").foregroundStyle(.secondary) }
      ForEach(Array(entry.cards.prefix(family == .systemSmall ? 2 : 5))) { card in
        HStack(alignment: .top, spacing: 8) {
          RoundedRectangle(cornerRadius: 2).fill(Color.purple.opacity(0.6)).frame(width: 3)
          VStack(alignment: .leading, spacing: 3) {
            Text(card.dateLabel).font(.caption).foregroundStyle(.secondary)
            Text(card.text).font(.system(size: card.textSize)).lineLimit(2)
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .containerBackground(.background, for: .widget)
  }
}
@main
struct SimpleNotesDateBoardWidget: Widget {
  let kind = "SimpleNotesDateBoard"
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: BoardProvider()) { entry in BoardWidgetView(entry: entry) }
      .configurationDisplayName("Полотно дат")
      .description("Ближайшие дела из SimpleNotes, с учётом их приоритета.")
      .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
