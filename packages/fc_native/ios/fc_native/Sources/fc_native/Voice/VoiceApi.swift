import Flutter

/// The contract for the voice. See `Speaker`.
@MainActor
final class VoiceApi: @preconcurrency VoiceHostApi {
  private let speaker: Speaker

  init(_ speaker: Speaker) {
    self.speaker = speaker
  }

  func events() -> AsyncThrowingStream<any VoiceEvent, any Error> { speaker.events.stream() }

  func voices() async throws -> [NativeVoice] { try await speaker.voices() }

  func speak(sentence: NativeSentence) async throws { try speaker.speak(sentence) }

  func stop() { speaker.stop() }
}
