import UIKit

/// Lets every touch through to Flutter that does not land on a control of the bars.
@available(iOS 26.0, *)
@MainActor
final class ChromeOverlayView: UIView {
  weak var bars: UITabBarController?

  /// Whether the bars can only be looked at. A touch goes to the scrim of Flutter below them, which
  /// closes the sheet if it can be closed that way.
  var isShaded = false {
    didSet {
      guard isShaded != oldValue, let view = bars?.view else { return }
      view.isUserInteractionEnabled = !isShaded
      view.accessibilityElementsHidden = isShaded
      if isShaded {
        // The keyboard may have been in the sidebar.
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
      }
    }
  }

  /// Dims the sidebar. Flutter leaves out this part of its scrim, because glass is above all of it.
  private lazy var shadeView: UIView = {
    let view = UIView()
    view.isUserInteractionEnabled = false
    view.autoresizingMask = .flexibleHeight
    addSubview(view)
    return view
  }()

  /// Dart sends one with every frame in which the sheet moves, so nothing is animated here.
  func show(_ shade: ChromeShade?) {
    guard let shade else { return shadeView.isHidden = true }
    shadeView.isHidden = false
    shadeView.backgroundColor = shade.color
    shadeView.frame = CGRect(x: shade.left, y: 0, width: shade.width, height: bounds.height)
  }

  override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
    if isShaded, let next = context.nextFocusedItem,
      UIFocusSystem.environment(self, contains: next)
    {
      return false
    }
    return super.shouldUpdateFocus(in: context)
  }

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
