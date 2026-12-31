import AVFAudio
import XCTest

@testable import fc_native

/// What becomes of sentences, with a system that says nothing by itself.
final class SpeakerTests: XCTestCase {
  private final class Silent: AVSpeechSynthesizer {
    private(set) var given: [AVSpeechUtterance] = []
    private(set) var stops = 0

    override func speak(_ utterance: AVSpeechUtterance) { given.append(utterance) }

    override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
      stops += 1
      return true
    }
  }

  /// iOS 26 can end the app when a synthesizer goes away.
  @MainActor private static var kept: [AVSpeechSynthesizer] = []

  func testTakesABetterVoiceOfTheSameLanguageWhereOneIsInstalled() {
    let small = (name: "small", language: "es-US", rank: 1)
    let good = (name: "good", language: "es-US", rank: 3)
    let other = (name: "other", language: "es-ES", rank: 3)
    func pick(_ all: [(name: String, language: String, rank: Int)]) -> String {
      Speaker.better(than: small, among: all, language: { $0.language }, rank: { $0.rank }).name
    }
    XCTAssertEqual(pick([other, small, good]), "good")
    XCTAssertEqual(pick([other, small]), "small")
  }

  func testRateSoundsAsFastAsTheNumberSays() {
    XCTAssertEqual(SpeechRate.of(speed: 1), AVSpeechUtteranceDefaultSpeechRate)
    XCTAssertEqual(SpeechRate.of(speed: 0.5), 0.25, accuracy: 0.001)
    XCTAssertEqual(SpeechRate.of(speed: 1.5), 0.583, accuracy: 0.001)
    XCTAssertEqual(SpeechRate.of(speed: 2), 0.667, accuracy: 0.001)
    XCTAssertEqual(SpeechRate.of(speed: 3), 0.833, accuracy: 0.001)
    XCTAssertEqual(SpeechRate.of(speed: 100), SpeechRate.of(speed: 3))
    XCTAssertGreaterThan(SpeechRate.of(speed: 0), 0)
  }

  @MainActor
  func testSentencesAreToldByTheirNames() async throws {
    let (speaker, system) = try speaking("a", "b")
    var heard = speaker.events.stream().makeAsyncIterator()
    let (first, second) = (system.given[0], system.given[1])
    XCTAssertEqual(first.rate, SpeechRate.of(speed: 2))

    speaker.speechSynthesizer(system, didStart: first)
    speaker.speechSynthesizer(
      system, willSpeakRangeOfSpeechString: NSRange(location: 3, length: 2), utterance: first)
    speaker.speechSynthesizer(system, didFinish: first)
    speaker.speechSynthesizer(system, didCancel: second)

    let started = try await heard.next() as? VoiceStarted
    XCTAssertEqual(started?.id, "a")
    let reached = try await heard.next() as? VoiceReached
    XCTAssertEqual([reached?.from, reached?.to], [3, 5])
    let ended = try await heard.next() as? VoiceEnded
    XCTAssertEqual(ended?.id, "a")
    let failed = try await heard.next() as? VoiceFailed
    XCTAssertEqual(failed?.id, "b")
  }

  @MainActor
  func testNothingIsToldAfterAStop() async throws {
    let (speaker, system) = try speaking("a")
    var heard = speaker.events.stream().makeAsyncIterator()
    speaker.stop()
    XCTAssertEqual(system.stops, 1)
    speaker.speechSynthesizer(system, didCancel: system.given[0])

    try speaker.speak(sentence("b"))
    speaker.speechSynthesizer(system, didStart: system.given[1])
    let started = try await heard.next() as? VoiceStarted
    XCTAssertEqual(started?.id, "b")
  }

  @MainActor
  func testNothingWaitsForAListener() async throws {
    let (speaker, system) = try speaking("a")
    speaker.speechSynthesizer(system, didStart: system.given[0])
    var heard = speaker.events.stream().makeAsyncIterator()
    speaker.speechSynthesizer(system, didFinish: system.given[0])
    let first = try await heard.next()
    XCTAssertTrue(first is VoiceEnded)
  }

  @MainActor
  func testLanguageWithoutAVoice() {
    let speaker = Speaker(makeSynthesizer: Silent.init)
    XCTAssertThrowsError(try speaker.speak(sentence("a", language: "xx-XX"))) { error in
      XCTAssertEqual((error as? NativeError)?.code, "unsupported")
    }
  }

  private func sentence(_ id: String, language: String = "en-US") -> NativeSentence {
    NativeSentence(id: id, text: "Go on.", voiceId: nil, language: language, speed: 2)
  }

  @MainActor
  private func speaking(_ ids: String...) throws -> (Speaker, Silent) {
    // A new simulator may not have fetched its voices yet.
    try XCTSkipIf(AVSpeechSynthesisVoice(language: "en-US") == nil, "No voice for English")
    let system = Silent()
    Self.kept.append(system)
    let speaker = Speaker { system }
    for id in ids { try speaker.speak(sentence(id)) }
    return (speaker, system)
  }
}

