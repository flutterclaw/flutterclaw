import AppIntents
import SwiftUI

/// The answers the user can give without opening the app: Stop while the agent works, or those of
/// a question. While the agents only wait to be asked, the ways to them.
struct RunButtons: View {
  let context: ActivityContext

  var body: some View {
    HStack(spacing: 8) {
      ForEach(context.state.buttons) { button in
        if button.opensApp {
          Link(destination: context.link(of: button)) { RunButtonLabel(button: button) }
        } else if button.needsUnlock {
          Button(intent: RunUnlockedButtonIntent(id, button, payload)) {
            RunButtonLabel(button: button)
          }
        } else {
          Button(intent: RunButtonIntent(id, button, payload)) {
            RunButtonLabel(button: button)
          }
        }
      }
    }
    .buttonStyle(.plain)
  }

  private var id: String { context.attributes.runId }
  private var payload: String { context.state.payload }
}

private struct RunButtonLabel: View {
  let button: RunState.Button

  var body: some View {
    Text(button.label)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(button.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 40)
      .background(.fill.tertiary, in: Capsule())
      .contentShape(Capsule())
      .invalidatableContent()
  }
}
