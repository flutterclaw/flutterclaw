#if canImport(FoundationModels)
  import Foundation
  import FoundationModels

  /// What the errors of the framework mean for Dart.
  @available(iOS 26.0, *)
  enum AppleTrouble {
    static func of(_ error: any Error) -> BuiltInTrouble {
      let message = "\(type(of: error)): \(error.localizedDescription)"
      #if compiler(>=6.4)
        if #available(iOS 27.0, *), let trouble = ofNewer(error, message) { return trouble }
      #endif
      guard let error = error as? LanguageModelSession.GenerationError else {
        return BuiltInTrouble(failure: .failed, message: message)
      }
      let failure: BuiltInFailure
      switch error {
      case .exceededContextWindowSize: failure = .tooLong
      case .assetsUnavailable: failure = .unavailable
      case .guardrailViolation, .refusal: failure = .refused
      case .unsupportedLanguageOrLocale: failure = .language
      case .rateLimited: failure = .quota
      case .concurrentRequests: failure = .busy
      default: failure = .failed
      }
      return BuiltInTrouble(failure: failure, message: message)
    }

    #if compiler(>=6.4)
      @available(iOS 27.0, *)
      private static func ofNewer(_ error: any Error, _ message: String) -> BuiltInTrouble? {
        if error is SystemLanguageModel.Error {
          return BuiltInTrouble(failure: .unavailable, message: message)
        }
        guard let error = error as? LanguageModelError else { return nil }
        let failure: BuiltInFailure
        switch error {
        case .contextSizeExceeded: failure = .tooLong
        case .guardrailViolation, .refusal: failure = .refused
        case .unsupportedLanguageOrLocale: failure = .language
        case .rateLimited: failure = .quota
        default: failure = .failed
        }
        return BuiltInTrouble(failure: failure, message: message)
      }
    #endif
  }
#endif
