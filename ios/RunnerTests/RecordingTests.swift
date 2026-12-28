import AVFAudio
import XCTest

@testable import fc_native

/// Voice notes of messengers, in a form that the system can open.
final class RecordingTests: XCTestCase {
  /// Half a second of a tone in 9 packets of 60 milliseconds, made with ffmpeg.
  private static let ogg = Data(
    base64Encoded: """
      T2dnUwACAAAAAAAAAAAAAAAAAAAAAAIotXIBE09wdXNIZWFkAQE4AYC7AAAAAABPZ2dTAAAAAAAAAAAAAAAA
      AAABAAAASZW+VAEuT3B1c1RhZ3MGAAAAZmZtcGVnAQAAABQAAABlbmNvZGVyPUxhdmMgbGlib3B1c09nZ1MA
      BPheAAAAAAAAAAAAAAIAAAAjh/19CTcpLTEoLSckJRjg22C0Bz9nlhHdiqe+/UA1O493uN2pC7/skWYM2GXv
      o8e1mioFccbtWi0d6vbmebVfaKbAiSoY5/wcHoR09h6wyJsepWuP2EeSKGLIDYqfxY6ni0Zt0aRVgKMIZv4L
      QBjn/Bu/uOuxMAEHC3OoWJDS/oZQXMK1lz0EOnmZIni7OYCnrUyv5oLJmoOqqBjoTjQehHT2r75UTLdM1SQ6
      u61AhsKFXysz4DJ/fJst/wyZjwBvQ59DgjkKrzjKGoAY6E40HoR0+Mk8/dNRGPAKnD1+Q6qiXRwJdSqJTugG
      3iy4zr3B6K9yGOhLxDnr6tOk8dgIVd2apKDoTOlxSRfI5+wO5lBG+Yr/WZdpYfKeXo2KL+AQGOhONB6EdPYf
      uuEfh3uOYqPqf7TQAuKcGThpxoqY0zw/DHY7NyiSGOhONB6EdPSxU7RJxaa6Phk9kZnHfrrIIY1YNfjYxY7w
      djDBGMhQyS0Tvf6cYu7rCO4GSi88Qa8ml6gR+cDPcgvQelduk9BbqA==
      """, options: .ignoreUnknownCharacters)!

  func testPacketsOfAVoiceNote() throws {
    let sound = try XCTUnwrap(OggOpus(Self.ogg))
    XCTAssertEqual(sound.channels, 1)
    XCTAssertEqual(sound.skipped, 312)
    XCTAssertEqual(sound.length, 24_312)
    XCTAssertEqual(sound.packets.count, 9)
    XCTAssertEqual(sound.packets.map(OggOpus.samples(in:)), Array(repeating: 2880, count: 9))
  }

  func testFileThatBreaksOffDoesNoHarm() {
    XCTAssertNil(OggOpus(Data()))
    for length in 0..<Self.ogg.count {
      guard let sound = OggOpus(Self.ogg.prefix(length)) else { continue }
      XCTAssertLessThanOrEqual(sound.packets.count, 9)
      XCTAssertFalse(OpusFile.data(sound).isEmpty)
    }
    var vorbis = Self.ogg
    vorbis[vorbis.range(of: Data("OpusHead".utf8))!.lowerBound] = 0
    XCTAssertNil(OggOpus(vorbis))
  }

  /// Such as a small file of a stranger that says it plays for months.
  func testLengthThatCannotBeIsRefused() {
    let start = page(0, [OggOpusHead.mono]) + page(0, [Data("OpusTags".utf8)])
    // 63 frames of 60 milliseconds in one packet.
    XCTAssertNil(OggOpus(start + page(0, [Data([3 << 3 | 3, 63])])))
    let longest = page(0, Array(repeating: Data([3 << 3 | 1]), count: 255))
    XCTAssertNotNil(OggOpus(start + longest))
    let file = (0..<1_500).reduce(into: start) { file, _ in file += longest }
    XCTAssertNil(OggOpus(file))
  }

  func testPacketAcrossPages() throws {
    // 300 bytes are 255 and 45. The first page ends in the middle.
    let long = Data([0x78]) + Data(repeating: 7, count: 299)
    let head = OggOpusHead.stereo
    let file =
      page(0, [head]) + page(0, [Data("OpusTags".utf8)])
      + page(0, sizes: [255], long.prefix(255)) + page(1, sizes: [45], long.suffix(45))
    let sound = try XCTUnwrap(OggOpus(file))
    XCTAssertEqual(sound.packets, [long])
    XCTAssertEqual(sound.channels, 2)
    XCTAssertEqual(sound.length, 960)
  }

