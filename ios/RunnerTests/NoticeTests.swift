import UserNotifications
import XCTest

@testable import fc_native

final class NoticeTests: XCTestCase {
  private let allow = NoticeButton(
    id: "allow", label: "Allow", isDestructive: false, needsUnlock: true, opensApp: false)
  private let deny = NoticeButton(
    id: "deny", label: "Deny", isDestructive: true, needsUnlock: false, opensApp: false)
  private let reply = NoticeButton(
    id: "reply", label: "Reply", isDestructive: false, needsUnlock: false, replyHint: "Message",
    opensApp: false)

  private func notice(
    _ id: String = "one", topic: NoticeTopic = .approvals, buttons: [NoticeButton] = [],
    isSilent: Bool = false, expiresInSeconds: Int64? = nil
  ) -> NoticeSpec {
    NoticeSpec(
      id: id, topic: topic, threadId: "chat", title: "Title \(id)", body: "Body",
      hiddenText: "Agent", buttons: buttons, payload: "payload", isSilent: isSilent,
      atMillis: 0, expiresInSeconds: expiresInSeconds)
  }

  func testNoticesWithTheSameButtonsShareACategory() {
    let first = NoticeCategory(notice("one", buttons: [allow, deny]))
    let second = NoticeCategory(notice("two", topic: .questions, buttons: [allow, deny]))
    XCTAssertEqual(first.identifier, second.identifier)
    XCTAssertTrue(first.identifier.hasPrefix(NoticeCategory.prefix))
  }

  func testEveryDifferenceMakesAnotherCategory() {
    var unlocked = allow
    unlocked.needsUnlock = false
    var renamed = allow
    renamed.label = "Yes"
    var opening = allow
    opening.opensApp = true
    let sets = [
      [], [allow], [allow, deny], [deny, allow], [unlocked], [renamed], [opening], [reply],
    ]
    let names = Set(sets.map { NoticeCategory(notice(buttons: $0)).identifier })
    XCTAssertEqual(names.count, sets.count)
  }

  func testButtonsKeepWhatTheyNeed() throws {
    let actions = NoticeCategory(notice(buttons: [allow, deny, reply])).category.actions
    XCTAssertEqual(actions.map(\.identifier), ["allow", "deny", "reply"])
    XCTAssertEqual(actions[0].options, .authenticationRequired)
    XCTAssertEqual(actions[1].options, .destructive)
    for action in actions { XCTAssertFalse(action.options.contains(.foreground)) }
    let text = try XCTUnwrap(actions[2] as? UNTextInputNotificationAction)
    XCTAssertEqual(text.textInputPlaceholder, "Message")
  }

  func testAButtonForTheAppOpensItAndIsNoAnswer() {
    var opening = allow
    opening.opensApp = true
    let actions = NoticeCategory(notice(buttons: [opening, deny])).category.actions
    XCTAssertEqual(actions[0].options, .foreground)
    XCTAssertTrue(actions[0].identifier.hasPrefix(NoticeCategory.opening))
    XCTAssertFalse(actions[1].identifier.hasPrefix(NoticeCategory.opening))
  }

  func testOnlyWhatAnAgentWaitsForBreaksThroughAFocus() {
    let waiting = [NoticeTopic.approvals, .questions, .reminders]
    XCTAssertTrue(
      waiting.allSatisfy { NoticeContent.level(of: notice(topic: $0)) == .timeSensitive })
    let levels = [NoticeTopic.replies, .routines, .problems, .status]
      .map { NoticeContent.level(of: notice(topic: $0)) }
    XCTAssertEqual(levels, [.active, .active, .active, .passive])
    XCTAssertEqual(NoticeContent.level(of: notice(isSilent: true)), .passive)
  }

  func testContentCarriesWhatComesBackWithAnAnswer() throws {
    let now = Date(timeIntervalSince1970: 1_000)
    let content = NoticeContent.make(notice(buttons: [allow], expiresInSeconds: 60), now: now)
    XCTAssertEqual(content.threadIdentifier, "chat")
    XCTAssertNotNil(content.sound)
    let info = try XCTUnwrap(NoticeContent.Info(content.userInfo))
    XCTAssertEqual(
      info,
      NoticeContent.Info(
        id: "one", payload: "payload", expiresAt: Date(timeIntervalSince1970: 1_060)))
  }

  func testTheNotificationOfTheShareSheetIsNoAnswer() {
    XCTAssertNil(NoticeContent.Info(["payload": "something else"]))
  }

  func testANoticeThatWasDismissedOnItsWayDoesNotAppear() {
    var queue = NoticeQueue()
    let first = queue.begin("a", threadId: "t")
    XCTAssertEqual(queue.fate(of: "a", first), .current)
    let second = queue.begin("a", threadId: "t")
    XCTAssertEqual(queue.fate(of: "a", first), .replaced)
    queue.end("a", first)
    XCTAssertEqual(queue.fate(of: "a", second), .current)
    queue.dismiss("a")
    XCTAssertEqual(queue.fate(of: "a", second), .dismissed)

    let one = queue.begin("b", threadId: "t")
    let other = queue.begin("c", threadId: nil)
    queue.dismissThread("t")
    XCTAssertEqual(queue.fate(of: "b", one), .dismissed)
    XCTAssertEqual(queue.fate(of: "c", other), .current)
  }
}
