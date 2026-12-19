import AppIntents
import AppKit
import WidgetKit
import Security
import SwiftUI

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

private enum WidgetPriority: Int {
  case low = 1, medium, high

  var tint: Color {
    switch self {
    case .low: return Color(nsColor: .systemBlue)
    case .medium: return Color(nsColor: .systemOrange)
    case .high: return Color(nsColor: .systemRed)
    }
  }

  var symbol: String {
    switch self {
    case .low: return "arrow.down"
    case .medium: return "minus"
    case .high: return "exclamationmark"
    }
  }

  var label: String {
    switch self {
    case .low: return "Низкий приоритет"
    case .medium: return "Средний приоритет"
    case .high: return "Высокий приоритет"
    }
  }
}

private struct WidgetPriorityMark: View {
  let priority: Int?
  var fullColorTint: Color? = nil
  @Environment(\.widgetRenderingMode) private var renderingMode

  var body: some View {
    if let value = WidgetPriority(rawValue: priority ?? 0) {
      Image(systemName: value.symbol)
        .font(.system(size: 10, weight: .semibold))
        .frame(width: 14, height: 14)
        .foregroundStyle(renderingMode == .fullColor ? (fullColorTint ?? value.tint) : Color.primary)
        .accessibilityLabel(value.label)
    }
  }
}

private func widgetContainer() -> URL? {
  let group = simpleNotesSignedAppGroup()
  return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
}

private func widgetSnapshot<Value: Decodable>(_ name: String, as type: Value.Type) -> Value? {
  guard let root = widgetContainer(),
    let data = try? Data(contentsOf: root.appendingPathComponent(name)) else { return nil }
  return try? JSONDecoder().decode(type, from: data)
}

private struct SimpleNotesWidgetBackground: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  func body(content: Content) -> some View {
    content.containerBackground(for: .widget) {
      Color(white: colorScheme == .dark ? 0.13 : 0.96)
    }
  }
}
private extension View {
  func simpleNotesWidgetBackground() -> some View { modifier(SimpleNotesWidgetBackground()) }
}

// One neutral card surface across the widget family; color is reserved for status.
private enum RowPalette {
  static func surface(_ dark: Bool) -> Color {
    Color(.sRGB, red: dark ? 36/255 : 247/255, green: dark ? 36/255 : 248/255, blue: dark ? 39/255 : 250/255, opacity: 1)
  }
  static func edge(_ dark: Bool) -> Color {
    Color(.sRGB, red: dark ? 53/255 : 222/255, green: dark ? 53/255 : 225/255, blue: dark ? 58/255 : 232/255, opacity: 1)
  }
}
private struct WidgetCardSurface: View {
  var radius: CGFloat = 8
  var scale: CGFloat = 1
  var canvasColor: Color? = nil
  var canvasEdge: Color? = nil
  var fillOpacity: Double = 1
  var highlight: Color? = nil
  @Environment(\.colorScheme) private var scheme
  @Environment(\.widgetRenderingMode) private var mode

  var body: some View {
    let dark = scheme == .dark
    let shape = RoundedRectangle(cornerRadius: radius)
    let fill = mode == .fullColor
      ? canvasColor ?? RowPalette.surface(dark)
      : Color.primary.opacity(0.12)
    let edge = mode == .fullColor
      ? canvasEdge ?? RowPalette.edge(dark)
      : Color.primary.opacity(0.25)
    return ZStack {
      shape.fill(fill.opacity(fillOpacity))
        .shadow(color: .black.opacity(dark ? 0.24 : 0.08), radius: max(1, 2 * scale), y: max(1, 1.5 * scale))
      shape.strokeBorder(highlight?.opacity(0.65) ?? edge, lineWidth: max(0.5, scale))
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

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
  let priorityTint: [Double]?
  var backgroundOpacity: Double? = nil
  func tint(dark: Bool) -> Color {
    if let c = priorityTint, c.count == 4, c.allSatisfy(\.isFinite) {
      return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c[3])
    }
    return WidgetPriority(rawValue: priority ?? 0)?.tint ?? (dark
      ? Color(.sRGB, red: 154 / 255, green: 133 / 255, blue: 232 / 255, opacity: 1)
      : Color(.sRGB, red: 73 / 255, green: 127 / 255, blue: 224 / 255, opacity: 1))
  }
  let scale: Double?
  let fontSize: Double?
  var canvasPalette: [[Double]]? = nil
  var displayScale: Double { min(2, max(0.65, scale ?? 1)) }
  var textSize: Double { min(48, max(10, fontSize ?? 13 * displayScale)) }

  func canvasColor(_ index: Int, fallback: Color) -> Color {
    guard let palette = canvasPalette, palette.indices.contains(index) else { return fallback }
    let c = palette[index]
    guard c.count == 3, c.allSatisfy(\.isFinite) else { return fallback }
    return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: 1)
  }
  private static let dayParser: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return formatter
  }()

  var dayDate: Date? {
    guard let result = Self.dayParser.date(from: day),
      Self.dayParser.string(from: result) == day else { return nil }
    return result
  }

  var dateLabel: String {
    guard let date = dayDate else { return day }
    let output = DateFormatter(); output.locale = Locale(identifier: "ru_RU"); output.dateFormat = "d MMMM"
    return output.string(from: date)
  }
  var weekdayLabel: String {
    guard let date = dayDate else { return "" }
    let output = DateFormatter(); output.locale = Locale(identifier: "ru_RU"); output.dateFormat = "EEEE · yyyy"
    return output.string(from: date)
  }

}
struct BoardEntry: TimelineEntry {
  let date: Date
  fileprivate let cards: [WidgetCard]
  var isPlaceholder = false
  var isGallerySample = false

