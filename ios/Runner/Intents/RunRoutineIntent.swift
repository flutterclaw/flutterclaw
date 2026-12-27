import AppIntents
import fc_native

/// Runs a routine now, without opening the app.
@available(iOS 16.0, *)
struct RunRoutineIntent: AppIntent {
  static let title: LocalizedStringResource = "Run a routine"
  static let description = IntentDescription("Starts one of your routines right away.")
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  static var parameterSummary: some ParameterSummary {
    Summary("Run \(\.$routine)")
  }

  @Parameter(title: "Routine", requestValueDialog: "Which routine?")
  var routine: RoutineEntity

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let answer = await FcNative.shared.runRoutine(routine.id, seconds: IntentTime.seconds)
    let reply = try answer.reply(
      whileWorking: "\(routine.name) is running. You will find the result in the app.")
    return .result(value: answer.text, dialog: IntentDialog(reply))
  }
}
