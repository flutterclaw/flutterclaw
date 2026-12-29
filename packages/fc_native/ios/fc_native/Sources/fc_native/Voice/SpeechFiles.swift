import AVFAudio

/// Writes what is said into a sound file: AAC in an MPEG-4 file. Each file has a synthesizer of
/// its own, because the one that reads aloud may be reading at this moment.
@MainActor
final class SpeechFiles: @preconcurrency SpeechFileHostApi {
  /// The system says nothing about a voice that fails in the middle.
  private static let patience: UInt64 = 120_000_000_000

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
    let synthesizer = AVSpeechSynthesizer()
    var giveUp: Task<Void, Never>?
    defer {
      giveUp?.cancel()
      // Kept until here: one that goes away takes the rest of the sentence with it.
      synthesizer.stopSpeaking(at: .immediate)
    }
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
      let file = SoundFile(URL(fileURLWithPath: path), done: done)
      giveUp = Task {
        try? await Task.sleep(nanoseconds: Self.patience)
        if !Task.isCancelled { file.fail("The voice did not write the file") }
      }
      synthesizer.write(utterance) { file.take($0) }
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