/// The file that speech is written into, with sound made here.
final class SoundFileTests: XCTestCase {
  /// It writes what a test gives to it.
  private final class Writer: AVSpeechSynthesizer {
    private(set) var given: [(text: String, take: AVSpeechSynthesizer.BufferCallback)] = []
    private(set) var stops = 0

    override func write(
      _ utterance: AVSpeechUtterance,
      toBufferCallback bufferCallback: @escaping AVSpeechSynthesizer.BufferCallback
    ) {
      given.append((utterance.speechString, bufferCallback))
    }

    override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
      stops += 1
      return true
    }
  }

  /// How long a voice may say nothing: not at all, or longer than a test takes.
  @MainActor
  private final class Patience {
    var isOver = true

    func wait() async throws {
      if !isOver { try await Task.sleep(nanoseconds: 60_000_000_000) }
    }
  }

  /// iOS 26 can end the app when a synthesizer goes away.
  @MainActor private static let writer = Writer()
  @MainActor private static var kept: [Writer] = []

  private let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("\(UUID().uuidString).m4a")

  override func tearDown() {
    try? FileManager.default.removeItem(at: url)
  }

  private func sound(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(frames, 1)))
    buffer.frameLength = frames
    return buffer
  }

  func testPiecesBecomeOneFileWhichTheEmptyOneEnds() async throws {
    let first = try sound(frames: 22050)
    let second = try sound(frames: 11025)
    let end = try sound(frames: 0)
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
      let file = SoundFile(url, done: done)
      file.take(first)
      file.take(second)
      file.take(end)
      // Whatever comes later changes nothing.
      file.fail("too late")
    }
    let written = try AVAudioFile(forReading: url)
    XCTAssertEqual(written.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
    // The encoder adds a little silence.
    XCTAssertGreaterThanOrEqual(written.length, 33075)
  }

  @MainActor
  func testOneSynthesizerWritesOneFileAfterTheOther() async throws {
    try XCTSkipIf(AVSpeechSynthesisVoice(language: "en-US") == nil, "No voice for English")
    let writer = Self.writer
    var made = 0
    let files = SpeechFiles {
      made += 1
      return writer
    }
    let path = url.path
    func write(_ text: String) -> Task<Void, any Error> {
      Task {
        try await files.write(
          text: text, path: path, voiceId: nil, language: "en-US", speed: 1, opus: false)
      }
    }

    let first = write("One.")
    await until("the first is written") { writer.given.count == 1 }
    let second = write("Two.")
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(writer.given.map { $0.text }, ["One."])

    let end = try sound(frames: 0)
    writer.given[0].take(try sound(frames: 22050))
    writer.given[0].take(end)
    try await first.value
    await until("the second is written") { writer.given.count == 2 }
    XCTAssertEqual(writer.stops, 0)

    // One that fails is taken out of the way of the next.
    let third = write("Three.")
    writer.given[1].take(end)
    let failed = await second.result
    XCTAssertThrowsError(try failed.get())
    await until("the third is written") { writer.given.count == 3 }
    XCTAssertEqual(writer.stops, 1)
    writer.given[2].take(try sound(frames: 22050))
    writer.given[2].take(end)
    try await third.value
    XCTAssertEqual(made, 1)
  }

  @MainActor
  func testAVoiceThatFallsSilentMakesRoomForAnother() async throws {
    try XCTSkipIf(AVSpeechSynthesisVoice(language: "en-US") == nil, "No voice for English")
    var made: [Writer] = []
    defer { Self.kept += made }
    let patience = Patience()
    let files = SpeechFiles(
      makeSynthesizer: {
        let writer = Writer()
        made.append(writer)
        return writer
      },
      pause: { try await patience.wait() })
    let path = url.path
    func write(_ text: String) -> Task<Void, any Error> {
      Task {
        try await files.write(
          text: text, path: path, voiceId: nil, language: "en-US", speed: 1, opus: false)
      }
    }

    let failed = await write("One.").result
    XCTAssertThrowsError(try failed.get())
    XCTAssertEqual(made.map { $0.stops }, [1])

    patience.isOver = false
    let second = write("Two.")
    await until("another voice writes the second") { made.count == 2 && made[1].given.count == 1 }
    made[1].given[0].take(try sound(frames: 22050))
    made[1].given[0].take(try sound(frames: 0))
    try await second.value
  }

  func testAnEndWithoutSoundIsAFailure() async throws {
    let end = try sound(frames: 0)
    do {
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
        SoundFile(url, done: done).take(end)
      }
      XCTFail("no sound was written")
    } catch {
      XCTAssertEqual((error as? NativeError)?.code, "failed")
    }
  }
}
