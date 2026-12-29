import AVFAudio
import Flutter
import XCTest

@testable import fc_native

/// A live call whose microphone and loudspeaker are the test.
final class LineTests: XCTestCase {
  @MainActor
  private final class Sound: LineSound {
    var onHeard: ((Data) -> Void)?
    var onQuiet: (() -> Void)?
    var onBroken: ((String) -> Void)?
    var error: NativeError?
    private(set) var played: [Data] = []
    private(set) var hushes = 0
    private(set) var isOn = false

    func start() throws {
      if let error { throw error }
      isOn = true
    }

    func play(_ pcm: Data) { played.append(pcm) }

    func hush() { hushes += 1 }

    func stop() { isOn = false }
  }

  @MainActor
  private final class Bench {
    var isAllowed = true
    var error: NativeError?
    private(set) var sounds: [Sound] = []
    private(set) lazy var line = Line(
      allow: { [unowned self] in self.isAllowed },
      makeSound: { [unowned self] in
        let sound = Sound()
        sound.error = self.error
        self.sounds.append(sound)
        return sound
      })
  }

  @MainActor
  func testMicrophoneIsHeardUnlessItIsMuted() async throws {
    let bench = Bench()
    var heard = bench.line.events.stream().makeAsyncIterator()
    try await bench.line.start()
    let sound = bench.sounds[0]
    bench.line.setMuted(true)
    sound.onHeard?(Data([1, 1]))
    bench.line.setMuted(false)
    sound.onHeard?(Data([2, 2]))
    sound.onQuiet?()

    let first = try await heard.next() as? LineHeard
    XCTAssertEqual(first?.pcm.data, Data([2, 2]))
    let second = try await heard.next()
    XCTAssertTrue(second is LineQuiet)
  }

  @MainActor
  func testAnotherCallEndsTheOneBefore() async throws {
    let bench = Bench()
    var heard = bench.line.events.stream().makeAsyncIterator()
    try await bench.line.start()
    try await bench.line.start()
    XCTAssertFalse(bench.sounds[0].isOn)
    XCTAssertTrue(bench.sounds[1].isOn)
    // Of a call that is over nothing is told.
    bench.sounds[0].onBroken?("old")
    bench.sounds[1].onHeard?(Data([3, 3]))
    let first = try await heard.next()
    XCTAssertTrue(first is LineHeard)
  }

  @MainActor
  func testSoundGoesToTheCallThatRuns() async throws {
    let bench = Bench()
    bench.line.play(Data([1, 1]))
    try await bench.line.start()
    bench.line.play(Data([2, 2]))
    bench.line.hush()
    XCTAssertEqual(bench.sounds[0].played, [Data([2, 2])])
    XCTAssertEqual(bench.sounds[0].hushes, 1)
    bench.line.stop()
    XCTAssertFalse(bench.sounds[0].isOn)
  }

  @MainActor
  func testBrokenSoundEndsTheCall() async throws {
    let bench = Bench()
    var heard = bench.line.events.stream().makeAsyncIterator()
    try await bench.line.start()
    bench.sounds[0].onBroken?("gone")
    let event = try await heard.next() as? LineBroken
    XCTAssertEqual(event?.message, "gone")
    XCTAssertFalse(bench.sounds[0].isOn)
  }

  @MainActor
  func testRefusals() async {
    let bench = Bench()
    bench.isAllowed = false
    await assertRefused(bench.line, code: "permission")
    XCTAssertTrue(bench.sounds.isEmpty)

    bench.isAllowed = true
    bench.error = NativeError(code: "failed", message: nil, details: nil)
    await assertRefused(bench.line, code: "failed")
    XCTAssertFalse(bench.sounds[0].isOn)
  }

  @MainActor
  private func assertRefused(_ line: Line, code: String) async {
    do {
      try await line.start()
      XCTFail("It began")
    } catch {
      XCTAssertEqual((error as? NativeError)?.code, code)
    }
  }

  func testMicrophoneIsConvertedToTheContract() throws {
    let source = try XCTUnwrap(
      AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let heard = try XCTUnwrap(HeardSound(from: source))
    var bytes = 0
    for _ in 0..<10 {
      let piece = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 4_800))
      piece.frameLength = 4_800
      let samples = try XCTUnwrap(piece.floatChannelData?[0])
      for index in 0..<4_800 { samples[index] = 0.5 }
      bytes += heard.pcm(of: piece)?.count ?? 0
    }
    // One second, less what the converter still holds.
    XCTAssertEqual(Double(bytes), 32_000, accuracy: 800)
  }

  func testAgentIsConvertedForTheEngine() throws {
    let buffer = try XCTUnwrap(
      SpokenSound.buffer(of: Data([0x00, 0x00, 0x00, 0x40, 0x00, 0x80])))
    XCTAssertEqual(buffer.frameLength, 3)
    XCTAssertEqual(buffer.format.sampleRate, 24_000)
    let samples = try XCTUnwrap(buffer.floatChannelData?[0])
    XCTAssertEqual([samples[0], samples[1], samples[2]], [0, 0.5, -1])
    XCTAssertNil(SpokenSound.buffer(of: Data([1])))
  }
}
