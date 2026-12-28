import UIKit

/// Lies over the window from the moment the app leaves the screen until Dart says what to show. An
/// engine that gets its surface back draws the last picture first, which may be one of the content.
/// The system takes its own picture for the app switcher after this, too.
@MainActor
final class WindowCover {
  private var look: NativeCover?
  private var observers: [any NSObjectProtocol] = []
  private var covers: [UIView] = []
  private var isDown = false

  /// The app is not on the screen. Its own state still says so for a while after it came back.
  private var isAway = false

  func set(_ look: NativeCover?) {
    self.look = look
    guard look != nil else {
      for observer in observers { NotificationCenter.default.removeObserver(observer) }
      observers = []
      isAway = false
      lift()
      return
    }
    guard observers.isEmpty else { return }
    observers = [
      observe(UIScene.didEnterBackgroundNotification) { cover, scene in
        cover.isDown = true
        cover.isAway = true
        cover.lay(over: scene)
      },
      // The window may be another one now.
      observe(UIScene.willEnterForegroundNotification) { cover, scene in
        cover.isAway = false
        if cover.isDown { cover.lay(over: scene) }
      },
    ]
  }

  func reveal() {
    if !isAway { lift() }
  }

  private func observe(
    _ name: Notification.Name, _ action: @escaping @MainActor (WindowCover, UIScene) -> Void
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

  private func lay(over scene: UIScene) {
    guard let look, let scene = scene as? UIWindowScene else { return }
    for window in scene.windows
    where !window.isHidden && !covers.contains(where: { $0.superview === window }) {
      covers.append(
        LockSign.lay(
          over: window,
          color: UIColor(argb: UInt32(argb: look.color)),
          symbolColor: UIColor(argb: UInt32(argb: look.symbolColor))))
    }
  }

  private func lift() {
    isDown = false
    for cover in covers { cover.removeFromSuperview() }
    covers = []
  }
}

/// A plain surface with a lock in the middle.
@MainActor
enum LockSign {
  static func lay(over window: UIWindow, color: UIColor, symbolColor: UIColor) -> UIView {
    let cover = UIView(frame: window.bounds)
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.backgroundColor = color
    // What lies below is not read aloud either.
    cover.accessibilityViewIsModal = true
    let symbol = UIImageView(image: UIImage(systemName: "lock.fill"))
    symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .largeTitle)
    symbol.tintColor = symbolColor
    symbol.translatesAutoresizingMaskIntoConstraints = false
    cover.addSubview(symbol)
    NSLayoutConstraint.activate([
      symbol.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
      symbol.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
    ])
    window.addSubview(cover)
    return cover
  }
}
