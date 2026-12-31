import AVFAudio

/// Reads aloud with the voices of the system.
@MainActor
final class Speaker: NSObject {
  let events = EventHub<any VoiceEvent>()

  /// Made for the first sentence, and kept: one that goes away in the middle of a sentence takes
  /// the rest with it.
  private var synthesizer: AVSpeechSynthesizer?

  /// What the system has, by the identity of what was given to it.
  private var given: [ObjectIdentifier: (id: String, utterance: AVSpeechUtterance)] = [:]

  private let makeSynthesizer: () -> AVSpeechSynthesizer

  /// The voice of the sentence before. Asking the system for one can take longer than a word.
  private var chosen: (id: String?, language: String, voice: AVSpeechSynthesisVoice)?

  init(makeSynthesizer: @escaping () -> AVSpeechSynthesizer = AVSpeechSynthesizer.init) {
    self.makeSynthesizer = makeSynthesizer
  }

  func voices() async throws -> [NativeVoice] {
    chosen = nil
    // The first question can take the system most of a second.
    let found = await Task.detached(priority: .userInitiated) { Self.offered() }.value
    guard !found.isEmpty else {
      throw NativeError(code: "unsupported", message: "No voice is installed", details: nil)
    }
    return found.map { voice in
      NativeVoice(
        id: voice.identifier, name: voice.name, language: voice.language,
        quality: NativeVoiceQuality(voice.quality), needsNetwork: false)
    }
  }

  func speak(_ sentence: NativeSentence) throws {
    guard let voice = voice(sentence.voiceId, language: sentence.language) else {
      throw NativeError(
        code: "unsupported", message: "There is no voice for \(sentence.language)", details: nil)
    }
    let utterance = AVSpeechUtterance(string: sentence.text)
    utterance.voice = voice
    utterance.rate = SpeechRate.of(speed: sentence.speed)
    // Else the settings of VoiceOver replace the voice and the speed chosen in the app.
    utterance.prefersAssistiveTechnologySettings = false
    given[ObjectIdentifier(utterance)] = (sentence.id, utterance)
    let synthesizer = synthesizer ?? make()
    self.synthesizer = synthesizer
    synthesizer.speak(utterance)
  }

  func stop() {
    // First, so that nothing about them is told any more.
    given = [:]
    synthesizer?.stopSpeaking(at: .immediate)
  }

  private func make() -> AVSpeechSynthesizer {
    let synthesizer = makeSynthesizer()
    // lib/device/speech decides about the sound of the whole app.
    synthesizer.usesApplicationAudioSession = true
    synthesizer.delegate = self
    return synthesizer
  }

  private func voice(_ id: String?, language: String) -> AVSpeechSynthesisVoice? {
    if let chosen, chosen.id == id, chosen.language == language { return chosen.voice }
    let found =
      id.flatMap(AVSpeechSynthesisVoice.init(identifier:))
      ?? Self.usual(for: language)
    chosen = found.map { (id, language, $0) }
    return found
  }

  /// The voice for who has chosen none. The system answers with the small one that came with
  /// it, also when the user has downloaded a better one.
  nonisolated static func usual(for language: String) -> AVSpeechSynthesisVoice? {
    guard let usual = AVSpeechSynthesisVoice(language: language) else { return nil }
    return better(than: usual, among: offered(), language: \.language) {
      $0.isNovelty ? 0 : $0.quality.rawValue
    }
  }

  /// The best of [all] that speaks like [usual], or [usual] where none is better.
  nonisolated static func better<Voice>(
    than usual: Voice, among all: [Voice], language: (Voice) -> String, rank: (Voice) -> Int
  ) -> Voice {
    let best = all.filter { language($0) == language(usual) }.max { rank($0) < rank($1) }
    guard let best, rank(best) > rank(usual) else { return usual }
    return best
  }

  private nonisolated static func offered() -> [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { voice in
        guard #available(iOS 17.0, *) else { return true }
        return !voice.voiceTraits.contains(.isPersonalVoice)
      }
      .sorted { one, other in
        let one = (one.isNovelty ? 1 : 0, -one.quality.rawValue, one.name)
        let other = (other.isNovelty ? 1 : 0, -other.quality.rawValue, other.name)
        return one < other
      }
  }

  // MARK: What the system tells

  /// Nothing for what was stopped before. Takes the sentence itself: the identity of one that is gone
  /// can be given to the next.
  private func tell(
    _ utterance: AVSpeechUtterance, isLast: Bool, _ event: (String) -> any VoiceEvent
  ) {
    let key = ObjectIdentifier(utterance)
    guard let id = given[key]?.id else { return }
    if isLast { given[key] = nil }
    if events.isListening { events.send(event(id)) }
  }
}

extension Speaker: AVSpeechSynthesizerDelegate {
  // Apple does not say on which thread these come.

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance
  ) {
    nonisolated(unsafe) let utterance = utterance
    onMain { self.tell(utterance, isLast: false) { VoiceStarted(id: $0) } }
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
    utterance: AVSpeechUtterance
  ) {
    nonisolated(unsafe) let utterance = utterance
    // Dart counts letters the way NSString does, in units of UTF-16.
    let (from, to) = (Int64(range.location), Int64(range.location + range.length))
    onMain { self.tell(utterance, isLast: false) { VoiceReached(id: $0, from: from, to: to) } }
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    nonisolated(unsafe) let utterance = utterance
    onMain { self.tell(utterance, isLast: true) { VoiceEnded(id: $0) } }
  }

  /// After our own stop nobody waits for it. This is the system.
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    nonisolated(unsafe) let utterance = utterance
    onMain { self.tell(utterance, isLast: true) { VoiceFailed(id: $0, fault: .failed) } }
  }
}

extension NativeVoiceQuality {
  fileprivate init(_ quality: AVSpeechSynthesisVoiceQuality) {
    switch quality {
    case .premium: self = .best
    case .enhanced: self = .high
    default: self = .normal
    }
  }
}

extension AVSpeechSynthesisVoice {
  /// Bells, bubbles and the like, which nobody wants to listen to for long.
  fileprivate var isNovelty: Bool {
    guard #available(iOS 17.0, *) else { return false }
    return voiceTraits.contains(.isNoveltyVoice)
  }
}