  fileprivate var agendaCards: [WidgetCard] {
    cards.filter { !$0.completed }.sorted {
      $0.day == $1.day ? ($0.priority ?? 0) > ($1.priority ?? 0) : $0.day < $1.day
    }
  }

  fileprivate var nextEvent: (title: String, days: Int)? {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: date)
    return agendaCards.lazy.compactMap { card -> (title: String, days: Int)? in
      guard let day = card.dayDate,
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: day)).day,
        days >= 0 else { return nil }
      return (card.text, days)
    }.first
  }

  static var sample: BoardEntry {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    let titles = ["Забрать заказ", "Согласовать макет", "Записаться на курс", "Встреча с друзьями"]
    let cards = titles.enumerated().map { index, title in
      WidgetCard(id: String(index), day: formatter.string(from: Calendar.current.date(byAdding: .day, value: index, to: .now) ?? .now),
        text: title, completed: false, priority: [2, 3, 1, 0][index], x: Double(index % 2 * 230), y: Double(index / 2 * 204),
        width: 214, height: 188, priorityTint: nil, scale: 1, fontSize: 14)
    }
    return BoardEntry(date: .now, cards: cards, isGallerySample: true)
  }
}
struct BoardProvider: TimelineProvider {
  func placeholder(in context: Context) -> BoardEntry { BoardEntry(date: .now, cards: [], isPlaceholder: true) }
  func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) { completion(context.isPreview ? .sample : load()) }
  func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
    let now = Date()
    let calendar = Calendar.current
    let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(900)
    let today = load()
    let tomorrow = BoardEntry(date: nextDay, cards: today.cards)
    completion(Timeline(entries: [today, tomorrow], policy: .after(min(nextDay, now.addingTimeInterval(900)))))
  }
  private func load() -> BoardEntry {
    let cards = widgetSnapshot("date-board.json", as: [WidgetCard].self) ?? []
    return BoardEntry(date: .now, cards: cards)
  }
}
private struct CompactDateAgenda: View {
  let cards: [WidgetCard]
  let fullColor: Bool
  let dark: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(cards.prefix(3))) { card in
        let tint = fullColor ? card.tint(dark: dark) : Color.secondary
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 4) {
            Text(card.dateLabel).font(.system(size: 10, weight: .medium))
              .foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 1)
            if let priority = WidgetPriority(rawValue: card.priority ?? 0) {
              Image(systemName: priority.symbol)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityLabel(priority.label)
            }
          }
          Text(card.text).font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 9)
        .padding(.trailing, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 39, alignment: .center)
        .overlay(alignment: .leading) {
          Capsule().fill(tint).frame(width: 2, height: 28)
        }
        .accessibilityElement(children: .contain)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct BoardWidgetView: View {
  let entry: BoardEntry
  let canvas: Bool
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.colorScheme) private var colorScheme

  private func tint(_ card: WidgetCard) -> Color { card.tint(dark: colorScheme == .dark) }

  var body: some View {
    let compactList = !canvas && family == .systemSmall
    VStack(alignment: .leading, spacing: compactList ? 0 : 8) {
      if !compactList {
        heading
      }
      if entry.isPlaceholder {
        VStack(alignment: .leading, spacing: 9) {
          RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.18)).frame(width: 84, height: 7)
          RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.13)).frame(width: 62, height: 7)
        }
        .accessibilityHidden(true)
        Spacer(minLength: 0)
      } else if (canvas ? entry.cards : entry.agendaCards).isEmpty {
        Text("Нет активных карточек").font(.caption).foregroundStyle(.secondary)
        Spacer()
      } else if compactList {
        CompactDateAgenda(cards: entry.agendaCards, fullColor: renderingMode == .fullColor, dark: colorScheme == .dark)
      } else if entry.isGallerySample {
        if canvas { galleryCanvas } else { galleryAgenda }
      } else {
        GeometryReader { proxy in
          if canvas { board(proxy.size) } else { agenda(proxy.size) }
        }
      }
    }
    .widgetURL(URL(string: "simplenotes://date-board"))
    .simpleNotesWidgetBackground()
  }

  private var heading: some View {
      HStack(spacing: 6) {
        Image(systemName: canvas ? "square.grid.2x2" : "calendar")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .accessibilityLabel(canvas ? "Полотно дат" : "Список по датам")
        if canvas, let upcoming = entry.nextEvent {
          let when = countdown(upcoming.days)
          HStack(spacing: 4) {
            Text(when).fixedSize()
            if family != .systemSmall {
              Text("·").accessibilityHidden(true)
              Text(upcoming.title).lineLimit(1)
            }
          }
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .accessibilityLabel("\(when): \(upcoming.title)")
        }
        Spacer(minLength: 0)
        if !entry.isPlaceholder {
          Text(String((canvas ? entry.cards : entry.agendaCards).count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
  }

  private func countdown(_ days: Int) -> String {
    if days == 0 { return "Сегодня" }
    if days == 1 { return "Завтра" }
    let lastTwo = days % 100, last = days % 10
    let unit = (11...14).contains(lastTwo) ? "дней" : last == 1 ? "день" : (2...4).contains(last) ? "дня" : "дней"
    return "Через \(days) \(unit)"
  }

  private var galleryCanvas: some View {
    let limit = family == .systemSmall ? 1 : family == .systemMedium ? 2 : 4
    return GeometryReader { proxy in
      board(proxy.size, cards: Array(entry.cards.prefix(limit)))
    }
  }

  private var galleryAgenda: some View {
    let small = family == .systemSmall
    let count = small ? 1 : family == .systemMedium ? 2 : 4
    return VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(entry.agendaCards.prefix(count))) { card in
        agendaLine(card, small: small)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func canvasCard(_ card: WidgetCard, frame: CGRect, zoom: CGFloat) -> some View {
    let dark = colorScheme == .dark
    let fullColor = renderingMode == .fullColor
    let label = fullColor ? card.canvasColor(2, fallback: .primary) : .primary
    let muted = fullColor ? card.canvasColor(3, fallback: .secondary) : .secondary
    let accent = card.completed || !fullColor ? Color.secondary : tint(card)
    let width = max(0, frame.width - 28 * zoom)
    let height = max(0, frame.height - 73 * zoom)
    return ZStack(alignment: .topLeading) {
      WidgetCardSurface(radius: max(1, 12 * zoom), scale: zoom,
        canvasColor: card.canvasColor(0, fallback: RowPalette.surface(dark)),
        canvasEdge: card.canvasColor(1, fallback: RowPalette.edge(dark)),
        fillOpacity: card.backgroundOpacity.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 1)
      Rectangle().fill(accent).frame(width: max(0, frame.width - 24 * zoom), height: max(1, 3 * zoom))
        .offset(x: 12 * zoom)
      if zoom >= 0.28 && width >= 12 {
        HStack(spacing: 4 * zoom) {
          if !card.completed, let priority = WidgetPriority(rawValue: card.priority ?? 0) {
            Image(systemName: priority.symbol).font(.system(size: 11 * zoom, weight: .semibold))
              .foregroundStyle(accent).accessibilityLabel(priority.label)
          }
          Text(card.dateLabel).font(.system(size: 17 * zoom, weight: .semibold))
            .lineLimit(1).foregroundStyle(label)
        }
        .frame(width: width, height: 24 * zoom, alignment: .leading)
        .clipped().offset(x: 14 * zoom, y: 12 * zoom)
        if zoom >= 0.44 {
          Text(card.weekdayLabel).font(.system(size: 10 * zoom))
            .foregroundStyle(muted).lineLimit(1)
            .frame(width: width, height: 16 * zoom, alignment: .leading)
            .clipped().offset(x: 14 * zoom, y: 36 * zoom)
        }
        Text(card.text).font(.system(size: card.textSize * zoom))
          .foregroundStyle(card.completed ? muted : label)
          .fixedSize(horizontal: false, vertical: true)
          .frame(width: width, alignment: .topLeading)
          .frame(height: height, alignment: .topLeading)
          .clipped().offset(x: 14 * zoom, y: 61 * zoom)
      }
    }
    .frame(width: frame.width, height: frame.height, alignment: .topLeading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(card.dateLabel): \(card.text)")
  }

  private func agenda(_ size: CGSize) -> some View {
    let small = family == .systemSmall
    let count = Int(min(24, max(1, size.height / (small ? 44 : 32))))
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(entry.agendaCards.prefix(count))) { card in
        agendaLine(card, small: small)
        .frame(height: size.height / CGFloat(count), alignment: .center)
      }
    }
  }

  private func agendaLine(_ card: WidgetCard, small: Bool) -> some View {
    let layout = small ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      Text(card.dateLabel).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        .frame(width: small ? nil : 86, alignment: .leading)
      HStack(spacing: 3) {
        WidgetPriorityMark(priority: card.priority, fullColorTint: tint(card))
        Text(card.text).font(.system(size: 13)).lineLimit(1)
      }
    }
    .padding(.leading, 9)
    .overlay(alignment: .leading) {
      Capsule().fill(renderingMode == .fullColor ? tint(card) : Color.secondary).frame(width: 3)
    }
  }

  private func board(_ size: CGSize, cards: [WidgetCard]? = nil) -> some View {
    let valid = size.width.isFinite && size.height.isFinite && size.width > 1 && size.height > 1
    let viewport = valid ? CGRect(origin: .zero, size: size) : CGRect(x: 0, y: 0, width: 1, height: 1)
    let layout = valid ? fittedFrames(Array((cards ?? entry.cards).prefix(400)), in: viewport) : nil
    return Group {
      if let layout {
        ZStack(alignment: .topLeading) {
          Color.clear
          // The snapshot is in the app's paint order, unlike the sorted date list.
          ForEach(layout.frames, id: \.card.id) { item in
            canvasCard(item.card, frame: item.frame, zoom: layout.zoom)
              .offset(x: item.frame.minX, y: item.frame.minY)
          }
        }
        .frame(width: viewport.width, height: viewport.height).clipped()
      } else {
        agenda(viewport.size)
      }
    }
  }

  private func fittedFrames(_ cards: [WidgetCard], in viewport: CGRect)
    -> (zoom: CGFloat, frames: [(card: WidgetCard, frame: CGRect)])?
  {
    let available = viewport.insetBy(dx: 2, dy: 2)
    guard available.width >= 4, available.height >= 4 else { return nil }
    let entries: [(card: WidgetCard, frame: CGRect)] = cards.enumerated().compactMap { index, card in
      let x = card.x ?? Double(index % 2) * 230
      let y = card.y ?? Double(index / 2) * 204
      guard [x, y].allSatisfy(\.isFinite), abs(x) < 1_000_000, abs(y) < 1_000_000 else { return nil }
      return (card, CGRect(x: x, y: y,
        width: min(1000, max(150, card.width ?? 214 * card.displayScale)),
        height: min(1000, max(110, card.height ?? 188 * card.displayScale))))
    }
    guard let first = entries.first else { return nil }
    let bounds = entries.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    let zoom = min(1, available.width / bounds.width, available.height / bounds.height)
    guard zoom.isFinite, zoom > 0 else { return nil }
    let originX = available.midX - bounds.width * zoom / 2
    let originY = available.midY - bounds.height * zoom / 2
    return (zoom, entries.map { item in
      (item.card, CGRect(x: originX + (item.frame.minX - bounds.minX) * zoom,
        y: originY + (item.frame.minY - bounds.minY) * zoom,
        width: item.frame.width * zoom, height: item.frame.height * zoom))
    })
  }

}

struct DateListWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SimpleNotesDateBoard", provider: BoardProvider()) { entry in
      BoardWidgetView(entry: entry, canvas: false)
    }
    .configurationDisplayName("Список по датам")
    .description("Активные дела по дате и приоритету.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

struct DateCanvasWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SimpleNotesCanvas", provider: BoardProvider()) { entry in
      BoardWidgetView(entry: entry, canvas: true)
    }
    .configurationDisplayName("Полотно дат")
    .description("Карточки с их расположением на полотне.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

private struct FavoriteNote: Decodable, Identifiable {
  let id: String
  let title: String

  var url: URL {
    var parts = URLComponents()
    parts.scheme = "simplenotes"
    parts.host = "favorite"
    parts.queryItems = [URLQueryItem(name: "id", value: id)]
    return parts.url ?? URL(string: "simplenotes://favorites")!
  }
}

private struct FavoritesEntry: TimelineEntry {
  let date: Date
  let notes: [FavoriteNote]

  static let sample = FavoritesEntry(date: .now, notes: [
    FavoriteNote(id: "Идеи.md", title: "Идеи"),
    FavoriteNote(id: "Сессия.md", title: "Сессия"),
    FavoriteNote(id: "Прочитать.md", title: "Прочитать")
  ])
}

private struct FavoritesProvider: TimelineProvider {
  func placeholder(in context: Context) -> FavoritesEntry { .sample }
  func getSnapshot(in context: Context, completion: @escaping (FavoritesEntry) -> Void) {
    completion(context.isPreview ? .sample : load())
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<FavoritesEntry>) -> Void) {
    completion(Timeline(entries: [load()], policy: .after(.now.addingTimeInterval(900))))
  }
  private func load() -> FavoritesEntry {
    FavoritesEntry(date: .now, notes: widgetSnapshot("favorites.json", as: [FavoriteNote].self) ?? [])
  }
}

private struct FavoritesWidgetView: View {
  let entry: FavoritesEntry

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Избранное", systemImage: "star").font(.subheadline.bold()).lineLimit(1)
        Spacer()
        Text("\(entry.notes.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      if entry.notes.isEmpty {
        Text("Отметь заметку звёздочкой в библиотеке.").font(.caption).foregroundStyle(.secondary)
        Spacer(minLength: 0)
      } else {
        GeometryReader { area in
          let count = max(1, Int(area.size.height / 24))
          VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entry.notes.prefix(count))) { note in
              Link(destination: note.url) { row(note).contentShape(Rectangle()) }
                .buttonStyle(.plain)
            }
          }
        }
      }
    }
    .widgetURL(URL(string: "simplenotes://favorites"))
    .simpleNotesWidgetBackground()
  }

  private func row(_ note: FavoriteNote) -> some View {
    Label(note.title, systemImage: "note.text")
      .font(.system(size: 12)).lineLimit(1)
      .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
  }
}

