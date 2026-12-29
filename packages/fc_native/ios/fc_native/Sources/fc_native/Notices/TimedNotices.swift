import Foundation
import UserNotifications

/// Notices for later. iOS keeps them and shows them while the app does not run.
@MainActor
final class TimedNotices {
  /// iOS keeps this many of an app and drops the others without a word.
  static let most = 64

  private let center: UNUserNotificationCenter
  private let permission: () async -> NoticePermission

  init(
    permission: @escaping () async -> NoticePermission,
    center: UNUserNotificationCenter = .current()
  ) {
    self.permission = permission
    self.center = center
  }

  func remind(_ reminder: ReminderSpec) async throws {
    guard await permission() == .granted else {
      throw NativeError(code: "permission", message: "Notifications are off", details: nil)
    }
    let requests = ReminderRequests.of(reminder)
    let before = await center.pendingNotificationRequests().map(\.identifier)
    let own = before.filter { ReminderRequests.isOf(reminder.notice.id, $0) }
    guard before.count - own.count + requests.count <= Self.most else {
      throw NativeError(
        code: "tooLarge", message: "iOS keeps no more than \(Self.most)", details: nil)
    }
    do {
      // One with the same name takes the place of the one before.
      for request in requests { try await center.add(request) }
    } catch {
      forget(requests.map(\.identifier))
      throw error
    }
    let new = Set(requests.map(\.identifier))
    forget(own.filter { !new.contains($0) })
  }

  func all() async -> [KeptReminder] {
    ReminderRequests.kept(await center.pendingNotificationRequests())
  }

  func forget(_ id: String) async {
    forget(
      await center.pendingNotificationRequests()
        .map(\.identifier)
        .filter { ReminderRequests.isOf(id, $0) })
  }

  private func forget(_ identifiers: [String]) {
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
  }
}

/// How a reminder is written as requests of the system, and read from them again.
///
/// A trigger knows one day of the week or all, so one for some days is several requests. Their
/// names are never that of the notice: whoever takes a shown one away by its name must not take the
/// next ones with it.
enum ReminderRequests {
  private static let detailsKey = "fc_details"
  private static let daysKey = "fc_days"

  /// Between the id of the reminder and the day of the week, which is 0 for every day and for one
  /// that comes once.
  private static let separator = "#"

  static func of(_ reminder: ReminderSpec) -> [UNNotificationRequest] {
    let content = NoticeContent.make(reminder.notice)
    content.userInfo[detailsKey] = reminder.details
    content.userInfo[daysKey] = reminder.weekdays.map(Int.init)
    func request(_ day: Int64, _ components: DateComponents, repeats: Bool) -> UNNotificationRequest
    {
      UNNotificationRequest(
        identifier: "\(reminder.notice.id)\(separator)\(day)",
        content: content,
        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: repeats))
    }
    guard let hour = reminder.hour, let minute = reminder.minute, !reminder.weekdays.isEmpty else {
      return [request(0, moment(reminder.atMillis), repeats: false)]
    }
    // Without a time zone it is the clock of the phone, wherever it is then.
    let time = DateComponents(hour: Int(hour), minute: Int(minute))
    let days = Set(reminder.weekdays)
    if days.count == 7 { return [request(0, time, repeats: true)] }
    return days.sorted().map { day in
      var onDay = time
      // Theirs begin with Sunday, which is 1.
      onDay.weekday = Int(day % 7) + 1
      return request(day, onDay, repeats: true)
    }
  }

  /// In UTC, so that it stays the same moment when the phone travels.
  private static func moment(_ millis: Int64) -> DateComponents {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    var components = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second],
      from: Date(timeIntervalSince1970: TimeInterval(millis) / 1000))
    components.calendar = calendar
    components.timeZone = calendar.timeZone
    return components
  }

  /// Whether the request with this name belongs to the reminder.
  static func isOf(_ id: String, _ identifier: String) -> Bool {
    identifier == id || self.id(of: identifier) == id
  }

  private static func id(of identifier: String) -> String {
    guard let end = identifier.range(of: separator, options: .backwards) else { return identifier }
    return String(identifier[..<end.lowerBound])
  }

  /// Also those that version 1 of the app left. iOS shows them as it would have, so they only need
  /// to be seen.
  static func kept(_ requests: [UNNotificationRequest]) -> [KeptReminder] {
    var found: [String: KeptReminder] = [:]
    for request in requests {
      guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
        let next = trigger.nextTriggerDate()
      else { continue }
      let content = request.content
      let atMillis = Int64((next.timeIntervalSince1970 * 1000).rounded())
      guard let info = NoticeContent.Info(content.userInfo) else {
        found[request.identifier] = KeptReminder(
          id: request.identifier, title: content.title, body: content.body, atMillis: atMillis,
          weekdays: [], details: "")
        continue
      }
      if let other = found[info.id], other.atMillis <= atMillis { continue }
      let time = trigger.repeats ? trigger.dateComponents : nil
      found[info.id] = KeptReminder(
        id: info.id,
        title: content.title,
        body: content.body,
        atMillis: atMillis,
        hour: time?.hour.map(Int64.init),
        minute: time?.minute.map(Int64.init),
        weekdays: (content.userInfo[daysKey] as? [Int] ?? []).map(Int64.init),
        details: content.userInfo[detailsKey] as? String ?? "")
    }
    return Array(found.values)
  }
}
