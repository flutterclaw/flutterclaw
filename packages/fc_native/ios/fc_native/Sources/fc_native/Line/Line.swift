import AVFAudio
import Flutter

/// The microphone and the loudspeaker of a live call, or the microphone alone. Nothing is held between two calls.
///
/// The audio session is the business of lib/device/speech, as for everything else that sounds.
@MainActor
final class Line {
  let events = EventHub<any LineEvent>()

  private let allow: () async -> Bool
  private let makeSound: @MainActor () -> any LineSound
  private let makeEar: @MainActor () -> any LineSound
  private var sound: (any LineSound)?
  private var isMuted = false

  /// Counts up with every start and stop, so that a start which waits for the user knows that it is
  /// void.
  private var run = 0

  init(
    allow: @escaping () async -> Bool = Line.allowMicrophone,
    makeSound: @escaping @MainActor () -> any LineSound = { SystemLineSound() },
    makeEar: @escaping @MainActor () -> any LineSound = { MicrophoneSound() }
  ) {
    self.allow = allow
    self.makeSound = makeSound
    self.makeEar = makeEar
  }

  func start(isCall: Bool = true) async throws {
    stop()
    let mine = run
    guard await allow() else {
      throw NativeError(code: "permission", message: "The microphone is not allowed", details: nil)
    }
    guard mine == run else {
      throw NativeError(code: "failed", message: "The call has ended", details: nil)
    }
    let sound = isCall ? makeSound() : makeEar()
    sound.onHeard = { [weak self] pcm in
      guard let self, mine == self.run, !self.isMuted else { return }
      self.tell(LineHeard(pcm: FlutterStandardTypedData(bytes: pcm)))
    }
    sound.onQuiet = { [weak self] in
      guard let self, mine == self.run else { return }
      self.tell(LineQuiet())
    }
    sound.onBroken = { [weak self] message in
      guard let self, mine == self.run else { return }
      self.stop()
      self.tell(LineBroken(message: message))
    }
    self.sound = sound
    do {
      try sound.start()
    } catch {
      stop()
      throw NativeError.wrapping(error)
    }
  }

  func play(_ pcm: Data) { sound?.play(pcm) }

  func hush() { sound?.hush() }

  func setMuted(_ isMuted: Bool) { self.isMuted = isMuted }

  func stop() {
    run += 1
    isMuted = false
    sound?.stop()
    sound = nil
  }

  private func tell(_ event: any LineEvent) {
    if events.isListening { events.send(event) }
  }

  /// Asks only the first time.
  static func allowMicrophone() async -> Bool {
    if #available(iOS 17.0, *) { return await AVAudioApplication.requestRecordPermission() }
    return await withCheckedContinuation { continuation in
      AVAudioSession.sharedInstance().requestRecordPermission { isAllowed in
        continuation.resume(returning: isAllowed)
      }
    }
  }
}
