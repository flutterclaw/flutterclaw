import AppIntents
import fc_native

/// What the user can say to Siri and find in Spotlight, in Shortcuts and on the Action button
/// without setting anything up.
@available(iOS 16.0, *)
struct AgentShortcuts: AppShortcutsProvider {
  static let shortcutTileColor = ShortcutTileColor.purple

  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AskIntent(),
      phrases: [
        "Ask \(.applicationName)",
        "Ask \(\.$agent) in \(.applicationName)",
        "Ask \(\.$agent) with \(.applicationName)",
      ],
      shortTitle: "Ask",
      systemImageName: "bubble.left.fill"
    )
    AppShortcut(
      intent: TalkIntent(),
      phrases: [
        "Talk to \(.applicationName)",
        "Talk to \(\.$agent) in \(.applicationName)",
        "Start a voice conversation in \(.applicationName)",
      ],
      shortTitle: "Talk",
      systemImageName: "waveform"
    )
    AppShortcut(
      intent: NewChatIntent(),
      phrases: [
        "New chat in \(.applicationName)",
        "Start a new \(.applicationName) chat",
      ],
      shortTitle: "New chat",
      systemImageName: "square.and.pencil"
    )
    AppShortcut(
      intent: RunRoutineIntent(),
      phrases: [
        "Run \(\.$routine) in \(.applicationName)",
        "Run a routine in \(.applicationName)",
      ],
      shortTitle: "Run a routine",
      systemImageName: "clock"
    )
  }

  /// Siri learns the names of agents and routines only when it is told that they changed.
  @MainActor
  static func keepUpToDate() {
    NotificationCenter.default.addObserver(
      forName: FcNative.directoryDidChange, object: nil, queue: .main
    ) { _ in
      updateAppShortcutParameters()
    }
  }
}
