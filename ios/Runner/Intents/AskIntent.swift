import AppIntents
import fc_native

/// Asks an agent without opening the app. A quick answer is read aloud; the rest is in the chat.
@available(iOS 16.0, *)
struct AskIntent: AppIntent {
  static let title: LocalizedStringResource = "Ask an agent"
  static let description = IntentDescription(
    "Sends a question to an agent and gives you its answer. If that takes longer, the answer is in the chat."
  )

  /// Whoever finds a locked phone must not be able to talk to the agent of its owner.
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  static var parameterSummary: some ParameterSummary {
    Summary("Ask \(\.$agent) \(\.$question)")
  }

  @Parameter(title: "Question", requestValueDialog: "What do you want to ask?")
  var question: String

  @Parameter(title: "Agent", description: "The one you used last, if you leave this empty.")
  var agent: AgentEntity?

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    guard let first = Directory.current.agents.first else { throw IntentFailure.isNotReady }
    let answer = await FcNative.shared.ask(
      question, agentId: agent?.id, seconds: IntentTime.seconds)
    let name = agent?.name ?? first.name
    let reply = try answer.reply(
      whileWorking: "\(name) is working on it. You will find the answer in the chat.")
    return .result(value: answer.text, dialog: IntentDialog(reply))
  }
}
