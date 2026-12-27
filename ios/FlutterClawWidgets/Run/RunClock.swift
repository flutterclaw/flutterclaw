import SwiftUI

/// How long the agent works, or worked. The system counts by itself, so the app does not have to
/// send an update every second.
struct RunClock: View {
  let state: RunState
  let isStale: Bool

  /// A Live Activity ends after eight hours.
  private static let limit: TimeInterval = 8 * 3600

  var body: some View {
    if let endedAt = state.endedAt {
      Text(Self.text(from: state.startedAt, to: endedAt))
        .monospacedDigit()
        .accessibilityLabel(Text("Took \(Self.spoken(from: state.startedAt, to: endedAt))"))
    } else if state.phase == .working, !isStale {
      // A counting text takes all the width there is, so a hidden one reserves what it needs.
      Text(verbatim: "00:00")
        .monospacedDigit()
        .hidden()
        .overlay(alignment: .trailing) {
          Text(
            timerInterval: state.startedAt...state.startedAt.addingTimeInterval(Self.limit),
            countsDown: false
          )
          .monospacedDigit()
          .multilineTextAlignment(.trailing)
          .minimumScaleFactor(0.6)
          .lineLimit(1)
        }
    }
  }

  private static func duration(from start: Date, to end: Date) -> Duration {
    .seconds(max(0, end.timeIntervalSince(start)).rounded())
  }

  private static func text(from start: Date, to end: Date) -> String {
    let duration = duration(from: start, to: end)
    return duration < .seconds(3600)
      ? duration.formatted(.time(pattern: .minuteSecond))
      : duration.formatted(.time(pattern: .hourMinuteSecond))
  }

  private static func spoken(from start: Date, to end: Date) -> String {
    duration(from: start, to: end)
      .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
  }
}
