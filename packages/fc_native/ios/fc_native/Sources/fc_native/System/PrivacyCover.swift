import UIKit

/// Covers the window in the app switcher while the app shows a secret.
///
/// iOS has no way to block screenshots; it only takes its own picture when the app goes to the
/// background, and that picture is what this hides.
@MainActor
final class PrivacyCover {
  private var observers: [any NSObjectProtocol] = []
  private var covers: [UIView] = []

  func set(_ isOn: Bool) {
    guard isOn != !observers.isEmpty else { return }
    guard isOn else {
      for observer in observers { NotificationCenter.default.removeObserver(observer) }
      observers = []
      uncover()
      return
    }
    observers = [
      observe(UIScene.willDeactivateNotification) { $0.cover($1) },
      observe(UIScene.didActivateNotification) { cover, _ in cover.uncover() },
    ]
  }

  private func observe(
    _ name: Notification.Name, _ action: @escaping @MainActor (PrivacyCover, UIScene) -> Void
  ) -> any NSObjectProtocol {
    // Without a queue it is certain that the cover is there before the system takes its picture.
    NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) {
      [weak self] notification in
      nonisolated(unsafe) let scene = notification.object as? UIScene
      MainActor.assumeIsolated {
        guard let self, let scene else { return }
        action(self, scene)
      }
    }
  }

  private func cover(_ scene: UIScene) {
    guard covers.isEmpty, let scene = scene as? UIWindowScene else { return }
    for window in scene.windows where !window.isHidden {
      covers.append(
        LockSign.lay(over: window, color: .systemBackground, symbolColor: .secondaryLabel))
    }
  }

  private func uncover() {
    for cover in covers { cover.removeFromSuperview() }
    covers = []
  }
}
