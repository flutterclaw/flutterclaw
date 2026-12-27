import AppIntents

#if !APP_EXTENSION
  import fc_native
#endif

/// The places a control can open.
@available(iOS 16.0, *)
enum OpenPlace: String, AppEnum {
  case ask, talk

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
  static let caseDisplayRepresentations: [OpenPlace: DisplayRepresentation] = [
    .ask: "Ask an agent",
    .talk: "Talk to an agent",
  ]
}

/// Opens the app at a place, for the controls in Control Center, on the lock screen and on the
/// Action button. The system runs it in the app and needs it in the widget extension as well.
@available(iOS 16.0, *)
struct OpenPlaceIntent: OpenIntent {
  static let title: LocalizedStringResource = "Open FlutterClaw"
  static let isDiscoverable = false

  @Parameter(title: "Place") var target: OpenPlace

  init() {}

  init(_ target: OpenPlace) {
    self.target = target
  }

  func perform() async throws -> some IntentResult {
    #if !APP_EXTENSION
      await FcNative.shared.open(OpenLink(target == .ask ? .ask : .talk))
    #endif
    return .result()
  }
}
