import AVFAudio

/// The sound of the phone through its audio engine, with the echo canceler of the system.
@MainActor
final class SystemLineSound: LineSound {
  var onHeard: ((Data) -> Void)?
  var onQuiet: (() -> Void)?
  var onBroken: ((String) -> Void)?

  private let engine = AVAudioEngine()
  private let player = AVAudioPlayerNode()
  private var observers: [any NSObjectProtocol] = []
  private var hasTap = false

  /// What was given and not heard yet, the oldest first.
  private var waiting: [Data] = []

  /// Counts up whenever what the player has is void.
  private var run = 0

  /// The network may bring the next words a little late.
  private static let gap = 0.15

  func start() throws {
    engine.attach(player)
    observe(.AVAudioEngineConfigurationChange, of: engine) { $0.routeChanged() }
    observe(AVAudioSession.mediaServicesWereResetNotification, of: nil) {
      $0.onBroken?("The system has started its sound anew")
    }
    try open()
  }

  /// Again for every route: headphones have other formats than the phone itself.
  private func open() throws {
    let input = engine.inputNode
    if !input.isVoiceProcessingEnabled { try input.setVoiceProcessingEnabled(true) }
    let source = input.outputFormat(forBus: 0)
    guard let heard = HeardSound(from: source), let spoken = SpokenSound.format() else {
      throw NativeError(
        code: "failed", message: "Something else holds the microphone", details: nil)
    }
    engine.connect(player, to: engine.mainMixerNode, format: spoken)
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

  func play(_ pcm: Data) {
    // The player raises an exception while the engine does not run.
    guard let buffer = SpokenSound.buffer(of: pcm) else { return }
    waiting.append(pcm)
    guard engine.isRunning else { return }
    schedule(buffer)
  }

  private func schedule(_ buffer: AVAudioPCMBuffer) {
    let mine = run
    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) {
      @Sendable [weak self] _ in
      onMain { self?.played(mine) }
    }
    if !player.isPlaying { player.play() }
  }

  private func played(_ played: Int) {
    guard played == run, !waiting.isEmpty else { return }
    waiting.removeFirst()
    guard waiting.isEmpty else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.gap) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.run == played, self.waiting.isEmpty else { return }
        self.onQuiet?()
      }
    }
  }

  func hush() {
    run += 1
    let wasPlaying = !waiting.isEmpty
    waiting = []
    player.stop()
    if wasPlaying { onQuiet?() }
  }

  /// The engine stops by itself when headphones come or go. What was not heard yet is played again.
  private func routeChanged() {
    guard !engine.isRunning else { return }
    run += 1
    player.stop()
    do {
      try open()
      waiting.compactMap(SpokenSound.buffer(of:)).forEach(schedule)
    } catch {
      onBroken?("The new route does not work: \(error.localizedDescription)")
    }
  }

  func stop() {
    run += 1
    waiting = []
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    closeTap()
    player.stop()
    engine.stop()
  }

  private func closeTap() {
    if hasTap { engine.inputNode.removeTap(onBus: 0) }
    hasTap = false
  }

  private func observe(
    _ name: Notification.Name, of object: Any?,
    _ action: @escaping @MainActor (SystemLineSound) -> Void
  ) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { if let self { action(self) } }
      })
  }
}
