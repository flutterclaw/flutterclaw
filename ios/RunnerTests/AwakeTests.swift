import AVFAudio
import XCTest

@testable import fc_native

/// The sound of the test. It does what the system lets it do.
@MainActor
private final class Sound: HoldSound {
  var isPlaying = false
  var onInterrupted: (() -> Void)?
  var onChance: (() -> Void)?
  var onStopped: (() -> Void)?

  /// Something more important has the sound of the phone.
  var isTaken = false
  private(set) var setUps = 0
  private(set) var givenBack = 0

  func begin(setsUp: Bool) throws {
    if isTaken { throw NativeError(code: "failed", message: nil, details: nil) }
    if setsUp { setUps += 1 }
    isPlaying = true
  }

  func pause() { isPlaying = false }

  func giveBack() {
    isPlaying = false
    givenBack += 1
  }

  func end() { isPlaying = false }
}

@MainActor
private final class Bench {
  let sound = Sound()
  private(set) var held: [Bool] = []
  private(set) var losses = 0
  private(set) var returns = 0
  private(set) var givenUp = 0
  private(set) var trying = 0

  /// What waits for its time.
  private(set) var pauses: [TimeInterval] = []
  private var planned: [@MainActor @Sendable () -> Void] = []

  private(set) lazy var hold = BackgroundHold(
    isInBackground: false,
    makeSound: { [unowned self] in self.sound },
    later: { [unowned self] seconds, work in
      self.pauses.append(seconds)
      self.planned.append(work)
    })

  init() {
    hold.onHolding = { [unowned self] in self.held.append($0) }
    hold.onLost = { [unowned self] in self.losses += 1 }
    hold.onBack = { [unowned self] in self.returns += 1 }
    hold.onGivenUp = { [unowned self] in self.givenUp += 1 }
    hold.onTrying = { [unowned self] in self.trying += 1 }
  }

  /// The user has left the app while it was asked for.
  func leave() throws {
    try hold.start()
    hold.didEnterBackground()
  }

  /// The pauses that are planned now are over.
  func passTime() {
    let due = planned
    planned = []
    for work in due { work() }
  }
}

/// An app that goes on behind others, with a sound that the test makes.
final class BackgroundHoldTests: XCTestCase {
  @MainActor
  func testSoundsOnlyWhileTheAppIsAwayAndAskedForIt() throws {
    let bench = Bench()
    bench.hold.didEnterBackground()
    XCTAssertFalse(bench.sound.isPlaying)
    bench.hold.willEnterForeground()
    try bench.hold.start()
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertNotNil(bench.hold.startedAt)
    bench.hold.didEnterBackground()
    XCTAssertTrue(bench.sound.isPlaying)
    bench.hold.willEnterForeground()
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertNotNil(bench.hold.startedAt)
    bench.hold.didEnterBackground()
    bench.hold.stop()
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertNil(bench.hold.startedAt)
    XCTAssertEqual(bench.held, [true, false, true, false])
    XCTAssertEqual(bench.losses, 0)
    XCTAssertEqual(bench.pauses, [])
  }

  @MainActor
  func testGoesOnWhenATelephoneCallIsOver() throws {
    let bench = Bench()
    try bench.leave()
    bench.sound.isTaken = true
    bench.sound.onInterrupted?()
    XCTAssertEqual(bench.held, [true, false])
    XCTAssertEqual(bench.losses, 1)
    XCTAssertNil(bench.hold.startedAt)
    XCTAssertThrowsError(try bench.hold.start()) {
      XCTAssertEqual(($0 as? NativeError)?.code, "background")
    }
    bench.sound.isTaken = false
    bench.sound.onChance?()
    XCTAssertTrue(bench.sound.isPlaying)
    XCTAssertEqual(bench.held, [true, false, true])
    XCTAssertEqual(bench.returns, 1)
    XCTAssertEqual(bench.trying, 2)
    XCTAssertNotNil(bench.hold.startedAt)
    // The tries that were planned mean nothing now, and there is nothing to come back to.
    bench.passTime()
    bench.sound.onChance?()
    XCTAssertEqual(bench.returns, 1)
    XCTAssertEqual(bench.held, [true, false, true])
  }

  /// Not every interruption tells that it is over.
  @MainActor
  func testTriesAFewTimesByItselfAndThenWaitsForTheSystem() throws {
    let bench = Bench()
    try bench.leave()
    bench.sound.isTaken = true
    bench.sound.onInterrupted?()
    for _ in 0..<10 { bench.passTime() }
    XCTAssertEqual(bench.pauses, BackgroundHold.pauses)
    XCTAssertLessThan(BackgroundHold.pauses.reduce(0, +), 25)
    XCTAssertEqual(bench.givenUp, 1)
    XCTAssertEqual(bench.returns, 0)
    bench.sound.onChance?()
    XCTAssertEqual(bench.pauses.count, BackgroundHold.pauses.count + 1)
    bench.sound.isTaken = false
    bench.passTime()
    XCTAssertEqual(bench.returns, 1)
    XCTAssertTrue(bench.sound.isPlaying)
  }

