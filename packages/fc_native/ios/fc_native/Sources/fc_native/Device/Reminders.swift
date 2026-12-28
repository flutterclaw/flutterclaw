import EventKit

/// The reminders app of the phone.
///
/// Reminders are read on another thread by the system and never leave this file as its objects.
@MainActor
final class Reminders {
  private let store = EKEventStore()

  var permission: DevicePermission {
    let status = EKEventStore.authorizationStatus(for: .reminder)
    if #available(iOS 17.0, *), status == .fullAccess { return .granted }
    switch status {
    case .authorized: return .granted
    case .notDetermined: return .notDetermined
    default: return .denied
    }
  }

  func requestPermission() async throws -> DevicePermission {
    if #available(iOS 17.0, *) {
      _ = try await store.requestFullAccessToReminders()
    } else {
      _ = try await store.requestAccess(to: .reminder)
    }
    return permission
  }

  func lists() throws -> [ReminderList] {
    try checkPermission()
    let standard = store.defaultCalendarForNewReminders()?.calendarIdentifier
    return store.calendars(for: .reminder).map { list in
      ReminderList(
        id: list.calendarIdentifier,
        name: list.title,
        isDefault: list.calendarIdentifier == standard,
        isWritable: list.allowsContentModifications
      )
    }
  }

  func find(_ query: ReminderQuery) async throws -> [Reminder] {
    try checkPermission()
    var lists: [EKCalendar]?
    if !query.listIds.isEmpty {
      lists = store.calendars(for: .reminder).filter {
        query.listIds.contains($0.calendarIdentifier)
      }
      // The system takes an empty list for all of them.
      if lists?.isEmpty == true { throw notFound("There is no such list") }
    }
    let predicate = store.predicateForReminders(in: lists)
    let found = try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<[Reminder], any Error>) in
      store.fetchReminders(matching: predicate) { reminders in
        continuation.resume(returning: (reminders ?? []).map(Reminder.init))
      }
    }
    return query.select(from: found)
  }

  /// Nil when it is gone.
  func read(_ id: String) throws -> Reminder? {
    try checkPermission()
    return (store.calendarItem(withIdentifier: id) as? EKReminder).map(Reminder.init)
  }

  func save(_ reminder: Reminder) throws -> Reminder {
    try checkPermission()
    let item: EKReminder
    if reminder.id.isEmpty {
      item = EKReminder(eventStore: store)
    } else {
      item = try existing(reminder.id)
    }
    if let listId = reminder.listId {
      guard let list = store.calendar(withIdentifier: listId) else {
        throw notFound("There is no such list")
      }
      item.calendar = list
    } else if item.calendar == nil {
      guard let list = store.defaultCalendarForNewReminders() else {
        throw notFound("There is no list for reminders")
      }
      item.calendar = list
    }
    item.title = reminder.title
    item.notes = reminder.notes
    item.priority = Int(min(9, max(0, reminder.priority)))
    item.url = reminder.url.flatMap(URL.init(string:))
    let old = Reminder(item)
    if old.dueMillis != reminder.dueMillis || old.isAllDay != reminder.isAllDay {
      setDue(reminder, on: item)
    }
    item.isCompleted = reminder.isCompleted
    if reminder.isCompleted, let completed = reminder.completedMillis {
      item.completionDate = Date(millis: completed)
    }
    try store.save(item, commit: true)
    return Reminder(item)
  }

  /// Only for a new date, because the user may have chosen other alerts for the old one.
  private func setDue(_ reminder: Reminder, on item: EKReminder) {
    item.dueDateComponents = reminder.dueComponents()
    for alarm in item.alarms ?? [] { item.removeAlarm(alarm) }
    if !reminder.isAllDay, let due = reminder.dueMillis {
      item.addAlarm(EKAlarm(absoluteDate: Date(millis: due)))
    }
  }

  func delete(_ id: String) throws {
    try checkPermission()
    try store.remove(existing(id), commit: true)
  }

  private func existing(_ id: String) throws -> EKReminder {
    guard let item = store.calendarItem(withIdentifier: id) as? EKReminder else {
      throw notFound("There is no such reminder")
    }
    return item
  }

  private func checkPermission() throws {
    guard permission == .granted else {
      throw NativeError(code: "permission", message: "Reminders are not allowed", details: nil)
    }
  }

  private func notFound(_ message: String) -> NativeError {
    NativeError(code: "notFound", message: message, details: nil)
  }
}

extension Reminder {
  init(_ item: EKReminder) {
    let due = item.dueDateComponents
    self.init(
      id: item.calendarItemIdentifier,
      listId: item.calendar?.calendarIdentifier,
      title: item.title ?? "",
      notes: item.notes,
      dueMillis: due.flatMap { ($0.calendar ?? .gregorian).date(from: $0) }?.millis,
      isAllDay: due != nil && due?.hour == nil,
      isCompleted: item.isCompleted,
      completedMillis: item.completionDate?.millis,
      priority: Int64(item.priority),
      url: item.url?.absoluteString
    )
  }

  /// Of the Gregorian calendar, also where the phone shows another one: the system ends the app for
  /// a date of any other.
  func dueComponents() -> DateComponents? {
    guard let dueMillis else { return nil }
    let calendar = Calendar.gregorian
    let parts: Set<Calendar.Component> =
      isAllDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
    var components = calendar.dateComponents(parts, from: Date(millis: dueMillis))
    components.calendar = calendar
    if !isAllDay { components.timeZone = calendar.timeZone }
    return components
  }
}

extension Calendar {
  /// With the time zone of the phone.
  fileprivate static var gregorian: Calendar { Calendar(identifier: .gregorian) }
}

extension ReminderQuery {
  /// Those with a date first, the next one on top.
  func select(from reminders: [Reminder]) -> [Reminder] {
    let words = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let matches = reminders.filter { reminder in
      if reminder.isCompleted, !includeCompleted { return false }
      if let dueFromMillis, (reminder.dueMillis ?? .min) < dueFromMillis { return false }
      if let dueToMillis, (reminder.dueMillis ?? .max) > dueToMillis { return false }
      guard !words.isEmpty else { return true }
      return [reminder.title, reminder.notes ?? ""].contains {
        $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
      }
    }
    let sorted = matches.sorted { a, b in
      (a.dueMillis ?? .max, a.title) < (b.dueMillis ?? .max, b.title)
    }
    return Array(sorted.prefix(Int(max(0, limit))))
  }
}
