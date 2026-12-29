import Foundation

/// Keeps the app awake behind other apps and while the phone is locked, with a sound that nobody
/// hears.
///
/// It sounds only while the app is not on the screen and somebody asked for it. When the system
/// takes the sound, for a telephone call or for Siri, it takes it up again as soon as it may.
@MainActor
final class BackgroundHold {
  typealias Later = @MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void

  /// Before each try after the sound was taken. Not every interruption tells that it is over, such as
  /// headphones that went away. Together they are shorter than the time that iOS leaves an app that
  /// it is about to suspend.
  static let pauses: [TimeInterval] = [1, 3, 6, 10]

  /// The process is held, or not any more.
  var onHolding: ((Bool) -> Void)?

  /// The system has ended it. It comes back by itself if it can.
  var onLost: (() -> Void)?

  /// It is about to be tried whether the sound is free again. The process has to stay awake for that.
  var onTrying: (() -> Void)?

  /// It has come back after `onLost`.
  var onBack: (() -> Void)?

  /// No try is left. Only the system or the user can bring it back now.
  var onGivenUp: (() -> Void)?

  private let makeSound: @MainActor () -> any HoldSound
  private let now: () -> Date
  private let later: Later
  private var sound: (any HoldSound)?
  private var use = NativeSoundUse.none
  private var isInBackground: Bool
  private var isHolding = false

  /// Asked for, and the system does not allow it now.
  private var isWaiting = false
  private var tries = 0

  /// Which of the planned tries counts. The ones before it do nothing.
  private var plan = 0

  /// Since when it goes on. Nil when nobody asked for it, or the system has ended it.
  private(set) var startedAt: Date?

  init(
    isInBackground: Bool,
    makeSound: @escaping @MainActor () -> any HoldSound = { SilentSound() },
    now: @escaping () -> Date = { Date() },
    later: @escaping Later = { seconds, work in
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(work) }
    }
  ) {
    self.isInBackground = isInBackground
    self.makeSound = makeSound
    self.now = now
    self.later = later
  }

  // MARK: What Dart asks for

  func start() throws {
    if isInBackground, !isHolding {
      do {
        try hold()
      } catch {
        Log.system.info("The app cannot be held now: \(error)")
        if !isWaiting { wait() }
        throw NativeError(
          code: "background", message: "iOS does not let the app go on now", details: nil)
      }
    }
    waitNoMore()
    startedAt = startedAt ?? now()
  }

  func stop() {
    startedAt = nil
    waitNoMore()
    rest()
  }

  /// Another part of the app needs the sound, or none does any more.
  func setUse(_ next: NativeSoundUse) {
    guard next != use else { return }
    use = next
    if next == .none { currentSound().giveBack() }
    if isWaiting {
      tryAgain()
    } else {
      playAgain()
    }
  }

  // MARK: What the system does

  func didEnterBackground() {
    isInBackground = true
    guard startedAt != nil, !isHolding else { return }
    do {
      try hold()
    } catch {
      Log.system.info("The app cannot be held: \(error)")
      lose()
    }
  }

  func willEnterForeground() {
    guard isInBackground else { return }
    isInBackground = false
    let wasWaiting = isWaiting
    waitNoMore()
    rest()
    guard wasWaiting else { return }
    startedAt = now()
    onBack?()
  }

  // MARK: -

  private func hold() throws {
    try play()
    isHolding = true
    onHolding?(true)
  }

  /// A call keeps the app awake by itself. During everything else there are pauses, such as while an
  /// agent thinks about what to say, so the silence goes on below it.
  private func play() throws {
    if use == .call {
      currentSound().pause()
    } else {
      // What had the sound before an interruption sets it up anew when it goes on.
      try currentSound().begin(setsUp: use == .none || isWaiting)
    }
  }

  private func lose() {
    startedAt = nil
    sound?.pause()
    letGo()
    onLost?()
    wait()
  }

  private func rest() {
    guard let sound else { return }
    sound.end()
    if use == .none { sound.giveBack() }
    self.sound = nil
    letGo()
  }

  private func letGo() {
    guard isHolding else { return }
    isHolding = false
    onHolding?(false)
  }

  private func currentSound() -> any HoldSound {
    if let sound { return sound }
    let made = makeSound()
    made.onInterrupted = { [weak self] in
      guard let self, self.isHolding else { return }
      self.lose()
    }
    made.onChance = { [weak self] in
      guard let self, self.isWaiting else { return }
      self.tries = 0
      self.onTrying?()
      self.tryAgain()
    }
    made.onStopped = { [weak self] in self?.playAgain() }
    sound = made
    return made
  }

  private func playAgain() {
    guard isHolding else { return }
    do {
      try play()
    } catch {
      lose()
    }
  }

  // MARK: After the system has taken the sound

  private func wait() {
    isWaiting = true
    tries = 0
    onTrying?()
    planTry()
  }

  private func waitNoMore() {
    isWaiting = false
    plan += 1
  }

  private func planTry() {
    guard tries < Self.pauses.count else {
      onGivenUp?()
      return
    }
    let pause = Self.pauses[tries]
    tries += 1
    plan += 1
    let planned = plan
    later(pause) { [weak self] in
      guard let self, self.plan == planned else { return }
      self.tryAgain()
    }
  }

  private func tryAgain() {
    // A call of ours ends when something else takes the sound, and then the use changes.
    guard isWaiting, use != .call else { return }
    do {
      try hold()
    } catch {
      planTry()
      return
    }
    waitNoMore()
    startedAt = now()
    onBack?()
  }
}