  @MainActor
  func testDoesNotComeBackWhenNobodyWantsItAnyMore() throws {
    let bench = Bench()
    try bench.leave()
    bench.sound.onInterrupted?()
    bench.hold.stop()
    bench.passTime()
    bench.sound.onChance?()
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertEqual(bench.held, [true, false])
    XCTAssertEqual(bench.returns, 0)
  }

  @MainActor
  func testComesBackWithTheUser() throws {
    let bench = Bench()
    try bench.leave()
    bench.sound.isTaken = true
    bench.sound.onInterrupted?()
    bench.hold.willEnterForeground()
    XCTAssertEqual(bench.returns, 1)
    XCTAssertNotNil(bench.hold.startedAt)
    bench.sound.isTaken = false
    bench.hold.didEnterBackground()
    XCTAssertTrue(bench.sound.isPlaying)
  }

  @MainActor
  func testASoundThatStoppedByItselfGoesOn() throws {
    let bench = Bench()
    try bench.leave()
    bench.sound.isPlaying = false
    bench.sound.onStopped?()
    XCTAssertTrue(bench.sound.isPlaying)
    XCTAssertEqual(bench.losses, 0)
  }

  @MainActor
  func testTheSessionBelongsToWhoeverElseSounds() throws {
    let bench = Bench()
    try bench.leave()
    XCTAssertEqual(bench.sound.setUps, 1)
    bench.hold.setUse(.app)
    XCTAssertTrue(bench.sound.isPlaying)
    bench.sound.isPlaying = false
    bench.sound.onStopped?()
    XCTAssertTrue(bench.sound.isPlaying)
    bench.hold.setUse(.call)
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertEqual(bench.sound.setUps, 1)
    XCTAssertEqual(bench.sound.givenBack, 0)
    bench.hold.setUse(.none)
    XCTAssertTrue(bench.sound.isPlaying)
    XCTAssertEqual(bench.sound.setUps, 2)
    XCTAssertEqual(bench.sound.givenBack, 1)
    XCTAssertEqual(bench.held, [true])
  }

  /// The telephone rings while the user talks with an agent. That ends the call of the agent.
  @MainActor
  func testGoesOnAfterACallThatWasInterrupted() throws {
    let bench = Bench()
    try bench.leave()
    bench.hold.setUse(.call)
    bench.sound.onInterrupted?()
    bench.passTime()
    XCTAssertEqual(bench.held, [true, false])
    bench.hold.setUse(.none)
    XCTAssertTrue(bench.sound.isPlaying)
    XCTAssertEqual(bench.held, [true, false, true])
    XCTAssertEqual(bench.returns, 1)
  }

  /// Another app plays now, and music of an agent must not take the sound back from it.
  @MainActor
  func testMixesWithWhatInterruptedTheMusicOfAnAgent() throws {
    let bench = Bench()
    try bench.leave()
    bench.hold.setUse(.app)
    bench.sound.onInterrupted?()
    bench.passTime()
    XCTAssertTrue(bench.sound.isPlaying)
    XCTAssertEqual(bench.sound.setUps, 2)
  }

  @MainActor
  func testWithoutItTheSoundIsOnlyGivenBack() {
    let bench = Bench()
    bench.hold.setUse(.app)
    bench.hold.setUse(.none)
    XCTAssertEqual(bench.sound.givenBack, 1)
    XCTAssertEqual(bench.sound.setUps, 0)
    XCTAssertEqual(bench.held, [])
  }

  func testSilenceIsASoundForTheSystem() throws {
    let player = try AVAudioPlayer(data: Silence.wave(seconds: 2))
    XCTAssertEqual(player.duration, 2, accuracy: 0.01)
    XCTAssertEqual(player.numberOfChannels, 1)
  }
}

/// What the lock screen says about it.
final class AwakeServiceTests: XCTestCase {
  @MainActor
  private final class Display: RunDisplay {
    enum Call: Equatable { case shown(String), doubted, ended, endedAtOnce }

    private(set) var calls: [Call] = []
    let hasChanged = XCTestExpectation(description: "The lock screen was told")

    func show(_ run: RunSpec) async -> Bool { false }
    func end(_ run: RunSpec, linger: TimeInterval) async {}
    func clear() async {}