private struct FavoritesWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SimpleNotesFavorites", provider: FavoritesProvider()) { entry in
      FavoritesWidgetView(entry: entry)
    }
    .configurationDisplayName("Избранные заметки")
    .description("Заметки, которые ты отметил звёздочкой в библиотеке.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

private struct WidgetDayTask: Decodable, Identifiable, DayPlanCarryItem {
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

  func taskTextColor(dark: Bool, fullColor: Bool) -> Color {
    let fallback = completed ? Color.secondary : Color.primary
    guard fullColor, let colors = textSwatches, colors.count == 2 else { return fallback }
    let rgb = colors[dark ? 1 : 0]
    guard rgb <= 0xFFFFFF else { return fallback }
    return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, opacity: completed ? 0.74 : 1)
  }

  var textSize: Double { min(18, max(10, fontSize ?? 12)) }
}

private struct DayPlanSnapshot: Decodable {
  let libraryKey: String
  let tasks: [WidgetDayTask]
}

private struct DayPlanCompletion: Codable {
  let generation: UUID
  let completed: Bool
}

private struct DayPlanNavigation: Codable {
  let baseDay: String
  let tomorrow: Bool
}

private enum DayPlanWidgetFiles {
  static func snapshot() -> DayPlanSnapshot? {
    widgetSnapshot("day-plan.json", as: DayPlanSnapshot.self)
  }

