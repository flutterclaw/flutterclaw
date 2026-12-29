import UIKit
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
    var finished: [String] = []
    /// The system thinks about a request until it is told to go on.
    var requests = AsyncStream<Void>.makeStream()
    let didStart = XCTestExpectation(description: "The system gives time")
    let didFinish = XCTestExpectation(description: "The time is given back")

    func start(_ lease: NativeLease) async {
      for await _ in requests.stream { break }
      covered.insert(lease.id)
      didStart.fulfill()
    }

    func covers(_ leaseId: String) -> Bool { covered.contains(leaseId) }
    func report(_ leaseId: String, done: Int, total: Int, subtitle: String) {}
    func finish(_ leaseId: String) {
      finished.append(leaseId)
      if covered.remove(leaseId) != nil { didFinish.fulfill() }
    }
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
    leases.acquire(lease("a"))
    leases.acquire(lease("b"))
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
    leases.acquire(lease("b"))
    leases.acquire(lease("a"))
    time.onRunningOut?()
    time.onRunningOut?()
    XCTAssertEqual(expired, ["a", "b"])
    XCTAssertTrue(leases.isEmpty)
  }

  /// An agent that handed out a part of its work waits for those who do it.
  @MainActor
  func testWorkOfTheUserKeepsTheOthersGoing() async {
    let time = Time()
    let extender = Extender()
    let leases = Leases(time: time, extender: extender, isInBackground: false)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    leases.acquire(lease("user", isUserStarted: true))
    leases.acquire(lease("other"))
    extender.requests.continuation.yield()
    await fulfillment(of: [extender.didStart], timeout: 10)
    leases.didEnterBackground()
    time.onRunningOut?()
    XCTAssertEqual(expired, [])
    XCTAssertEqual(time.begun, 1)
    extender.onEnded?("user")
    XCTAssertEqual(expired, ["user"])
    XCTAssertEqual(extender.covered, [])
    XCTAssertEqual(time.begun, 2, "The others get what is left")
    time.onRunningOut?()
    XCTAssertEqual(expired, ["user", "other"])
    XCTAssertTrue(leases.isEmpty)
  }

  @MainActor
  func testNobodyWaitsUntilTheSystemHasThoughtAboutMoreTime() async {
    let extender = Extender()
    let leases = Leases(time: Time(), extender: extender, isInBackground: false)
    leases.acquire(lease("short", isUserStarted: true))
    XCTAssertFalse(leases.isEmpty)
    leases.release("short")
    XCTAssertTrue(leases.isEmpty)
    XCTAssertEqual(extender.finished, ["short"])
    // It comes too late, and is given back.
    extender.requests.continuation.yield()
    await fulfillment(of: [extender.didStart, extender.didFinish], timeout: 10)
    XCTAssertEqual(extender.covered, [])
  }

  @MainActor
  func testDartIsStartedAlsoWhenItWasNeededTooEarly() {
    let starter = DartStarter()
    var starts = 0
    starter.ensure()
    starter.start = { starts += 1 }
    XCTAssertEqual(starts, 1)
    let plugin = NSObject()
    starter.didStart(plugin)
    starter.ensure()
    XCTAssertEqual(starts, 1)
  }

  func testTheFirstAlarmNeedsNoFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let book = AlarmBook(folder: folder)
    try book.add("a", label: "Tea", keeping: [])
    try book.add("b", label: "Eggs", keeping: ["a"])
    XCTAssertEqual(book.label(of: "a"), "Tea")
    try book.add("c", label: "Rice", keeping: ["b"])
    XCTAssertEqual(book.label(of: "a"), "")
  }

  /// The system ends the app for a date of another calendar.
  func testRemindersAreDueInTheGregorianCalendar() throws {
    let day = Reminder(
      id: "", listId: nil, title: "Tea", notes: nil, dueMillis: 1_785_000_000_000, isAllDay: false,
      isCompleted: false, completedMillis: nil, priority: 0, url: nil)
    let due = try XCTUnwrap(day.dueComponents())
    XCTAssertEqual(due.calendar?.identifier, .gregorian)
    XCTAssertEqual(due.year, 2026)
    XCTAssertEqual(due.calendar?.date(from: due), Date(timeIntervalSince1970: 1_785_000_000))
  }

  @MainActor
  func testRunningTaskKeepsLeasesAfterTheTimeIsOver() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: true)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    leases.gain(.wake)
    leases.acquire(lease("a"))
    time.onRunningOut?()
    XCTAssertEqual(expired, [])
    leases.lose(.wake)
    XCTAssertEqual(expired, ["a"])
  }

  /// What needs a moment before the app is suspended, such as the machine with Linux, gets it then.
  @MainActor
  func testTheAppIsFreeOnceNothingHoldsItInTheBackground() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: false)
    var free = 0
    leases.onFree = { free += 1 }
    leases.acquire(lease("a"))
    leases.release("a")
    XCTAssertEqual(free, 0, "It is on the screen")
    leases.acquire(lease("b"))
    leases.didEnterBackground()
    XCTAssertEqual(free, 0)
    leases.release("b")
    XCTAssertEqual(free, 1)
    leases.willEnterForeground()
    leases.didEnterBackground()
    XCTAssertEqual(free, 2)
    // A background task of the system goes on without a lease.
    leases.gain(.wake)
    leases.acquire(lease("c"))
    leases.release("c")
    XCTAssertEqual(free, 2)
    leases.lose(.wake)
    XCTAssertEqual(free, 3)
    leases.acquire(lease("d"))
    time.onRunningOut?()
    XCTAssertEqual(free, 4)
    leases.willEnterForeground()
    leases.gain(.hold)
    leases.didEnterBackground()
    leases.acquire(lease("e"))
    leases.release("e")
    XCTAssertEqual(free, 4, "The app is held and goes on")
    leases.loseHold()
    time.onRunningOut?()
    XCTAssertEqual(free, 5)
  }

  /// The app is held, so nobody counts seconds until that ends.
  @MainActor
  func testHeldAppTakesTimeOnlyWhenTheHoldIsLost() async {
    let time = Time()
    let leases = Leases(time: time, extender: nil, isInBackground: false)
    var expired: [String] = []
    leases.onExpired = { expired.append($0) }
    leases.acquire(lease("a"))
    leases.gain(.hold)
    leases.didEnterBackground()
    XCTAssertEqual(time.begun, 0)
    leases.loseHold()
    XCTAssertEqual(time.begun, 1)
    XCTAssertEqual(expired, [])
    leases.gain(.hold)
    XCTAssertEqual(time.ended, 1)
    leases.loseHold()
    time.onRunningOut?()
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

/// The light of the screen in server mode.
final class DimmerTests: XCTestCase {
  @MainActor
  private final class Light: ScreenLight {
    var brightness: CGFloat = 0.8
  }

  @MainActor
  func testTheLightOfTheUserIsBackWheneverTheAppIsNotInFront() {
    let center = NotificationCenter()
    let light = Light()
    let dimmer = ScreenDimmer(center: center, screen: { light }, isInBackground: { false })
    dimmer.set(true)
    XCTAssertEqual(light.brightness, ScreenDimmer.low)
    center.post(name: UIApplication.willResignActiveNotification, object: nil)
    XCTAssertEqual(light.brightness, 0.8)
    // Changed in Control Center meanwhile.
    light.brightness = 0.6
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(light.brightness, ScreenDimmer.low)
    dimmer.set(false)
    XCTAssertEqual(light.brightness, 0.6)
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(light.brightness, 0.6)
  }
}
