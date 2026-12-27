import SwiftUI
import WidgetKit

/// What waits for the user, what comes next, and the way to an agent.
struct TodayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetSnapshot.widgetKind, provider: TodayProvider()) { entry in
      TodayView(entry: entry)
        .containerBackground(.background, for: .widget)
    }
    .configurationDisplayName("Today")
    .description("What needs you, your next routine, and your agents one tap away.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline,
    ])
  }
}

private struct TodayView: View {
  @Environment(\.widgetFamily) private var family

  let entry: TodayEntry

  var body: some View {
    if let snapshot = entry.snapshot {
      content(snapshot).widgetURL(TodayLinks.main(for: snapshot))
    } else {
      TodayEmpty(family: family)
    }
  }

  @ViewBuilder
  private func content(_ snapshot: WidgetSnapshot) -> some View {
    switch family {
    case .accessoryCircular: TodayCircle(snapshot: snapshot)
    case .accessoryRectangular: TodayLines(snapshot: snapshot)
    case .accessoryInline: Text(snapshot.title)
    case .systemMedium: TodayMedium(snapshot: snapshot)
    default: TodaySmall(snapshot: snapshot)
    }
  }
}

/// Where the parts of the widget lead.
enum TodayLinks {
  /// To the inbox while something waits there, and to a new question otherwise.
  static func main(for snapshot: WidgetSnapshot) -> URL {
    snapshot.waiting > 0 ? url(.inbox(nil)) : url(.ask)
  }

  static func url(_ place: OpenLink.Place) -> URL {
    OpenLink(place).url(key: LinkKey.current)
  }
}