  private static func libraryDirectory(_ key: String, folder: String) -> URL? {
    guard key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      let root = widgetContainer() else { return nil }
    return root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(key, isDirectory: true)
  }

  static func completionFile(_ key: String, _ taskID: UUID) -> URL? {
    libraryDirectory(key, folder: "day-plan-completions")?.appendingPathComponent(taskID.uuidString + ".json")
  }

  static func carryFolder(_ key: String) -> URL? {
    libraryDirectory(key, folder: "day-plan-carry")
  }

  static func effectiveTasks(_ snapshot: DayPlanSnapshot, carry: [DayPlanCarryDecision]) -> [WidgetDayTask] {
    let updated = snapshot.tasks.map { original -> WidgetDayTask in
      var task = original
      if let edit = read(DayPlanCompletion.self, from: completionFile(snapshot.libraryKey, task.id)),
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
    guard let id = UUID(uuidString: taskID), let snapshot = DayPlanWidgetFiles.snapshot(),
      snapshot.libraryKey == libraryKey, snapshot.tasks.contains(where: { $0.id == id }) else { return .result() }
    do {
      try DayPlanWidgetFiles.write(DayPlanCompletion(generation: UUID(), completed: completed),
        to: DayPlanWidgetFiles.completionFile(libraryKey, id))
    } catch {
      // The timeline reloads from real disk state; never paint a successful nonpersisted mark.
      NSLog("Day Plan widget completion failed: %@", error.localizedDescription)
    }
    return .result()
  }
}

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
      try DayPlanWidgetFiles.write(DayPlanNavigation(baseDay: DayPlanEntry.day(.now), tomorrow: tomorrow),
        to: DayPlanWidgetFiles.navigationFile(libraryKey))
    } catch { NSLog("Day Plan widget navigation failed: %@", error.localizedDescription) }
    return .result()
  }
}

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

