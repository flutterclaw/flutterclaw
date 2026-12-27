import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

/// The countdown of a timer that an agent started. Without it the system would not let the timer
/// count outside of the app. When the time is over the system shows its own alert.
@available(iOS 26.0, *)
struct ClockLiveActivity: Widget {
  typealias Context = ActivityViewContext<AlarmAttributes<ClockMetadata>>

  var body: some WidgetConfiguration {
    ActivityConfiguration(for: AlarmAttributes<ClockMetadata>.self) { context in
      HStack(spacing: 12) {
        ClockTexts(context: context)
        Spacer(minLength: 0)
        ClockButtons(state: context.state)
      }
      .padding(14)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          ClockTexts(context: context).padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          ClockButtons(state: context.state).padding(.trailing, 4)
        }
      } compactLeading: {
        ClockSymbol(state: context.state)
      } compactTrailing: {
        ClockCountdown(state: context.state)
          .font(.subheadline.weight(.semibold))
          .frame(maxWidth: 52)
      } minimal: {
        ClockSymbol(state: context.state)
      }
    }
  }
}

@available(iOS 26.0, *)
private struct ClockTexts: View {
  let context: ClockLiveActivity.Context

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Label {
        if let label = context.attributes.metadata?.label, !label.isEmpty {
          Text(label)
        } else {
          Text("Timer")
        }
      } icon: {
        ClockSymbol(state: context.state)
      }
      .font(.subheadline.weight(.medium))
      .foregroundStyle(.secondary)
      .lineLimit(1)
      ClockCountdown(state: context.state)
        .font(.largeTitle.weight(.medium))
    }
    .accessibilityElement(children: .combine)
  }
}

@available(iOS 26.0, *)
private struct ClockSymbol: View {
  let state: AlarmPresentationState

  var body: some View {
    if case .paused = state.mode {
      Image(systemName: "pause.fill").accessibilityLabel(Text("Paused"))
    } else {
      Image(systemName: "timer").accessibilityLabel(Text("Timer"))
    }
  }
}

@available(iOS 26.0, *)
private struct ClockCountdown: View {
  let state: AlarmPresentationState

  var body: some View {
    Group {
      switch state.mode {
      case .countdown(let countdown):
        Text(
          timerInterval: min(countdown.startDate, countdown.fireDate)...countdown.fireDate,
          countsDown: true)
      case .paused(let paused):
        let left = max(0, paused.totalCountdownDuration - paused.previouslyElapsedDuration)
        Text(Duration.seconds(left.rounded()), format: .time(pattern: .minuteSecond))
      default:
        Image(systemName: "bell.fill").accessibilityLabel(Text("Time is up"))
      }
    }
    .monospacedDigit()
    .lineLimit(1)
    .minimumScaleFactor(0.6)
  }
}

@available(iOS 26.0, *)
private struct ClockButtons: View {
  let state: AlarmPresentationState

  var body: some View {
    HStack(spacing: 8) {
      switch state.mode {
      case .countdown:
        button("Pause", "pause.fill", .pause)
      case .paused:
        button("Resume", "play.fill", .resume)
      default:
        EmptyView()
      }
      button("Cancel", "xmark", .cancel)
    }
    .buttonStyle(.plain)
  }

  private func button(
    _ label: LocalizedStringResource, _ symbol: String, _ action: ClockAction
  ) -> some View {
    Button(intent: ClockButtonIntent(state.alarmID, action)) {
      Image(systemName: symbol)
        .font(.title3.weight(.semibold))
        .frame(width: 48, height: 48)
        .background(.fill.tertiary, in: Circle())
        .contentShape(Circle())
    }
    .accessibilityLabel(Text(label))
  }
}
