import Flutter
import UIKit

/// The root of a window: the Flutter view, and above it the bars of the system.
///
/// They are siblings on purpose. The engine sets `accessibilityElements` of the Flutter view, which hides
/// everything inside of it from VoiceOver.
///
/// The scene delegate of the app installs it on every version of iOS. Without it the app works, but its
/// bars are drawn by Flutter and alerts have to look for a window.
///
/// ```swift
/// final class SceneDelegate: FlutterSceneDelegate {
///   override func scene(
///     _ scene: UIScene, willConnectTo session: UISceneSession,
///     options connectionOptions: UIScene.ConnectionOptions
///   ) {
///     // First, because it looks for the engine in the root of the window.
///     super.scene(scene, willConnectTo: session, options: connectionOptions)
///     FcChromeController.install(in: window)
///   }
/// }
/// ```
///
/// An engine that lives on without a window moves to the container of the next one, with its bars.
///
/// From then on `window.rootViewController` is not a `FlutterViewController` anymore. Use
/// `FcChromeController.flutter(in: window)` for its messenger, or links stop arriving.
public final class FcChromeController: UIViewController {
  public let flutter: FlutterViewController

  private weak var plugin: FcDesignPlugin?
  private var size = CGSize.zero

  public init(flutter: FlutterViewController) {
    self.flutter = flutter
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  /// Puts the Flutter view of `window` into a container. Does nothing if it is in one already.
  @discardableResult
  public static func install(in window: UIWindow?) -> FcChromeController? {
    guard let window else { return nil }
    if let container = window.rootViewController as? FcChromeController { return container }
    guard let flutter = window.rootViewController as? FlutterViewController else { return nil }
    // A view controller cannot be the root and a child.
    window.rootViewController = nil
    let container = FcChromeController(flutter: flutter)
    window.rootViewController = container
    return container
  }

  /// The Flutter view controller of `window`, in a container or not.
  public static func flutter(in window: UIWindow?) -> FlutterViewController? {
    (window?.rootViewController as? FcChromeController)?.flutter
      ?? window?.rootViewController as? FlutterViewController
  }

  public override func viewDidLoad() {
    super.viewDidLoad()
    // Seen for a moment behind a window that is being resized.
    view.backgroundColor = .systemBackground
    embed(flutter, in: view)
    connect()
  }

  public override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // An engine that was prepared by somebody else may get its plugins late.
    connect()
  }

  public override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    guard view.bounds.size != size else { return }
    size = view.bounds.size
    plugin?.windowDidResize()
  }

  private func connect() {
    guard plugin == nil else { return }
    plugin = flutter.valuePublished(byPlugin: FcDesignPlugin.name) as? FcDesignPlugin
    plugin?.attach(to: self)
  }

  func embed(_ child: UIViewController, in parent: UIView) {
    addChild(child)
    child.view.frame = parent.bounds
    child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    parent.addSubview(child.view)
    child.didMove(toParent: self)
  }

  // MARK: - Flutter keeps deciding what `SystemChrome` lets it decide

  public override var childForStatusBarStyle: UIViewController? { flutter }
  public override var childForStatusBarHidden: UIViewController? { flutter }
  public override var childForHomeIndicatorAutoHidden: UIViewController? { flutter }
  public override var childForScreenEdgesDeferringSystemGestures: UIViewController? { flutter }
  public override var childViewControllerForPointerLock: UIViewController? { flutter }
  public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    flutter.supportedInterfaceOrientations
  }
}