    func showService(_ notice: NativeServiceNotice, since: Date) async {
      add(.shown(notice.text))
    }

    func doubtService() async { add(.doubted) }
    func endService() async { add(.ended) }
    func endAtOnce() { add(.endedAtOnce) }

    private func add(_ call: Call) {
      calls.append(call)
      hasChanged.fulfill()
    }
  }

  private func notice(_ text: String = "WhatsApp") -> NativeServiceNotice {
    NativeServiceNotice(
      title: "Lola is here for you", text: text, usesMicrophone: false, isLasting: true,
      askLabel: "Ask", talkLabel: "Talk", agentId: "phone/lola",
      orbColors: [0xFF00_0001, 0xFF00_0002, 0xFF00_0003],
      tint: NativeTint(light: 0xFF11_2233, dark: 0xFF44_5566))
  }

  @MainActor
  func testIsShownWhileItGoesOnAndEndsWithIt() async throws {
    let bench = Bench()
    let display = Display()
    display.hasChanged.expectedFulfillmentCount = 3
    let service = AwakeService(hold: bench.hold, display: display)
    service.update(notice("Nobody asked for it"))
    try service.start(notice())
    service.update(notice("Telegram"))
    service.stop()
    service.stop()
    await fulfillment(of: [display.hasChanged], timeout: 10)
    XCTAssertEqual(display.calls, [.shown("WhatsApp"), .shown("Telegram"), .ended])
  }

  @MainActor
  func testStopOnTheLockScreenHoldsUntilTheAppIsOpened() throws {
    let bench = Bench()
    let service = AwakeService(hold: bench.hold, display: nil)
    var stops: [NativeServiceStop] = []
    service.onStopped = { stops.append($0) }
    try service.start(notice())
    bench.hold.didEnterBackground()
    service.stopForUser()
    XCTAssertEqual(stops, [.user])
    XCTAssertFalse(bench.sound.isPlaying)
    XCTAssertTrue(service.wasStoppedByUser)
    service.didBecomeActive()
    XCTAssertFalse(service.wasStoppedByUser)
    XCTAssertNil(service.startedAt)
  }

  @MainActor
  func testTellsWhenTheSystemEndsItAndWhenItIsBack() throws {
    let bench = Bench()
    let service = AwakeService(hold: bench.hold, display: nil)
    var told: [String] = []
    service.onStopped = { told.append("\($0)") }
    service.onBack = { told.append("back") }
    try service.start(notice())
    bench.hold.didEnterBackground()
    bench.sound.onInterrupted?()
    XCTAssertNil(service.startedAt)
    bench.passTime()
    XCTAssertEqual(told, ["system", "back"])
    XCTAssertNotNil(service.startedAt)
  }

  @MainActor
  func testNothingOutlivesTheApp() throws {
    let bench = Bench()
    let display = Display()
    let service = AwakeService(hold: bench.hold, display: display)
    service.willTerminate()
    XCTAssertEqual(display.calls, [])
    try service.start(notice())
    service.willTerminate()
    XCTAssertEqual(display.calls, [.endedAtOnce])
  }

  func testTheServiceShowsTheAgentWithoutAButtonToEndItAndGrowsOld() {
    let state = RunState(notice(), since: Date(timeIntervalSince1970: 1), look: nil)
    XCTAssertEqual(state.phase, .answering)
    XCTAssertEqual(state.buttons.map(\.label), ["Ask", "Talk"])
    XCTAssertTrue(state.buttons.allSatisfy(\.opensApp))
    XCTAssertEqual(state.orb, [0xFF00_0001, 0xFF00_0002, 0xFF00_0003])
    XCTAssertEqual(state.tint, Tint(light: 0xFF11_2233, dark: 0xFF44_5566))
    XCTAssertEqual(state.payload, "phone/lola")
    XCTAssertNotNil(state.staleDate)
  }

  /// Dart says that the agents are paused before it has met them.
  func testAFaceThatIsNotKnownIsThatOfTheWidget() {
    let tint = Tint(light: 1, dark: 2)
    let look = WidgetSnapshot(
      title: "Lola", line: "", waiting: 0, nextRoutine: nil, askLabel: "Ask", talkLabel: "Talk",
      orb: [4, 5, 6], accent: tint, attention: tint)
    let paused = NativeServiceNotice(
      title: "Your agents are paused", text: "", usesMicrophone: false, isLasting: false,
      orbColors: [])
    let state = RunState(paused, since: Date(timeIntervalSince1970: 1), look: look)
    XCTAssertEqual(state.orb, [4, 5, 6])
    XCTAssertEqual(state.tint, tint)
    XCTAssertEqual(state.buttons, [])
  }
}