private struct DayPlanEntry: TimelineEntry {
  var date: Date
  let tasks: [WidgetDayTask]
  var isPlaceholder = false
  var libraryKey: String? = nil
  var shownDate: Date? = nil
  var showsTomorrow = false
  var carryCount = 0

  var url: URL? {
    var components = URLComponents()
    components.scheme = "simplenotes"
    components.host = "day-plan"
    components.queryItems = [URLQueryItem(name: "day", value: Self.day(shownDate ?? date))]
    return components.url
  }

  static func day(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
  }

  static let sample: DayPlanEntry = {
    let now = Date()
    return DayPlanEntry(date: now, tasks: [
      WidgetDayTask(id: UUID(), day: day(now), text: "Повторить дискретку", time: "09:30",
        completed: true, priority: 2, fontSize: nil),
      WidgetDayTask(id: UUID(), day: day(now), text: "Разобрать задачи", time: "12:00",
        completed: false, priority: 3, fontSize: nil),
      WidgetDayTask(id: UUID(), day: day(now), text: "Выйти на прогулку", time: "17:00",
        completed: false, priority: 1, fontSize: nil)
    ])
  }()
}

// A day-plan widget should not invent a "current" task out of untimed rows.
private enum DayPlanFocus {
  static let highlightDuration: TimeInterval = 15 * 60

