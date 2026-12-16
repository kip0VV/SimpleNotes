import WidgetKit
import SwiftUI

private struct WidgetCard: Decodable, Identifiable {
  let id: String
  let day: String
  let text: String
  let completed: Bool
  let priority: Int?
  let x: Double?
  let y: Double?
  let width: Double?
  let height: Double?
  var tint: Color {
    switch priority {
    case 3: return .red
    case 2: return .orange
    case 1: return .blue
    default: return .purple
    }
  }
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
    return BoardEntry(date: .now, cards: cards.filter { !$0.completed }.sorted { $0.day == $1.day ? ($0.priority ?? 0) > ($1.priority ?? 0) : $0.day < $1.day })
  }
}
private struct BoardWidgetView: View {
  let entry: BoardEntry
  let canvas: Bool
  @Environment(\.widgetFamily) private var family

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(canvas ? "Полотно" : "По датам", systemImage: canvas ? "square.grid.2x2" : "calendar")
          .font(.subheadline.bold()).lineLimit(1)
        Spacer()
        Text(String(entry.cards.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      if entry.cards.isEmpty {
        Text("Нет активных карточек").font(.caption).foregroundStyle(.secondary)
        Spacer()
      } else {
        GeometryReader { proxy in
          if canvas { board(proxy.size) } else { agenda(proxy.size) }
        }
      }
    }
    .containerBackground(.background, for: .widget)
  }

  private func agenda(_ size: CGSize) -> some View {
    let small = family == .systemSmall
    let count = max(1, Int(size.height / (small ? 44 : 32)))
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(entry.cards.prefix(count))) { card in
        let layout = small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
          Text(card.dateLabel).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .frame(width: small ? nil : 86, alignment: .leading)
          Text(card.text).font(.system(size: 13)).lineLimit(1)
        }
        .padding(.leading, 9)
        .overlay(alignment: .leading) { Capsule().fill(card.tint).frame(width: 3) }
        .frame(height: size.height / CGFloat(count), alignment: .center)
      }
    }
  }

  private func board(_ size: CGSize) -> some View {
    let cards = entry.cards.sorted {
      ($0.y ?? 0, $0.x ?? 0) < ($1.y ?? 0, $1.x ?? 0)
    }
    let anchor = cards.first
    let originX = anchor?.x ?? 0
    let originY = anchor?.y ?? 0
    let scale = min(size.width / (family == .systemSmall ? 214 : 450),
                    size.height / (family == .systemLarge ? 398 : 188))
    return ZStack(alignment: .topLeading) {
      Color.clear
      ForEach(cards.filter { card in
        let frame = tile(card, originX, originY, scale)
        return frame.intersection(CGRect(origin: .zero, size: size)).width >= 50 &&
          frame.intersection(CGRect(origin: .zero, size: size)).height >= 38
      }) { card in
        let frame = tile(card, originX, originY, scale)
        VStack(alignment: .leading, spacing: 4) {
          Capsule().fill(card.tint).frame(height: 3)
          Text(card.dateLabel).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
          Text(card.text).font(.system(size: min(17, max(11, card.textSize * scale))))
            .lineLimit(max(1, Int((frame.height - 36) / 15)))
          Spacer(minLength: 0)
        }
        .padding(7).frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .background(.background).background(card.tint.opacity(0.1))
        .overlay(card.tint.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .offset(x: frame.minX, y: frame.minY)
      }
    }.frame(width: size.width, height: size.height).clipped()
  }

  private func tile(_ card: WidgetCard, _ x: Double, _ y: Double, _ zoom: Double) -> CGRect {
    let factor = min(2, max(0.65, card.scale ?? 1))
    return CGRect(x: ((card.x ?? 0) - x) * zoom, y: ((card.y ?? 0) - y) * zoom,
      width: min(1000, max(150, card.width ?? 214 * factor)) * zoom,
      height: min(1000, max(110, card.height ?? 188 * factor)) * zoom)
  }
}

private struct DatesWidget: Widget {
  init() { canvas = false }
  init(canvas: Bool) { self.canvas = canvas }
  let canvas: Bool
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: canvas ? "SimpleNotesCanvas" : "SimpleNotesDateBoard", provider: BoardProvider()) { entry in
      BoardWidgetView(entry: entry, canvas: canvas)
    }
    .configurationDisplayName(canvas ? "Полотно дат" : "Список по датам")
    .description(canvas ? "Карточки в порядке расположения на полотне." : "Активные дела по дате и приоритету.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

@main
struct SimpleNotesWidgets: WidgetBundle {
  var body: some Widget {
    DatesWidget(canvas: false)
    DatesWidget(canvas: true)
  }
}
