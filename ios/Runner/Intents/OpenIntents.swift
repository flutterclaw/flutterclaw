import AppIntents
import fc_native

/// Starts a voice conversation. Opens the app, because iOS does not let one start in the
/// background.
@available(iOS 16.0, *)
struct TalkIntent: AppIntent {
  static let title: LocalizedStringResource = "Talk to an agent"
  static let description = IntentDescription("Opens a voice conversation with an agent.")
  static let openAppWhenRun = true

  @available(iOS 26.0, *)
  static var supportedModes: IntentModes { .foreground(.immediate) }

  static var parameterSummary: some ParameterSummary {
    Summary("Talk to \(\.$agent)")
  }

  @Parameter(title: "Agent", description: "The one you used last, if you leave this empty.")
  var agent: AgentEntity?

  func perform() async throws -> some IntentResult {
    await FcNative.shared.open(OpenLink(.talk, agentId: agent?.id))
    return .result()
  }
}

/// Opens an empty chat, ready to write.
@available(iOS 16.0, *)
struct NewChatIntent: AppIntent {
  static let title: LocalizedStringResource = "New chat"
  static let description = IntentDescription("Opens a new chat with an agent.")
  static let openAppWhenRun = true

  @available(iOS 26.0, *)
  static var supportedModes: IntentModes { .foreground(.immediate) }

  static var parameterSummary: some ParameterSummary {
    Summary("Open a new chat with \(\.$agent)")
  }

  @Parameter(title: "Agent", description: "The one you used last, if you leave this empty.")
  var agent: AgentEntity?

  func perform() async throws -> some IntentResult {
    await FcNative.shared.open(OpenLink(.chat(nil), agentId: agent?.id))
    return .result()
  }
}
