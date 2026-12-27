import UIKit

/// The seconds that iOS gives an app after it left the screen.
@MainActor
protocol BackgroundTimeSource: AnyObject {
  /// Called a few seconds before the time is over.
  var onRunningOut: (() -> Void)? { get set }

  /// Asks for the time. Does nothing while it is already held.
  func begin()

  /// Gives back what is left, so that iOS can suspend the app early and save energy.
  func end()
}

@MainActor
final class BackgroundTime: BackgroundTimeSource {
  /// How long before the end Dart is told: enough to write down where it was.
  private static var notice: TimeInterval { 5 }

  var onRunningOut: (() -> Void)?

  private var task = UIBackgroundTaskIdentifier.invalid
  private var warning: Task<Void, Never>?

  func begin() {
    guard task == .invalid else {
      // Already warned: whoever came late must know as well.
      if warning == nil { onRunningOut?() }
      return
    }
    task = UIApplication.shared.beginBackgroundTask(withName: "ai.flutterclaw.leases") {
      [weak self] in
      // The system calls this on the main thread and ends the app if the task is still open when it
      // returns, so nothing may be deferred here.
      MainActor.assumeIsolated {
        self?.runOut()
        self?.end()
      }
    }
    guard task != .invalid else {
      Log.system.info("iOS gives no time in the background")
      onRunningOut?()
      return
    }
    warning = Task { [weak self] in
      while !Task.isCancelled {
        let left = UIApplication.shared.backgroundTimeRemaining - Self.notice
        if left <= 0 {
          self?.runOut()
          return
        }
        // The remaining time is a huge number until the app really is in the background.
        try? await Task.sleep(nanoseconds: UInt64(min(left, 30) * 1_000_000_000))
      }
    }
  }

  func end() {
    warning?.cancel()
    warning = nil
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }

  private func runOut() {
    guard let warning else { return }
    warning.cancel()
    self.warning = nil
    onRunningOut?()
  }
}
