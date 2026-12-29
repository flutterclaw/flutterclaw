import UIKit

/// What can be made darker. `UIScreen`, and a stand-in in tests.
@MainActor
protocol ScreenLight: AnyObject {
  var brightness: CGFloat { get set }
}

extension UIScreen: ScreenLight {}

/// Turns the light of the screen down for a page that stays on for hours.
///
/// iOS keeps a brightness that an app has set until the iPhone is locked, so the one the user had
/// comes back whenever the app is not in front, and the screen is dimmed again when it returns.
@MainActor
final class ScreenDimmer {
  /// Dim, and still readable in a dark room.
  static var low: CGFloat { 0.05 }

  private let center: NotificationCenter
  private let screen: @MainActor () -> (any ScreenLight)?
  private let isInBackground: @MainActor () -> Bool
  private var isWanted = false
  private var dimmed: (screen: any ScreenLight, before: CGFloat)?
  private var observers: [any NSObjectProtocol] = []

  init(
    center: NotificationCenter = .default,
    screen: @escaping @MainActor () -> (any ScreenLight)? = { ActiveWindow.current?.screen },
    isInBackground: @escaping @MainActor () -> Bool = {
      UIApplication.shared.applicationState == .background
    }
  ) {
    self.center = center
    self.screen = screen
    self.isInBackground = isInBackground
  }

  func set(_ on: Bool) {
    isWanted = on
    if on {
      watch()
      if !isInBackground() { dim() }
    } else {
      restore()
      for observer in observers { center.removeObserver(observer) }
      observers = []
    }
  }

  private func watch() {
    guard observers.isEmpty else { return }
    let leaving = [
      UIApplication.willResignActiveNotification, UIApplication.willTerminateNotification,
    ]
    observers = leaving.map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.restore() }
      }
    }
    observers.append(
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.dim() }
      })
  }

  private func dim() {
    guard isWanted, dimmed == nil, let screen = screen() else { return }
    dimmed = (screen, screen.brightness)
    screen.brightness = min(screen.brightness, Self.low)
  }

  private func restore() {
    guard let dimmed else { return }
    dimmed.screen.brightness = dimmed.before
    self.dimmed = nil
  }
}
