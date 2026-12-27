import XCTest

@testable import fc_native

/// Leases, questions of the system and progress.
final class WorkTests: XCTestCase {
  @MainActor
  private final class Time: BackgroundTimeSource {
    var onRunningOut: (() -> Void)?
    var begun = 0
    var ended = 0
    func begin() { begun += 1 }
    func end() { ended += 1 }
  }

  @MainActor
  private final class Extender: WorkExtender {
    var onEnded: ((String) -> Void)?
    var covered: Set<String> = []
    func start(_ lease: NativeLease) async { covered.insert(lease.id) }
    func covers(_ leaseId: String) -> Bool { covered.contains(leaseId) }
    func report(_ leaseId: String, done: Int, total: Int, subtitle: String) {}
    func finish(_ leaseId: String) { covered.remove(leaseId) }
  }

  private func lease(_ id: String, isUserStarted: Bool = false) -> NativeLease {
    NativeLease(
      id: id, kind: .turn, limitSeconds: 600, title: "", subtitle: "", isUserStarted: isUserStarted)
  }

  @MainActor
  func testLeaseTakesTimeOnlyInTheBackground() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: false)
    var changes: [Bool] = []
    leases.onEmptyChanged = { changes.append($0) }
    await leases.acquire(lease("a"))
    await leases.acquire(lease("b"))
    XCTAssertEqual(time.begun, 0)
    leases.didEnterBackground()
    XCTAssertEqual(time.begun, 1)
    leases.willEnterForeground()
    XCTAssertEqual(time.ended, 1)
    leases.release("a")
    leases.release("b")
    leases.release("b")
    XCTAssertEqual(changes, [false, true])
  }

  @MainActor
  func testEndOfTheTimeEndsEveryLeaseOnce() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: true)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    await leases.acquire(lease("b"))
    await leases.acquire(lease("a"))
    time.onRunningOut?()
    time.onRunningOut?()
    XCTAssertEqual(expired, ["a", "b"])
    XCTAssertTrue(leases.isEmpty)
  }

  @MainActor
  func testWorkOfTheUserOutlivesTheCommonTime() async {
    let time = Time()
    let extender = Extender()
    let leases = Leases(time: time, extender: extender, isInBackground: false)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    await leases.acquire(lease("user", isUserStarted: true))
    await leases.acquire(lease("other"))
    leases.didEnterBackground()
    time.onRunningOut?()
    XCTAssertEqual(expired, ["other"])
    XCTAssertFalse(leases.isEmpty)
    extender.onEnded?("user")
    XCTAssertEqual(expired, ["other", "user"])
    XCTAssertEqual(extender.covered, [])
  }

  @MainActor
  func testRunningTaskKeepsLeasesAfterTheTimeIsOver() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: true)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    leases.gain(.wake)
    await leases.acquire(lease("a"))
    time.onRunningOut?()
    XCTAssertEqual(expired, [])
    leases.lose(.wake)
    XCTAssertEqual(expired, ["a"])
  }

  @MainActor
  func testQuestionGetsTheAnswerOfDart() async {
    var sent: [NativeRequest] = []
    var requests: Requests?
    requests = Requests { request in
      sent.append(request)
      requests?.answer(request.id, .done, "42")
      requests?.answer(request.id, .failed, "too late")
    }
    let answer = await requests?.ask(
      .ask, agentId: "a", routineId: nil, text: "What?", seconds: 5)
    XCTAssertEqual(answer?.outcome, .done)
    XCTAssertEqual(answer?.text, "42")
    XCTAssertEqual(sent.map(\.text), ["What?"])
  }

  @MainActor
  func testQuestionWithoutAnAnswerGoesOnWithoutTheCaller() async {
    let requests = Requests { _ in }
    let answer = await requests.ask(
      .runRoutine, agentId: nil, routineId: "r", text: "", seconds: 1)
    XCTAssertEqual(answer.outcome, .continues)
  }

  func testProgressAlwaysMovesAndNeverEndsByItself() {
    var progress = WorkProgress()
    var last = 0
    for _ in 0..<5_000 {
      progress.report(done: 0, total: 0)
      XCTAssertGreaterThanOrEqual(progress.completed, last)
      last = progress.completed
    }
    XCTAssertEqual(last, WorkProgress.total - 1)

    var known = WorkProgress()
    known.report(done: 3, total: 4)
    XCTAssertEqual(known.completed, 750)
    known.report(done: 1, total: 4)
    XCTAssertGreaterThan(known.completed, 750)
  }
}
