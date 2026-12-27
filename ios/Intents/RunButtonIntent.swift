import AppIntents

#if !APP_EXTENSION
  import fc_native
#endif

/// A button of a run on the lock screen or in the Dynamic Island.
///
/// The widget extension only draws the button. The system runs the intent in the app, which it
/// starts in the background if it has to; that is why this file belongs to both.
@available(iOS 17.0, *)
struct RunButtonIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer an agent"
  static let isDiscoverable = false

  @Parameter(title: "Run") var runId: String
  @Parameter(title: "Button") var buttonId: String
  @Parameter(title: "Payload") var payload: String

  init() {}

  init(_ runId: String, _ button: RunState.Button, _ payload: String) {
    self.runId = runId
    buttonId = button.id
    self.payload = payload
  }

  func perform() async throws -> some IntentResult {
    #if !APP_EXTENSION
      await FcNative.shared.pressed(runId: runId, buttonId: buttonId, payload: payload)
    #endif
    return .result()
  }
}

/// The same for an answer that only the owner of the phone may give. The system decides by the type
/// of the intent whether the phone must be unlocked first, so this cannot be a parameter.
@available(iOS 17.0, *)
struct RunUnlockedButtonIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer an agent"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Run") var runId: String
  @Parameter(title: "Button") var buttonId: String
  @Parameter(title: "Payload") var payload: String

  init() {}

  init(_ runId: String, _ button: RunState.Button, _ payload: String) {
    self.runId = runId
    buttonId = button.id
    self.payload = payload
  }

  func perform() async throws -> some IntentResult {
    #if !APP_EXTENSION
      await FcNative.shared.pressed(runId: runId, buttonId: buttonId, payload: payload)
    #endif
    return .result()
  }
}
