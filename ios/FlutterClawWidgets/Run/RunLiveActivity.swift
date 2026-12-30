import SwiftUI
import WidgetKit

typealias ActivityContext = ActivityViewContext<RunAttributes>

/// The work of an agent from start to end, wherever the phone shows it.
struct RunLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: RunAttributes.self) { context in
      RunLockScreen(context: context)
        .widgetURL(context.link)
    } dynamicIsland: { context in
      island(context)
    }
  }

  private func island(_ context: ActivityContext) -> DynamicIsland {
    // The island is black in the light appearance as well.
    let tint = Color(argb: context.state.tint.dark)
    return DynamicIsland {
      DynamicIslandExpandedRegion(.leading) {
        RunOrb(context: context)
          .frame(width: 36, height: 36)
          .padding(.leading, 4)
      }
      DynamicIslandExpandedRegion(.trailing) {
        RunClock(state: context.state, isStale: context.isStale)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxHeight: .infinity)
          .padding(.trailing, 4)
      }
      DynamicIslandExpandedRegion(.center) {
        VStack(alignment: .leading, spacing: 0) {
          Text(context.state.title)
            .font(.headline)
            .lineLimit(1)
          RunStatus(state: context.state, isStale: context.isStale)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      DynamicIslandExpandedRegion(.bottom) {
        RunDetails(context: context)
      }
    } compactLeading: {
      RunOrb(context: context)
        .frame(width: 22, height: 22)
        .accessibilityLabel(Text(context.attributes.agentName))
    } compactTrailing: {
      RunBadge(context: context)
    } minimal: {
      RunMinimal(context: context)
    }
    .widgetURL(context.link)
    .keylineTint(tint)
  }
}

/// What the user came for when holding the island: the step or the question, and the answers.
private struct RunDetails: View {
  let context: ActivityContext

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !context.state.step.isEmpty {
        Text(context.state.step)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if context.state.phase == .working, !context.isStale, let fraction = context.state.fraction {
        RunProgress(state: context.state, fraction: fraction)
      }
      if !context.state.buttons.isEmpty { RunButtons(context: context) }
    }
    .padding(.top, 4)
  }
}

private struct RunOrb: View {
  let context: ActivityContext

  var body: some View {
    Orb(
      colors: context.orb,
      ring: context.state.phase == .needsYou ? Color(argb: context.state.tint.dark) : nil)
  }
}

/// Next to the camera: the time while the agent works, and a symbol for everything else.
private struct RunBadge: View {
  let context: ActivityContext

  var body: some View {
    let look = RunLook(context.state, isStale: context.isStale)
    if context.state.phase == .working, !context.isStale {
      RunClock(state: context.state, isStale: false)
        .font(.subheadline.weight(.semibold))
    } else if context.state.phase == .answering, !context.isStale {
      // The orb on the other side says it all.
      EmptyView()
    } else {
      Image(systemName: look.symbol)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(argb: context.state.tint.dark))
        .accessibilityLabel(Text(look.word))
    }
  }
}

/// The smallest form, in 28 points next to activities of other apps.
private struct RunMinimal: View {
  let context: ActivityContext

  var body: some View {
    let look = RunLook(context.state, isStale: context.isStale)
    if context.state.phase == .working || context.state.phase == .answering && !context.isStale {
      RunOrb(context: context)
        .frame(width: 22, height: 22)
        .accessibilityLabel(Text(look.word))
    } else {
      Image(systemName: look.symbol)
        .font(.body.weight(.semibold))
        .foregroundStyle(Color(argb: context.state.tint.dark))
        .accessibilityLabel(Text(look.word))
    }
  }
}
