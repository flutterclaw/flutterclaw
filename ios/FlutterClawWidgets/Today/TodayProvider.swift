import WidgetKit

struct TodayEntry: TimelineEntry {
  let date: Date

  /// Nil until the app ran for the first time.
  let snapshot: WidgetSnapshot?
}

/// Shows what the app wrote last. The app reloads the widget when that changes, so the only moment
/// the widget has to know by itself is the start of the next routine.
struct TodayProvider: TimelineProvider {
  func placeholder(in context: Context) -> TodayEntry {
    TodayEntry(date: Date(), snapshot: .sample)
  }

  func getSnapshot(in context: Context, completion: @escaping @Sendable (TodayEntry) -> Void) {
    let current = WidgetSnapshot.file.read()
    completion(
      TodayEntry(date: Date(), snapshot: context.isPreview ? current ?? .sample : current))
  }

  func getTimeline(
    in context: Context, completion: @escaping @Sendable (Timeline<TodayEntry>) -> Void
  ) {
    completion(
      Timeline(entries: Self.entries(for: WidgetSnapshot.file.read(), now: Date()), policy: .never))
  }

  /// A routine that began is not the next one any more.
  static func entries(for snapshot: WidgetSnapshot?, now: Date) -> [TodayEntry] {
    guard var later = snapshot, let next = later.nextRoutine else {
      return [TodayEntry(date: now, snapshot: snapshot)]
    }
    later.nextRoutine = nil
    guard next.at > now else { return [TodayEntry(date: now, snapshot: later)] }
    return [
      TodayEntry(date: now, snapshot: snapshot), TodayEntry(date: next.at, snapshot: later),
    ]
  }
}

extension WidgetSnapshot {
  /// For the gallery, before there is anything of the user's own to show. The colors are those of
  /// the first agent of a new installation; see `AgentHue.wing` in fc_design.
  static var sample: WidgetSnapshot {
    WidgetSnapshot(
      title: String(localized: "Nothing needs you"),
      line: String(localized: "Ask an agent whenever you like"),
      waiting: 0,
      nextRoutine: nil,
      askLabel: String(localized: "Ask"),
      talkLabel: String(localized: "Talk"),
      orb: [0xFF89_C3FF, 0xFF94_76FF, 0xFFDF_57C7],
      accent: Tint(light: 0xFF73_61E4, dark: 0xFFA1_9BFF),
      attention: Tint(light: 0xFF8A_5200, dark: 0xFFFF_C15C)
    )
  }
}
