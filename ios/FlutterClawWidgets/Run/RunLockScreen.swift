import SwiftUI

/// A run on the lock screen, as a banner, and over the whole screen in StandBy.
struct RunLockScreen: View {
  @Environment(\.colorScheme) private var scheme

  let context: ActivityContext

  private var state: RunState { context.state }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 12) {
        Orb(
          colors: context.attributes.orb,
          ring: state.phase == .needsYou ? state.tint.color(on: scheme) : nil
        )
        .frame(width: 44, height: 44)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(state.title)
              .font(.headline)
              .lineLimit(1)
              .privacySensitive()
            Spacer(minLength: 0)
            RunClock(state: state, isStale: context.isStale)
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.secondary)
          }
          RunStatus(state: state, isStale: context.isStale)
          if !state.step.isEmpty {
            Text(state.step)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              // The agents that answer say on a line of their own what was last.
              .lineLimit(state.phase == .answering ? 3 : 2)
              .privacySensitive()
          }
        }
      }
      .accessibilityElement(children: .combine)
      if state.phase == .working, !context.isStale, let fraction = state.fraction {
        RunProgress(state: state, fraction: fraction)
      }
      if !state.buttons.isEmpty { RunButtons(context: context) }
    }
    .padding(14)
  }
}

/// How far the agent is, when it follows a list of steps.
struct RunProgress: View {
  let state: RunState
  let fraction: Double

  var body: some View {
    ProgressView(value: fraction)
      .progressViewStyle(.linear)
      .tint(.primary)
      .accessibilityLabel(
        Text("Steps done: \(state.stepsDone ?? 0) of \(state.stepsTotal ?? 0)"))
  }
}
