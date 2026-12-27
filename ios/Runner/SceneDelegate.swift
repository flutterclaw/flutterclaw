import Flutter
import UIKit
import fc_design
import fc_native

/// The window of the app.
final class SceneDelegate: FlutterSceneDelegate {
  private weak var flutter: FlutterViewController?

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene,
      let app = UIApplication.shared.delegate as? AppDelegate
    else { return }
    let flutter = FlutterViewController(engine: app.engine, nibName: nil, bundle: nil)
    // Keeps the launch screen until Dart has drawn something.
    flutter.loadDefaultSplashScreenView()
    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = flutter
    self.window = window
    self.flutter = flutter
    // Plugins hear about the scene because the Flutter controller is the root at this moment.
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // Puts the bars of the system above it.
    FcChromeController.install(in: window)
    window.makeKeyAndVisible()

    open(connectionOptions.urlContexts)
    for activity in connectionOptions.userActivities { _ = FcNative.shared.open(activity) }
    if let shortcut = connectionOptions.shortcutItem { _ = FcNative.shared.open(shortcut) }
  }

  override func sceneDidDisconnect(_ scene: UIScene) {
    super.sceneDidDisconnect(scene)
    // The engine goes on without a window and is ready for the next one.
    flutter?.engine.viewController = nil
    window = nil
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: contexts)
    open(contexts)
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if !FcNative.shared.open(userActivity) { super.scene(scene, continue: userActivity) }
  }

  override func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    if FcNative.shared.open(shortcutItem) {
      completionHandler(true)
    } else {
      super.windowScene(
        windowScene, performActionFor: shortcutItem, completionHandler: completionHandler)
    }
  }

  private func open(_ contexts: Set<UIOpenURLContext>) {
    for context in contexts { FcNative.shared.open(context.url) }
  }
}
