import AVFAudio

/// Writes what is said into a sound file: AAC in an MPEG-4 file. One file after the other.
@MainActor
final class SpeechFiles: @preconcurrency SpeechFileHostApi {
  /// The system says nothing about a voice that fails in the middle.
  private static let patience: UInt64 = 120_000_000_000

  /// Made for the first file, and kept: iOS 26 can end the app when a synthesizer goes away. The
  /// one that reads aloud is another, because it may be reading at this moment.
  private lazy var synthesizer: AVSpeechSynthesizer = makeSynthesizer()

  private let makeSynthesizer: () -> AVSpeechSynthesizer
  private var last: Task<Void, any Error>?

  init(makeSynthesizer: @escaping () -> AVSpeechSynthesizer = AVSpeechSynthesizer.init) {
    self.makeSynthesizer = makeSynthesizer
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
    var giveUp: Task<Void, Never>?
    defer { giveUp?.cancel() }
    do {
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
        let file = SoundFile(url, done: done)
        giveUp = Task {
          try? await Task.sleep(nanoseconds: Self.patience)
          if !Task.isCancelled { file.fail("The voice did not write the file") }
        }
        synthesizer.write(utterance) { file.take($0) }
      }
    } catch {
      // What is left of it must not get in the way of the next one.
      synthesizer.stopSpeaking(at: .immediate)
      throw error
    }
  }
}

/// Puts the pieces of sound into one file. They come on a thread of the system.
final class SoundFile: @unchecked Sendable {
  private let lock = NSLock()
  private let url: URL
  private var file: AVAudioFile?

  /// Nil once the end was told.
  private var done: CheckedContinuation<Void, any Error>?

  init(_ url: URL, done: CheckedContinuation<Void, any Error>) {
    self.url = url
    self.done = done
  }

  /// An empty piece is the end.
  func take(_ buffer: AVAudioBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard done != nil, let sound = buffer as? AVAudioPCMBuffer else { return }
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