  static func schedule(_ entry: DayPlanEntry, calendar: Calendar) -> [(id: UUID, start: Date)] {
    let day = calendar.startOfDay(for: entry.date)
    guard !entry.showsTomorrow,
          calendar.isDate(entry.shownDate ?? entry.date, inSameDayAs: day) else { return [] }
    return entry.tasks.compactMap { task in
      guard !task.completed, task.day == DayPlanEntry.day(entry.date) else { return nil }
      let parts = task.time.split(separator: ":", omittingEmptySubsequences: false)
      guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
            (0..<24).contains(hour), (0..<60).contains(minute),
            let start = calendar.nextDate(after: day.addingTimeInterval(-1),
              matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .strict,
              repeatedTimePolicy: .first),
            calendar.isDate(start, inSameDayAs: day) else { return nil }
      return (task.id, start)
    }
  }

  static func highlighted(_ schedule: [(id: UUID, start: Date)], at date: Date) -> UUID? {
    var latest: (id: UUID, start: Date)?
    for item in schedule where item.start <= date && date.timeIntervalSince(item.start) < highlightDuration {
      if latest.map({ item.start > $0.start }) ?? true { latest = item }
    }
    return latest?.id
  }

  static func transitions(_ schedule: [(id: UUID, start: Date)], after now: Date, before end: Date) -> [Date] {
    Set(schedule.flatMap { [$0.start, $0.start.addingTimeInterval(highlightDuration)] })
      .sorted().filter { point in
        point > now && point < end && highlighted(schedule, at: point) != highlighted(schedule, at: point.addingTimeInterval(-1))
      }
  }
}

private struct DayPlanProvider: TimelineProvider {
  func placeholder(in context: Context) -> DayPlanEntry {
    DayPlanEntry(date: .now, tasks: [], isPlaceholder: true)
  }
  func getSnapshot(in context: Context, completion: @escaping (DayPlanEntry) -> Void) {
    completion(context.isPreview ? .sample : entry(.now, snapshot: DayPlanWidgetFiles.snapshot()))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<DayPlanEntry>) -> Void) {
    let now = Date(), today = Calendar.current.startOfDay(for: now)
    let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(86_400)
    let snapshot = DayPlanWidgetFiles.snapshot()
    let current = entry(now, snapshot: snapshot)
    let schedule = DayPlanFocus.schedule(current, calendar: .current)
    let changes = DayPlanFocus.transitions(schedule, after: now, before: nextDay)
    let entries = [current] + changes.prefix(48).map { point in
      var copy = current
      copy.date = point
      return copy
    } + [entry(nextDay, snapshot: snapshot)]
    completion(Timeline(entries: entries, policy: .after(changes.dropFirst(48).first ?? nextDay)))
  }

  private func entry(_ date: Date, snapshot: DayPlanSnapshot?) -> DayPlanEntry {
    let library = snapshot?.libraryKey
    let baseDay = DayPlanEntry.day(date)
    let navigation = library.flatMap { DayPlanWidgetFiles.read(DayPlanNavigation.self,
      from: DayPlanWidgetFiles.navigationFile($0)) }
    let tomorrow = navigation?.baseDay == baseDay && navigation?.tomorrow == true
    let requested = tomorrow ? (Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date) : date
    let shownDay = DayPlanEntry.day(requested)
    let folder = library.flatMap(DayPlanWidgetFiles.carryFolder)
    let carry = folder.map(DayPlanCarryFiles.decisions) ?? []
    let all = snapshot.map { DayPlanWidgetFiles.effectiveTasks($0, carry: carry) }
      ?? widgetSnapshot("day-plan.json", as: [WidgetDayTask].self) ?? []
    // Keep the host's per-day slots, including manually placed untimed rows.
    // Any carried timed tasks join the chronological timed subsequence.
    let onDay = all.filter { $0.day == shownDay }
    let timings = onDay.enumerated().filter { !$0.element.time.isEmpty }
      .sorted { a, b in a.element.time == b.element.time ? a.offset < b.offset : a.element.time < b.element.time }
      .map(\.element)
    var orderedTimes = timings.makeIterator()
    let tasks = onDay.contains(where: { $0.manuallyOrdered == true })
      ? onDay.map { $0.time.isEmpty ? $0 : orderedTimes.next() ?? $0 }
      : (onDay.contains(where: { $0.appliedWidgetCarryDay == shownDay }) ? timings + onDay.filter { $0.time.isEmpty } : onDay)
    let count: Int
    if !tomorrow, folder != nil, let days = DayPlanCarry.days(at: date), !carry.contains(where: { $0.toDay == days.today }) {
      count = DayPlanCarry.pendingIDs(all, yesterday: days.yesterday).count
    } else { count = 0 }
    return DayPlanEntry(date: date, tasks: tasks, libraryKey: library, shownDate: requested, showsTomorrow: tomorrow,
      carryCount: count)
  }
}

