import UserNotifications
import XCTest

@testable import fc_native

final class ReminderTests: XCTestCase {
  private func reminder(
    _ id: String = "reminder:1", at: Date = Date(), hour: Int64? = nil, weekdays: [Int64] = []
  ) -> ReminderSpec {
    ReminderSpec(
      notice: NoticeSpec(
        id: id, topic: .reminders, title: "Call Ana", body: "About the keys", hiddenText: "Agent",
        buttons: [], payload: "chat", isSilent: false, atMillis: 0),
      atMillis: Int64(at.timeIntervalSince1970) * 1000, hour: hour, minute: hour.map { _ in 30 },
      weekdays: weekdays, details: "{}")
  }

  func testOnceIsAMomentWhereverThePhoneIs() throws {
    let at = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 86_400).rounded(.down))
    let request = try XCTUnwrap(ReminderRequests.of(reminder(at: at)).first)
    let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
    XCTAssertFalse(trigger.repeats)
    XCTAssertEqual(trigger.dateComponents.timeZone?.secondsFromGMT(), 0)
    XCTAssertEqual(trigger.nextTriggerDate(), at)
    XCTAssertEqual(request.content.title, "Call Ana")
    XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
  }

  func testEveryDayIsOneRequestAndSomeDaysAreSeveral() throws {
    let daily = ReminderRequests.of(reminder(hour: 9, weekdays: [1, 2, 3, 4, 5, 6, 7]))
    XCTAssertEqual(daily.count, 1)
    let every = try XCTUnwrap(daily[0].trigger as? UNCalendarNotificationTrigger)
    XCTAssertTrue(every.repeats)
    XCTAssertNil(every.dateComponents.weekday)
    XCTAssertNil(every.dateComponents.timeZone)

    let some = ReminderRequests.of(reminder(hour: 9, weekdays: [1, 7]))
    let triggers = some.compactMap { $0.trigger as? UNCalendarNotificationTrigger }
    // Monday is their second day, and Sunday the first.
    XCTAssertEqual(triggers.map(\.dateComponents.weekday), [2, 1])
    XCTAssertEqual(Set(some.map(\.identifier)).count, 2)
  }

  func testWhatIsKeptReadsAsWhatWasAsked() throws {
    let requests =
      ReminderRequests.of(reminder("a", at: Date().addingTimeInterval(3_600)))
      + ReminderRequests.of(reminder("b", hour: 9, weekdays: [2, 4]))
    let kept = ReminderRequests.kept(requests).sorted { $0.id < $1.id }
    XCTAssertEqual(kept.map(\.id), ["a", "b"])
    XCTAssertNil(kept[0].hour)
    XCTAssertEqual(kept[0].details, "{}")
    XCTAssertEqual(kept[1].hour, 9)
    XCTAssertEqual(kept[1].minute, 30)
    XCTAssertEqual(kept[1].weekdays, [2, 4])
    let first = requests.dropFirst()
      .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.min()
    XCTAssertEqual(
      Double(kept[1].atMillis) / 1000, try XCTUnwrap(first).timeIntervalSince1970, accuracy: 1)
  }

  func testTheNamesOfRequestsLeadToTheirReminderAndAreNotThatOfTheNotice() {
    for request in ReminderRequests.of(reminder("a", hour: 9, weekdays: [1, 2])) {
      XCTAssertNotEqual(request.identifier, "a")
      XCTAssertTrue(ReminderRequests.isOf("a", request.identifier))
      XCTAssertFalse(ReminderRequests.isOf("b", request.identifier))
    }
  }

  func testWhatVersionOneLeftIsSeen() throws {
    let content = UNMutableNotificationContent()
    content.title = "Old"
    let tomorrow = Calendar.current.dateComponents(
      [.year, .month, .day, .hour, .minute], from: Date().addingTimeInterval(86_400))
    let old = UNNotificationRequest(
      identifier: "1001", content: content,
      trigger: UNCalendarNotificationTrigger(dateMatching: tomorrow, repeats: false))
    let share = UNNotificationRequest(identifier: "share", content: content, trigger: nil)
    let kept = ReminderRequests.kept([old, share])
    XCTAssertEqual(kept.map(\.id), ["1001"])
    XCTAssertEqual(kept[0].title, "Old")
    XCTAssertEqual(kept[0].details, "")
    XCTAssertTrue(ReminderRequests.isOf("1001", "1001"))
  }
}
