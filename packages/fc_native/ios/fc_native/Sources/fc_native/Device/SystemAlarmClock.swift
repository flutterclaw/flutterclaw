import ActivityKit
import AlarmKit
import SwiftUI

/// Alarms and timers that ring like those of the clock app, also in silent mode and in a Focus.
@available(iOS 26.1, *)
@MainActor
final class SystemAlarmClock: AlarmClock {
  private let manager = AlarmManager.shared
  private let book = AlarmBook(folder: FcNative.folder)

  var permission: DevicePermission { DevicePermission(manager.authorizationState) }

  func requestPermission() async throws -> DevicePermission {
    DevicePermission(try await manager.requestAuthorization())
  }

  func set(_ alarm: ClockAlarm) async throws -> String {
    let id = UUID(uuidString: alarm.id) ?? UUID()
    let presentation = AlarmPresentation(alert: .init(title: Self.title(alarm.label)))
    try await schedule(
      id, label: alarm.label,
      .alarm(
        schedule: try AlarmTime.schedule(for: alarm),
        attributes: Self.attributes(presentation, alarm.label)))
    return id.uuidString
  }

  func startTimer(seconds: Int64, label: String) async throws -> String {
    let id = UUID()
    let title = Self.title(label)
    let presentation = AlarmPresentation(
      alert: .init(title: title),
      countdown: .init(
        title: title,
        pauseButton: AlarmButton(text: "Pause", textColor: .primary, systemImageName: "pause.fill")
      ),
      paused: .init(
        title: title,
        resumeButton: AlarmButton(text: "Resume", textColor: .primary, systemImageName: "play.fill")
      )
    )
    try await schedule(
      id, label: label,
      .timer(
        duration: TimeInterval(max(1, seconds)),
        attributes: Self.attributes(presentation, label)))
    return id.uuidString
  }

  func alarms() throws -> [ClockAlarm] {
    try manager.alarms.compactMap { alarm in
      // A timer has no time of day.
      guard let schedule = alarm.schedule else { return nil }
      let id = alarm.id.uuidString
      return AlarmTime.alarm(id: id, label: book.label(of: id), schedule: schedule)
    }
  }

  func cancel(_ id: String) throws {
    guard let uuid = UUID(uuidString: id), try manager.alarms.contains(where: { $0.id == uuid })
    else { throw NativeError(code: "notFound", message: nil, details: nil) }
    try manager.cancel(id: uuid)
  }

  private func schedule(
    _ id: UUID, label: String, _ configuration: AlarmManager.AlarmConfiguration<ClockMetadata>
  ) async throws {
    if permission == .notDetermined { _ = try await requestPermission() }
    guard permission == .granted else {
      throw NativeError(code: "permission", message: "Alarms are not allowed", details: nil)
    }
    let known = Set(try manager.alarms.map(\.id.uuidString))
    // Changing an alarm means replacing it.
    if known.contains(id.uuidString) { try manager.cancel(id: id) }
    try book.add(id.uuidString, label: label, keeping: known)
    _ = try await manager.schedule(id: id, configuration: configuration)
  }

  /// The words of the user, which are not looked up in a table of translations.
  private static func title(_ label: String) -> LocalizedStringResource {
    label.isEmpty ? "Alarm" : "\(label)"
  }

  private static func attributes(
    _ presentation: AlarmPresentation, _ label: String
  ) -> AlarmAttributes<ClockMetadata> {
    AlarmAttributes(
      presentation: presentation, metadata: ClockMetadata(label: label), tintColor: .accentColor)
  }
}

@available(iOS 26.0, *)
extension DevicePermission {
  init(_ state: AlarmManager.AuthorizationState) {
    switch state {
    case .authorized: self = .granted
    case .denied: self = .denied
    case .notDetermined: self = .notDetermined
    @unknown default: self = .denied
    }
  }
}

/// Between the alarm of the contract and the schedule of the system.
@available(iOS 26.0, *)
enum AlarmTime {
  /// Index 0 is Monday, the first day of the contract.
  private static let weekdays: [Locale.Weekday] = [
    .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
  ]

  static func schedule(
    for alarm: ClockAlarm, calendar: Calendar = .current, now: Date = Date()
  ) throws -> Alarm.Schedule {
    let hour = Int(alarm.hour)
    let minute = Int(alarm.minute)
    guard (0..<24).contains(hour), (0..<60).contains(minute) else {
      throw NativeError(code: "failed", message: "Not a time of day", details: nil)
    }
    if alarm.weekdays.isEmpty, let day = alarm.dateMillis {
      guard
        let date = calendar.date(
          bySettingHour: hour, minute: minute, second: 0, of: Date(millis: day)), date > now
      else { throw NativeError(code: "failed", message: "This time is over", details: nil) }
      return .fixed(date)
    }
    let days = try alarm.weekdays.map { day in
      guard (1...7).contains(day) else {
        throw NativeError(code: "failed", message: "Not a day of the week", details: nil)
      }
      return weekdays[Int(day) - 1]
    }
    return .relative(
      .init(time: .init(hour: hour, minute: minute), repeats: days.isEmpty ? .never : .weekly(days))
    )
  }

  /// Nil for a kind of schedule that a later iOS brings.
  static func alarm(
    id: String, label: String, schedule: Alarm.Schedule, calendar: Calendar = .current
  ) -> ClockAlarm? {
    switch schedule {
    case .fixed(let date):
      let time = calendar.dateComponents([.hour, .minute], from: date)
      return ClockAlarm(
        id: id, label: label, hour: Int64(time.hour ?? 0), minute: Int64(time.minute ?? 0),
        weekdays: [], dateMillis: date.millis, isOn: true)
    case .relative(let relative):
      var days: [Int64] = []
      if case .weekly(let list) = relative.repeats {
        days = list.compactMap { weekdays.firstIndex(of: $0) }.map { Int64($0 + 1) }.sorted()
      }
      return ClockAlarm(
        id: id, label: label, hour: Int64(relative.time.hour),
        minute: Int64(relative.time.minute), weekdays: days, dateMillis: nil, isOn: true)
    @unknown default: return nil
    }
  }
}
