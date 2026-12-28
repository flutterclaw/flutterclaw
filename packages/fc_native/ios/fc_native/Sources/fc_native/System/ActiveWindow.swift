import UIKit

/// Where sheets of the system appear.
@MainActor
enum ActiveWindow {
  static var current: UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.keyWindow ?? scene?.windows.first
  }

  /// The controller on top, which can present another.
  static var topController: UIViewController? {
    var controller = current?.rootViewController
    while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
      controller = presented
    }
    return controller
  }
}
