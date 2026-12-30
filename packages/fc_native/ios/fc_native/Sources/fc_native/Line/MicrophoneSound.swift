import AVFAudio

/// The microphone alone, as a recognition of speech wants it: without the echo canceler, which
/// would make the sound of the whole phone that of a call.
@MainActor
final class MicrophoneSound: LineSound {
  var onHeard: ((Data) -> Void)?
  var onQuiet: (() -> Void)?
  var onBroken: ((String) -> Void)?

  private let engine = AVAudioEngine()
  private var observers: [any NSObjectProtocol] = []
  private var hasTap = false

  func start() throws {
    observe(.AVAudioEngineConfigurationChange, of: engine) { $0.routeChanged() }
    observe(AVAudioSession.mediaServicesWereResetNotification, of: nil) {
      $0.onBroken?("The system has started its sound anew")
    }
    try open()
  }

  /// Again for every route: headphones have other formats than the phone itself.
  private func open() throws {
    let input = engine.inputNode
    let source = input.outputFormat(forBus: 0)
    guard let heard = HeardSound(from: source) else {
      throw NativeError(
        code: "failed", message: "Something else holds the microphone", details: nil)
    }
    closeTap()
    // Called on a thread of the engine.
    input.installTap(
      onBus: 0, bufferSize: AVAudioFrameCount(source.sampleRate / 10), format: source
    ) { @Sendable [weak self] piece, _ in
      guard let pcm = heard.pcm(of: piece) else { return }
      onMain { self?.onHeard?(pcm) }
    }
    hasTap = true
    engine.prepare()
    try engine.start()
  }

  /// The engine stops by itself when headphones come or go.
  private func routeChanged() {
    guard !engine.isRunning else { return }
    do {
      try open()
    } catch {
      onBroken?("The new route does not work: \(error.localizedDescription)")
    }
  }

  /// Nobody hears it.
  func play(_ pcm: Data) {}

  func hush() {}

  func stop() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    closeTap()
    engine.stop()
  }

  private func closeTap() {
    if hasTap { engine.inputNode.removeTap(onBus: 0) }
    hasTap = false
  }

  private func observe(
    _ name: Notification.Name, of object: Any?,
    _ action: @escaping @MainActor (MicrophoneSound) -> Void
  ) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { if let self { action(self) } }
      })
  }
}
