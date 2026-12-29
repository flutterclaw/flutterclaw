import AVFAudio

/// Writes what is said into a sound file: AAC in an MPEG-4 file. One file after the other.
@MainActor
final class SpeechFiles: @preconcurrency SpeechFileHostApi {
  /// Made for the first file, and kept: iOS 26 can end the app when a synthesizer goes away. The
  /// one that reads aloud is another, because it may be reading at this moment.
  private var synthesizer: AVSpeechSynthesizer?

  /// Those that fell silent in the middle of a file, kept for the same reason.
  private var silent: [AVSpeechSynthesizer] = []

  private let makeSynthesizer: () -> AVSpeechSynthesizer
  private let pause: @MainActor () async throws -> Void
  private var last: Task<Void, any Error>?

  /// `pause` is how long a voice may take for a piece of sound, a few times over.
  init(
    makeSynthesizer: @escaping () -> AVSpeechSynthesizer = AVSpeechSynthesizer.init,
    pause: @escaping @MainActor () async throws -> Void = {
      try await Task.sleep(nanoseconds: 15_000_000_000)
    }
  ) {
    self.makeSynthesizer = makeSynthesizer
    self.pause = pause
  }

  func write(
    text: String, path: String, voiceId: String?, language: String, speed: Double, opus: Bool
  ) async throws {
    // The system knows Opus, but writes no Ogg files.
    guard !opus else {
      throw NativeError(code: "unsupported", message: "iOS writes no Ogg files", details: nil)
    }
    guard
      let voice = voiceId.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        ?? AVSpeechSynthesisVoice(language: language)
    else {
      throw NativeError(
        code: "unsupported", message: "There is no voice for \(language)", details: nil)
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    utterance.rate = SpeechRate.of(speed: speed)
    utterance.prefersAssistiveTechnologySettings = false
    let before = last
    let file = Task {
      _ = await before?.result
      try await write(utterance, to: URL(fileURLWithPath: path))
    }
    last = file
    try await file.value
  }

  private func write(_ utterance: AVSpeechUtterance, to url: URL) async throws {
    let voice = synthesizer ?? makeSynthesizer()
    synthesizer = voice
    var giveUp: Task<Void, Never>?
    defer { giveUp?.cancel() }
    do {
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
        let file = SoundFile(url, done: done)
        giveUp = Task {
          guard await fallsSilent(file) else { return }
          // It may never say anything again, so the next file gets another one.
          if let synthesizer { silent.append(synthesizer) }
          synthesizer = nil
          file.fail("The voice did not write the file")
        }
        voice.write(utterance) { file.take($0) }
      }
    } catch {
      // What is left of it must not get in the way of the next one.
      voice.stopSpeaking(at: .immediate)
      throw error
    }
  }

  /// Waits until nothing comes any more, which the system does not tell. Gives false when it is
  /// cancelled. A single pause says little: the app may have been suspended in it.
  private func fallsSilent(_ file: SoundFile) async -> Bool {
    var heard = 0
    var quiet = 0
    while quiet < 4 {
      do { try await pause() } catch { return false }
      let pieces = file.pieces
      quiet = pieces == heard ? quiet + 1 : 0
      heard = pieces
    }
    return !Task.isCancelled
  }
}

/// Puts the pieces of sound into one file. They come on a thread of the system.
final class SoundFile: @unchecked Sendable {
  private let lock = NSLock()
  private let url: URL
  private var file: AVAudioFile?
  private var count = 0

  /// Nil once the end was told.
  private var done: CheckedContinuation<Void, any Error>?

  init(_ url: URL, done: CheckedContinuation<Void, any Error>) {
    self.url = url
    self.done = done
  }

  /// How many have come so far.
  var pieces: Int {
    lock.lock()
    defer { lock.unlock() }
    return count
  }

  /// An empty piece is the end.
  func take(_ buffer: AVAudioBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard done != nil, let sound = buffer as? AVAudioPCMBuffer else { return }
    count += 1
    guard sound.frameLength > 0 else {
      return end(file == nil ? Self.failed("The voice wrote no sound") : nil)
    }
    do {
      let format = sound.format
      let into =
        try file
        ?? AVAudioFile(
          forWriting: url,
          settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
          ],
          commonFormat: format.commonFormat,
          interleaved: format.isInterleaved)
      file = into
      try into.write(from: sound)
    } catch {
      end(Self.failed(error.localizedDescription))
    }
  }

  func fail(_ message: String) {
    lock.lock()
    defer { lock.unlock() }
    end(Self.failed(message))
  }

  /// Only with the lock held.
  private func end(_ error: (any Error)?) {
    guard let done else { return }
    self.done = nil
    // Closes it, which finishes the file.
    file = nil
    if let error { done.resume(throwing: error) } else { done.resume() }
  }

  private static func failed(_ message: String) -> NativeError {
    NativeError(code: "failed", message: message, details: nil)
  }
}
