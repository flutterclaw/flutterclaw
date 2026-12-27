import SwiftUI
import WidgetKit

/// Opens a new question. For Control Center, the lock screen and the Action button.
@available(iOS 18.0, *)
struct AskControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "ai.flutterclaw.ask") {
      ControlWidgetButton(action: OpenPlaceIntent(.ask)) {
        Label("Ask", systemImage: "bubble.left.fill")
          .controlWidgetActionHint("Ask an agent")
      }
    }
    .displayName("Ask")
    .description("Writes to the agent you used last.")
  }
}

/// Starts a voice conversation.
@available(iOS 18.0, *)
struct TalkControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "ai.flutterclaw.talk") {
      ControlWidgetButton(action: OpenPlaceIntent(.talk)) {
        Label("Talk", systemImage: "waveform")
          .controlWidgetActionHint("Talk to an agent")
      }
    }
    .displayName("Talk")
    .description("Starts a voice conversation with the agent you used last.")
  }
}
