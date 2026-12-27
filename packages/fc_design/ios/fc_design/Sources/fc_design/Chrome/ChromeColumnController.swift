import UIKit

/// The navigation bar of one page, above an empty view.
@available(iOS 26.0, *)
@MainActor
final class ChromeColumnController: UINavigationController {
  private let page = ChromeEdgeController()
  private let titleView = ChromeTitleView()
  private lazy var leading = ChromeItemRow(.leading, of: page.navigationItem)
  private lazy var trailing = ChromeItemRow(.trailing, of: page.navigationItem)
  private(set) var spec: ChromeColumn?

  var events: ChromeEvents?
  var onSafeAreaChange: (() -> Void)? {
    get { page.onSafeAreaChange }
    set { page.onSafeAreaChange = newValue }
  }

  /// Gives the bars of UIKit their edge effect.
  var edgeView: UIScrollView { page.edge }

  init() {
    super.init(nibName: nil, bundle: nil)
    setViewControllers([page], animated: false)
    setNavigationBarHidden(true, animated: false)
    page.navigationItem.titleView = titleView
    page.navigationItem.largeTitleDisplayMode = .never
    titleView.onTap = { [weak self] path in
      guard let self, let spec else { return }
      events?.send("title", ["page": spec.page, "path": path])
    }
    let tap = { [weak self] (page: Int, id: String, path: [Int]) in
      guard let self else { return }
      if id == Self.backId {
        events?.send("back", ["page": page])
      } else {
        events?.send("item", ["page": page, "id": id, "path": path])
      }
    }
    leading.onTap = tap
    trailing.onTap = tap
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  private static let backId = "fc.back"

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    // Going back is a gesture of Flutter, which moves the page.
    interactivePopGestureRecognizer?.isEnabled = false
    interactiveContentPopGestureRecognizer?.isEnabled = false
    // Symbols in the bar are the color of text; the accent is for the one main action.
    navigationBar.tintColor = .label
  }

  func update(_ next: ChromeColumn, picture: UIImage?, look: ChromeLook, animated: Bool) {
    let samePage = next.page == spec?.page
    spec = next
    // Shown by the system where it has no room for the view: in the large content viewer and in a bar
    // at the side.
    page.navigationItem.title = next.title.visible ? next.title.title : nil
    titleView.update(next.title, picture: picture, animated: animated && samePage)
    titleView.tintColor = look.accent
    var start: [ChromeItem] = []
    if let back = next.back {
      start.append(ChromeItem(id: Self.backId, title: back, symbol: "chevron.backward"))
    }
    if let item = next.leading { start.append(item) }
    leading.update(start, page: next.page, look: look, animated: animated)
    trailing.update(next.items, page: next.page, look: look, animated: animated)
    page.isScrolledUnder = next.scrolledUnder
  }

  /// Where the content begins, below the bar, in the coordinates of `target`.
  func contentTop(in target: UIView) -> CGFloat {
    page.view.convert(CGPoint(x: 0, y: page.view.safeAreaInsets.top), to: target).y
  }
}

/// Nothing but a clear scroll view. UIKit takes from its position whether content is below a bar, and
/// draws the scroll edge effect for it.
@available(iOS 26.0, *)
@MainActor
private final class ChromeEdgeController: UIViewController {
  let edge = UIScrollView()
  var onSafeAreaChange: (() -> Void)?

  var isScrolledUnder = false {
    didSet { if isScrolledUnder != oldValue { place() } }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    edge.backgroundColor = .clear
    edge.isUserInteractionEnabled = false
    edge.contentInsetAdjustmentBehavior = .never
    edge.showsVerticalScrollIndicator = false
    // A tap on the status bar belongs to Flutter. UIKit ignores it if two views want it.
    edge.scrollsToTop = false
    edge.accessibilityElementsHidden = true
    edge.frame = view.bounds
    edge.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(edge)
    setContentScrollView(edge)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    place()
  }

  /// Two points taller than what is visible: in the middle there is content beyond both edges.
  private func place() {
    guard isViewLoaded else { return }
    let size = CGSize(width: edge.bounds.width, height: edge.bounds.height + 2)
    if edge.contentSize != size { edge.contentSize = size }
    let offset = CGPoint(x: 0, y: isScrolledUnder ? 1 : 0)
    if edge.contentOffset != offset { edge.contentOffset = offset }
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    onSafeAreaChange?()
  }
}
