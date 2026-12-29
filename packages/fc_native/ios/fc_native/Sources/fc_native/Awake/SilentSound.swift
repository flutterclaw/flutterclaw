import AVFAudio

/// A sound that nobody hears. iOS does not suspend an app that plays something.
@MainActor
protocol HoldSound: AnyObject {
  var isPlaying: Bool { get }

  /// A telephone call, Siri or an alarm has taken the sound of the whole phone.
  var onInterrupted: (() -> Void)? { get set }

  /// The sound can be ours again.
  var onChance: (() -> Void)? { get set }

  /// It ended although nobody has taken it.
  var onStopped: (() -> Void)? { get set }

  /// Plays until `pause`, and watches what the system does with the sound until `end`.
  ///
  /// - Parameter setsUp: false while another part of the app has set up the audio session for itself.
  func begin(setsUp: Bool) throws

  func pause()

  /// Gives the audio session back, so that other apps can go on with theirs.
  func giveBack()

  func end()
}

/// Silence through the audio player of the system. It mixes with what other apps play and is not
/// shown on the lock screen.
@MainActor
final class SilentSound: HoldSound {
  var onInterrupted: (() -> Void)?
  var onChance: (() -> Void)?
  var onStopped: (() -> Void)?

  private var player: AVAudioPlayer?
  private var observers: [any NSObjectProtocol] = []

  var isPlaying: Bool { player?.isPlaying ?? false }

  func begin(setsUp: Bool) throws {
    // First, because whoever is refused now waits for the next chance.
    observe()
    if setsUp {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
      try session.setActive(true)
    }
    guard !isPlaying else { return }
    let player = try self.player ?? Self.makePlayer()
    self.player = player
    guard player.play() else {
      throw NativeError(code: "failed", message: "The silent sound does not play", details: nil)
    }
  }

  func pause() { player?.pause() }

  func giveBack() {
    pause()
    do {
      try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    } catch {
      Log.system.info("The audio session is still in use: \(error)")
    }
  }

  func end() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    player?.stop()
    player = nil
  }

  private static func makePlayer() throws -> AVAudioPlayer {
    let player = try AVAudioPlayer(data: Silence.wave(seconds: 10))
    player.numberOfLoops = -1
    return player
  }

  // MARK: What the system does

  private func observe() {
    guard observers.isEmpty else { return }
    let session = AVAudioSession.sharedInstance()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: session, queue: .main
      ) { [weak self] notification in
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        MainActor.assumeIsolated { self?.interrupted(type) }
      },
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.lookAgain() }
      },
      center.addObserver(
        forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.wasReset() }
      },
    ]
  }

  private func interrupted(_ type: UInt?) {
    switch type.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
    case .began?: onInterrupted?()
    case .ended?: onChance?()
    default: break
    }
  }

  /// Headphones came or went, or another part of the app has set up the session.
  private func lookAgain() {
    if !isPlaying { onStopped?() }
  }

  /// Every player from before is of no use any more.
  private func wasReset() {
    player = nil
    onStopped?()
    onChance?()
  }
}

/// Made here, so that the app does not have to carry a file of nothing.
enum Silence {
  private static var rate: UInt32 { 8_000 }

  /// A WAVE file with one channel of 16 bits.
  static func wave(seconds: Int) -> Data {
    let bytesPerFrame: UInt16 = 2
    let length = rate * UInt32(bytesPerFrame) * UInt32(seconds)
    var data = Data(capacity: 44 + Int(length))
    func add<Number: FixedWidthInteger>(_ number: Number) {
      withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: "RIFF".utf8)
    add(36 + length)
    data.append(contentsOf: "WAVEfmt ".utf8)
    add(UInt32(16))
    add(UInt16(1))  // Samples as they are
    add(UInt16(1))  // Channels
    add(rate)
    add(rate * UInt32(bytesPerFrame))
    add(bytesPerFrame)
    add(UInt16(16))  // Bits
    data.append(contentsOf: "data".utf8)
    add(length)
    data.append(Data(count: Int(length)))
    return data
  }
}
