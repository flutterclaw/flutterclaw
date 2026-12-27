import UIKit

/// What a tab contains: one navigation bar for each page that stands next to others.
@available(iOS 26.0, *)
@MainActor
final class ChromePageController: UIViewController {
  private(set) var columns: [ChromeColumnController] = []
  private var barsHidden = true
  private let events: ChromeEvents
  private weak var window: UIView?

  var onSafeAreaChange: (() -> Void)?

  /// `window` is the view whose coordinates Dart uses.
  init(events: ChromeEvents, window: UIView) {
    self.events = events
    self.window = window
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  func update(
    _ specs: [ChromeColumn], look: ChromeLook, animated: Bool, picture: (String) -> UIImage?
  ) {
    loadViewIfNeeded()
    while columns.count > specs.count { removeLast() }
    while columns.count < specs.count { append() }
    for (column, spec) in zip(columns, specs) {
      column.update(
        spec, picture: spec.title.art.flatMap(picture), look: look, animated: animated)
    }
    placeColumns()
  }

  func setBarsHidden(_ hidden: Bool, animated: Bool) {
    barsHidden = hidden
    for column in columns where column.isNavigationBarHidden != hidden {
      column.setNavigationBarHidden(hidden, animated: animated)
    }
  }

  private func append() {
    let column = ChromeColumnController()
    column.events = events
    column.onSafeAreaChange = { [weak self] in self?.onSafeAreaChange?() }
    addChild(column)
    view.addSubview(column.view)
    column.didMove(toParent: self)
    column.setNavigationBarHidden(barsHidden, animated: false)
    if columns.isEmpty { setContentScrollView(column.edgeView, for: .bottom) }
    columns.append(column)
  }

  private func removeLast() {
    let column = columns.removeLast()
    column.willMove(toParent: nil)
    column.view.removeFromSuperview()
    column.removeFromParent()
    if columns.isEmpty { setContentScrollView(nil, for: .bottom) }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    placeColumns()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    onSafeAreaChange?()
  }

  private func placeColumns() {
    for column in columns {
      let frame = frame(of: column.spec)
      if column.view.frame != frame { column.view.frame = frame }
    }
  }

  private func frame(of spec: ChromeColumn?) -> CGRect {
    guard let window, let start = spec?.start, let width = spec?.width else { return view.bounds }
    let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    let left = rightToLeft ? window.bounds.width - start - width : start
    let pane = CGRect(x: left, y: 0, width: width, height: window.bounds.height)
    // UIKit may have given us less than the window, next to a sidebar.
    let visible = view.convert(pane, from: window).intersection(view.bounds)
    return visible.isNull ? view.bounds : visible
  }
}
