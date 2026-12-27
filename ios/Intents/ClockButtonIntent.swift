import AlarmKit
import AppIntents

/// What a button of a running timer does.
@available(iOS 26.0, *)
enum ClockAction: String, AppEnum {
  case pause, resume, cancel

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Action"
  static let caseDisplayRepresentations: [ClockAction: DisplayRepresentation] = [
    .pause: "Pause",
    .resume: "Resume",
    .cancel: "Cancel",
  ]
}

/// A button of a timer on the lock screen. Like every intent of a Live Activity it runs in the app.
@available(iOS 26.0, *)
struct ClockButtonIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Control a timer"
  static let isDiscoverable = false

  @Parameter(title: "Timer") var alarmId: String
  @Parameter(title: "Action") var action: ClockAction

  init() {}

  init(_ id: Alarm.ID, _ action: ClockAction) {
    alarmId = id.uuidString
    self.action = action
  }

  func perform() async throws -> some IntentResult {
    guard let id = UUID(uuidString: alarmId) else { return .result() }
    switch action {
    case .pause: try AlarmManager.shared.pause(id: id)
    case .resume: try AlarmManager.shared.resume(id: id)
    case .cancel: try AlarmManager.shared.cancel(id: id)
    }
    return .result()
  }
}
