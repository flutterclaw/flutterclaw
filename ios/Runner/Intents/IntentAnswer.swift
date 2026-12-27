import AppIntents
import fc_native

/// The system ends an intent that runs without the app after about 30 seconds.
enum IntentTime {
  static let seconds = 25
}

@available(iOS 16.0, *)
extension NativeAnswer {
  /// What Siri says. Throws when the work failed, so that a shortcut stops there.
  func reply(whileWorking: LocalizedStringResource) throws -> LocalizedStringResource {
    switch outcome {
    case .done where !text.isEmpty: return "\(text)"
    case .done: return "Done"
    case .continues: return text.isEmpty ? whileWorking : "\(text)"
    case .failed: throw IntentFailure.failed(text)
    }
  }
}

@available(iOS 16.0, *)
enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
  /// The app was never set up, so there is no agent yet.
  case isNotReady
  case failed(String)

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .isNotReady: return "Open FlutterClaw once to set up an agent."
    case .failed(let text) where !text.isEmpty: return "\(text)"
    case .failed: return "That did not work. Open FlutterClaw to see why."
    }
  }
}
