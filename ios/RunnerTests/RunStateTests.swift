import XCTest

@testable import fc_native

final class RunStateTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 2_000)

  private func run(
    _ phase: RunPhase, title: String = "Title", step: String = "Step", done: Int64? = nil,
    total: Int64? = nil, buttons: Int = 0
  ) -> RunSpec {
    RunSpec(
      id: "run", agent: NoticeAgent(id: "a", name: "Agent", color: 0xFF00_0000),
      orbColors: [1, 2, 3], title: title, step: step, phase: phase, startedAtMillis: 1_000_000,
      stepsDone: done, stepsTotal: total,
      buttons: (0..<buttons).map {
        NoticeButton(
          id: "\($0)", label: "Button", isDestructive: false, needsUnlock: true,
          replyHint: $0 == 0 ? "Answer" : nil, opensApp: false)
      },
      payload: "p", tint: NoticeTint(light: 0xFF11_2233, dark: 0xFF44_5566))
  }

  func testPhases() {
    let phases = [RunPhase.working, .needsYou, .done, .failed].map {
      RunState(run($0), now: now).phase
    }
    XCTAssertEqual(phases, [.working, .needsYou, .done, .failed])
  }

  func testClockStopsWhenTheRunIsOver() {
    XCTAssertNil(RunState(run(.working), now: now).endedAt)
    XCTAssertEqual(RunState(run(.done), now: now).endedAt, now)
    XCTAssertEqual(RunState(run(.working), now: now).startedAt, Date(timeIntervalSince1970: 1_000))
  }

  func testButtons() {
    let state = RunState(run(.needsYou, buttons: 5), now: now)
    XCTAssertEqual(state.buttons.map(\.id), ["0", "1", "2"], "More do not fit")
    XCTAssertEqual(state.buttons.map(\.opensApp), [true, false, false])
    XCTAssertEqual(RunState(run(.failed, buttons: 2), now: now).buttons, [])
    var review = run(.needsYou, buttons: 2)
    review.buttons[1].opensApp = true
    XCTAssertEqual(RunState(review, now: now).buttons.map(\.opensApp), [true, true])
  }

  func testProgressNeedsBothNumbers() {
    XCTAssertEqual(RunState(run(.working, done: 1, total: 4), now: now).fraction, 0.25)
    XCTAssertEqual(RunState(run(.working, done: 9, total: 4), now: now).fraction, 1)
    XCTAssertNil(RunState(run(.working, done: 1), now: now).fraction)
    XCTAssertNil(RunState(run(.working, done: 0, total: 0), now: now).fraction)
  }

  func testOnlyWorkingGoesStale() {
    XCTAssertNotNil(RunState(run(.working), now: now).staleDate)
    XCTAssertNil(RunState(run(.needsYou), now: now).staleDate)
  }

  /// ActivityKit refuses more than 4 KB, however long the characters are.
  func testLongTextsFitIntoAnActivity() throws {
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
    for word in ["word ", "\u{5B57}", family] {
      let long = String(repeating: word, count: 1_000)
      let state = RunState(run(.needsYou, title: long, step: long, buttons: 3), now: now)
      XCTAssertTrue(state.step.hasSuffix("\u{2026}"))
      XCTAssertTrue(long.hasPrefix(state.step.dropLast()), "No character is cut in two")
      XCTAssertLessThan(try JSONEncoder().encode(state).count, 2_000)
    }
    XCTAssertEqual(RunState(run(.working), now: now).step, "Step")
  }
}

/// What version 1 has left on the lock screen is found by these names.
@available(iOS 16.1, *)
final class RunsOfVersion1Tests: XCTestCase {
  func testTheShapeIsThatOfThePlugin() throws {
    XCTAssertEqual(
      String(describing: LiveActivitiesAppAttributes.self), "LiveActivitiesAppAttributes")
    let id = "6F1C0A52-7C1D-4C62-9F6E-2A1F0F4D9B11"
    let attributes = try JSONDecoder().decode(
      LiveActivitiesAppAttributes.self, from: Data(#"{"id":"\#(id)"}"#.utf8))
    XCTAssertEqual(attributes.id.uuidString, id)
    let state = try JSONDecoder().decode(
      LiveActivitiesAppAttributes.ContentState.self,
      from: Data(#"{"appGroupId":"group.ai.flutterclaw"}"#.utf8))
    XCTAssertEqual(state.appGroupId, "group.ai.flutterclaw")
  }
}
