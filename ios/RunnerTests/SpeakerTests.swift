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
    let speaker = Speaker { system }
    for id in ids { try speaker.speak(sentence(id)) }
    return (speaker, system)
  }
}

/// The file that speech is written into, with sound made here.
final class SoundFileTests: XCTestCase {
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