private struct DayPlanWidgetView: View {
  let entry: DayPlanEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.colorScheme) private var colorScheme

  private var accent: Color {
    guard renderingMode == .fullColor else { return .primary }
    return colorScheme == .dark
      ? Color(.sRGB, red: 154 / 255, green: 133 / 255, blue: 232 / 255, opacity: 1)
      : Color(.sRGB, red: 73 / 255, green: 127 / 255, blue: 224 / 255, opacity: 1)
  }

  var body: some View {
    let complete = entry.tasks.filter(\.completed).count
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 4) {
        Label(entry.showsTomorrow ? "Завтра" : "Сегодня", systemImage: "checklist")
          .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.76)
          .invalidatableContent()
        Spacer(minLength: 0)
        if let libraryKey = entry.libraryKey {
          Button(intent: MoveDayPlanIntent(libraryKey: libraryKey, tomorrow: !entry.showsTomorrow)) {
            Image(systemName: entry.showsTomorrow ? "chevron.left" : "chevron.right")
              .font(.system(size: 10, weight: .semibold))
              .frame(width: 23, height: 22)
              .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(entry.showsTomorrow ? "Показать сегодня" : "Показать завтра")
        }
        if !entry.tasks.isEmpty {
          Text("\(complete)/\(entry.tasks.count)").font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(accent.opacity(0.13), in: Capsule())
            .accessibilityLabel("Выполнено \(complete) из \(entry.tasks.count)")
            .invalidatableContent()
        }
      }
      if entry.isPlaceholder {
        emptyCard(placeholder: true)
      } else if entry.tasks.isEmpty {
        emptyCard(placeholder: false)
      } else {
        ProgressView(value: Double(complete), total: Double(entry.tasks.count))
          .tint(accent).accessibilityHidden(true)
        GeometryReader { area in
          content(height: area.size.height, completed: complete)
        }
      }
      if entry.carryCount > 0, let libraryKey = entry.libraryKey, !entry.isPlaceholder, !entry.showsTomorrow {
        carryFooter(libraryKey)
      }
    }
    .widgetURL(entry.url)
    .simpleNotesWidgetBackground()
  }

  private func carryFooter(_ library: String) -> some View {
    let small = family == .systemSmall
    let day = DayPlanEntry.day(entry.date)
    let count = entry.carryCount
    let lastTwo = count % 100
    let unit = (11...14).contains(lastTwo) ? "дел" :
      count % 10 == 1 ? "дело" : (2...4).contains(count % 10) ? "дела" : "дел"
    let label = small ? "Со вчера: \(count)" : "Со вчера: \(count) \(unit)"
    return HStack(spacing: 3) {
      Text(label)
        .font(.system(size: small ? 9 : 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityLabel("Невыполненные дела со вчера: \(entry.carryCount)")
      Spacer(minLength: 0)
      Button(intent: DecideDayPlanCarryIntent(libraryKey: library, day: day, accept: true)) {
        Group {
          if small { Image(systemName: "arrow.turn.down.right") }
          else { Text("Перенести") }
        }
        .font(.system(size: 10, weight: .semibold))
        .padding(.horizontal, small ? 4 : 7)
        .frame(minWidth: 21, minHeight: 21)
        .foregroundStyle(accent)
        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityLabel("Перенести на сегодня")
      Button(intent: DecideDayPlanCarryIntent(libraryKey: library, day: day, accept: false)) {
        Image(systemName: "xmark")
          .font(.system(size: 9, weight: .semibold))
          .frame(width: 21, height: 21)
          .foregroundStyle(.secondary)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityLabel("Не предлагать перенос сегодня")
    }
    .padding(.leading, 6).padding(.trailing, 1).padding(.vertical, 1)
    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
  }

  private func emptyCard(placeholder: Bool) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      RoundedRectangle(cornerRadius: 2).fill(accent.opacity(0.8)).frame(width: 26, height: 3)
      if placeholder {
        RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.25)).frame(width: 75, height: 7)
        RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15)).frame(width: 52, height: 6)
      } else {
        Text(entry.showsTomorrow ? "Запиши дела на завтра" : "Запиши дела на сегодня").font(.system(size: family == .systemSmall ? 14 : 16, weight: .semibold))
          .lineLimit(2).minimumScaleFactor(0.82)
        Label("Открыть план", systemImage: "arrow.up.right").font(.caption2).foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(9)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    .accessibilityHidden(placeholder)
  }

  private func content(height: CGFloat, completed: Int) -> some View {
    let small = family == .systemSmall
    let active = DayPlanFocus.highlighted(DayPlanFocus.schedule(entry, calendar: .current), at: entry.date)
    let rowHeight: CGFloat = small ? 24 : family == .systemLarge ? 31 : 25
    let spacing: CGFloat = 4
    let available = height.isFinite ? min(1200, max(0, height)) : 0
    let capacity = max(1, Int((available + spacing) / (rowHeight + spacing)))
    let visible = Array(entry.tasks.prefix(capacity))
    return VStack(alignment: .leading, spacing: spacing) {
      ForEach(visible) { task in
        taskRow(task, isNext: task.id == active, small: small).frame(height: rowHeight)
      }
      if height - CGFloat(visible.count) * (rowHeight + spacing) >= 12, entry.tasks.count > visible.count {
        Text("Ещё \(entry.tasks.count - visible.count) в плане").font(.caption2).foregroundStyle(.secondary)
      } else if height - CGFloat(visible.count) * (rowHeight + spacing) >= 12, completed == entry.tasks.count {
        Label("Все дела выполнены", systemImage: "checkmark").font(.caption2).foregroundStyle(.secondary)
      }
    }
  }

  private func taskRow(_ task: WidgetDayTask, isNext: Bool, small: Bool) -> some View {
    let tone = isNext ? accent : Color.secondary
    return HStack(spacing: small ? 4 : 7) {
      if let libraryKey = entry.libraryKey {
        Button(intent: SetDayPlanCompletionIntent(libraryKey: libraryKey, taskID: task.id, completed: !task.completed)) {
          checkmark(task, isNext: isNext, tone: tone, small: small)
            .frame(width: 21, height: 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .invalidatableContent()
        .accessibilityLabel(task.completed ? "Вернуть в план: \(task.text)" : "Выполнить: \(task.text)")
      } else {
        checkmark(task, isNext: isNext, tone: tone, small: small)
      }
      if !task.time.isEmpty || !small {
        Text(task.time.isEmpty ? "—" : task.time)
          .font(.system(size: small ? 8 : 10, weight: .semibold).monospacedDigit())
          .foregroundStyle(.secondary).fixedSize()
      }
      Text(task.text).font(.system(size: small ? min(13, task.textSize) : task.textSize))
        .lineLimit(1).strikethrough(task.completed)
        .foregroundStyle(task.taskTextColor(dark: colorScheme == .dark, fullColor: renderingMode == .fullColor))
      Spacer(minLength: 0)
      if !small { WidgetPriorityMark(priority: task.priority) }
    }
    .padding(.horizontal, small ? 5 : 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(tone.opacity(isNext ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 7))
    .accessibilityElement(children: .contain)
  }

  private func checkmark(_ task: WidgetDayTask, isNext: Bool, tone: Color, small: Bool) -> some View {
    Image(systemName: task.completed ? "checkmark.circle.fill" : isNext ? "circle.circle" : "circle")
      .font(.system(size: small ? 11 : 13, weight: .medium))
      .foregroundStyle(tone)
  }
}

private struct DayPlanWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SimpleNotesDayPlan", provider: DayPlanProvider()) { entry in
      DayPlanWidgetView(entry: entry)
    }
    .configurationDisplayName("План на день")
    .description("Сегодняшние дела со временем, приоритетом и прогрессом.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

#if DAY_PLAN_EXTENSION
@main
struct SimpleNotesDayPlanWidgets: WidgetBundle {
  var body: some Widget {
    DayPlanWidget()
  }
}
#else
@main
struct SimpleNotesWidgets: WidgetBundle {
  var body: some Widget {
    DateListWidget()
    DateCanvasWidget()
    FavoritesWidget()
  }
}
#endif

#Preview("Список · Small", as: .systemSmall) {
  DateListWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("Список · Medium", as: .systemMedium) {
  DateListWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("Список · Large", as: .systemLarge) {
  DateListWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("Полотно · Small", as: .systemSmall) {
  DateCanvasWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("Полотно · Medium", as: .systemMedium) {
  DateCanvasWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("Полотно · Large", as: .systemLarge) {
  DateCanvasWidget()
} timeline: {
  BoardEntry.sample
}

#Preview("План на день · Small", as: .systemSmall) {
  DayPlanWidget()
} timeline: {
  DayPlanEntry.sample
}

#Preview("План на день · Medium", as: .systemMedium) {
  DayPlanWidget()
} timeline: {
  DayPlanEntry.sample
}

#Preview("План на день · Large", as: .systemLarge) {
  DayPlanWidget()
} timeline: {
  DayPlanEntry.sample
}


// Design fixture for the carry prompt, without connecting to a real library.
private var dayPlanCarryPreview: DayPlanEntry {
  var entry = DayPlanEntry.sample
  entry.carryCount = 2
  entry.libraryKey = String(repeating: "0", count: 64)
  return entry
}

#Preview("Перенос дел · Small", as: .systemSmall) {
  DayPlanWidget()
} timeline: {
  dayPlanCarryPreview
}

#Preview("Перенос дел · Medium", as: .systemMedium) {
  DayPlanWidget()
} timeline: {
  dayPlanCarryPreview
}