  func testLengthOfPackets() {
    // The kind stands in the upper five bits, the number of frames in the lower two.
    XCTAssertEqual(OggOpus.samples(in: Data([3 << 3])), 2880)
    XCTAssertEqual(OggOpus.samples(in: Data([13 << 3 | 1])), 1920)
    XCTAssertEqual(OggOpus.samples(in: Data([16 << 3 | 3, 5])), 600)
    XCTAssertEqual(OggOpus.samples(in: Data()), 1)
  }

  func testSystemPlaysTheCopy() throws {
    let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Self.ogg.write(to: original)
    defer { try? FileManager.default.removeItem(at: original) }
    let copy = try XCTUnwrap(RecordingFile.copy(of: original))
    defer { try? FileManager.default.removeItem(at: copy) }

    let file = try AVAudioFile(forReading: copy)
    XCTAssertEqual(file.processingFormat.channelCount, 1)
    let seconds = Double(file.length) / file.processingFormat.sampleRate
    XCTAssertEqual(seconds, 0.5, accuracy: 0.05)
    let buffer = try XCTUnwrap(
      AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
    try file.read(into: buffer)
    let samples = try XCTUnwrap(buffer.floatChannelData?[0])
    let loudest = (0..<Int(buffer.frameLength)).map { abs(samples[$0]) }.max() ?? 0
    XCTAssertGreaterThan(loudest, 0.05)
  }

  func testEndingComesFromTheContent() {
    XCTAssertEqual(RecordingFile.ending(of: Data([0, 0, 0, 32]) + Data("ftypM4A ".utf8)), "m4a")
    XCTAssertEqual(RecordingFile.ending(of: Data([0xFF, 0xF1])), "aac")
    XCTAssertEqual(RecordingFile.ending(of: Data([0xFF, 0xFB])), "mp3")
    XCTAssertNil(RecordingFile.ending(of: Self.ogg))
    XCTAssertNil(RecordingFile.ending(of: Data("Hello".utf8)))
    XCTAssertNil(RecordingFile.copy(of: URL(fileURLWithPath: "/nothing/here")))
  }

  @MainActor
  func testRecordingsWaitForEachOther() async {
    let turns = Turns()
    var finish: CheckedContinuation<String?, Never>?
    var begun: [String] = []
    let first = Task {
      await turns.take("a") { turn in
        begun.append(turn.path)
        return await withCheckedContinuation { finish = $0 }
      }
    }
    while finish == nil { await Task.yield() }
    let second = Task {
      await turns.take("b") { turn in
        begun.append(turn.path)
        return "two"
      }
    }
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(begun, ["a"])
    finish?.resume(returning: "one")
    let answers = await [first.value, second.value]
    XCTAssertEqual(answers, ["one", "two"])
  }

  @MainActor
  func testCancelledRecordingAnswersAtOnceAndGivesUpItsTurn() async {
    let turns = Turns()
    var stopped: CheckedContinuation<Void, Never>?
    let first = Task {
      await turns.take("a") { turn in
        await withCheckedContinuation { continuation in
          turn.onEnd = { continuation.resume() }
          stopped = continuation
        }
        return "too late"
      }
    }
    while stopped == nil { await Task.yield() }
    var isWaitingHeard = false
    let waiting = Task {
      await turns.take("b") { _ in
        isWaitingHeard = true
        return "b"
      }
    }
    let last = Task { await turns.take("c") { _ in "c" } }
    for _ in 0..<20 { await Task.yield() }
    turns.cancel("nothing")
    turns.cancel("b")
    let nobody = await waiting.value
    XCTAssertNil(nobody)
    turns.cancel("a")
    let answers = await [first.value, last.value]
    XCTAssertEqual(answers, [nil, "c"])
    XCTAssertFalse(isWaitingHeard)
  }

  @MainActor
  func testNeverAsksForAPermission() async {
    // Nobody has allowed it in a test.
    let text = await Hearing().transcribe("/nothing/here", language: "en-US")
    XCTAssertNil(text)
  }

  private func page(_ flags: UInt8, _ packets: [Data]) -> Data {
    page(flags, sizes: packets.map { UInt8($0.count) }, packets.reduce(Data(), +))
  }

  private func page(_ flags: UInt8, sizes: [UInt8], _ content: Data) -> Data {
    // The version, the flags, then the position, serial, number and checksum of the page.
    Data("OggS".utf8) + Data([0, flags]) + Data(count: 20) + Data([UInt8(sizes.count)])
      + Data(sizes) + content
  }
}

private enum OggOpusHead {
  static let mono = head(channels: 1)
  static let stereo = head(channels: 2)

  private static func head(channels: UInt8) -> Data {
    Data("OpusHead".utf8) + Data([1, channels, 0, 0]) + Data(count: 7)
  }
}
