import Foundation

/// What the service of Android is on an iPhone: the app goes on behind other apps and while the
/// phone is locked, and a Live Activity shows the agent that answers.
@MainActor
final class AwakeService {
  let hold: BackgroundHold

  /// It has ended, and not because Dart wanted it.
  var onStopped: ((NativeServiceStop) -> Void)?

  /// It goes on after the system had ended it.
  var onBack: (() -> Void)?

  /// They pressed *Stop*, and have not opened the app since.
  private(set) var wasStoppedByUser = false

  var startedAt: Date? { hold.startedAt }

  private let display: (any RunDisplay)?

  /// What it says while Dart wants it.
  private var notice: NativeServiceNotice?

  init(hold: BackgroundHold, display: (any RunDisplay)?) {
    self.hold = hold
    self.display = display
    hold.onLost = { [weak self] in self?.onStopped?(.system) }
    hold.onBack = { [weak self] in
      self?.show()
      self?.onBack?()
    }
    hold.onGivenUp = { [weak self] in
      guard let display = self?.display else { return }
      Task { await display.doubtService() }
    }
  }

  func start(_ notice: NativeServiceNotice) throws {
    self.notice = notice
    try hold.start()
    show()
  }

  func update(_ notice: NativeServiceNotice) {
    guard self.notice != nil else { return }
    self.notice = notice
    show()
  }

  func stop() {
    let wasOn = notice != nil
    notice = nil
    hold.stop()
    if wasOn { hide() }
  }

  func stopForUser() {
    wasStoppedByUser = true
    stop()
    onStopped?(.user)
  }

  func willEnterForeground() {
    wasStoppedByUser = false
    hold.willEnterForeground()
  }

  /// Only now iOS lets an app begin to show something. What it has taken away after some hours comes
  /// back as well.
  func didBecomeActive() {
    willEnterForeground()
    show()
  }

  /// The user has swiped the app away, or the system ends it.
  func willTerminate() {
    guard notice != nil else { return }
    display?.endAtOnce()
  }

  private func show() {
    guard let notice, let startedAt, let display else { return }
    Task { await display.showService(notice, since: startedAt) }
  }

  private func hide() {
    guard let display else { return }
    Task { await display.endService() }
  }
}
