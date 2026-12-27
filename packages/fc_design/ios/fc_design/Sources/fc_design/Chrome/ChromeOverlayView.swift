import UIKit

/// Lets every touch through to Flutter that does not land on a control of the bars.
@available(iOS 26.0, *)
@MainActor
final class ChromeOverlayView: UIView {
  weak var bars: UITabBarController?

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard let bars, let hit = super.hitTest(point, with: event), hit !== self else { return nil }
    guard let page = bars.selectedTab?.viewController?.view else { return nil }
    if hit.isDescendant(of: page) { return isControl(hit, in: page) ? hit : nil }
    // Tab bar, sidebar or accessory, but not what surrounds them and the page. The tab bar itself is
    // wider than its glass.
    if page.isDescendant(of: hit) || hit === bars.tabBar { return nil }
    return hit
  }

  /// Between the buttons of a navigation bar the touch belongs to the content below, and so does all
  /// that is outside of the bar: the view of the navigation controller, which covers the whole page,
  /// has gestures of its own for going back.
  private func isControl(_ hit: UIView, in page: UIView) -> Bool {
    var isControl = false
    var view: UIView? = hit
    while let current = view, current !== page {
      if current is UINavigationBar { return isControl }
      if current is UIControl || !(current.gestureRecognizers ?? []).isEmpty { isControl = true }
      view = current.superview
    }
    return false
  }
}
