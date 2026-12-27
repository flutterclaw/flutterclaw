import Flutter
import UIKit
import fc_native

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// The one engine of the process.
  ///
  /// It belongs to the process and not to a window: iOS starts the app without one for a button of
  /// a notification, a background task, a place or Siri, and it may take the window away while Dart
  /// still has work to do.
  private(set) lazy var engine: FlutterEngine = {
    let engine = FlutterEngine(name: "main")
    engine.run()
    // Dart runs on this thread and cannot call a plugin before this returns.
    GeneratedPluginRegistrant.register(with: engine)
    return engine
  }()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FcNative.shared.didFinishLaunching(notifications: self) { [weak self] in
      _ = self?.engine
    }
    if #available(iOS 16.0, *) { AgentShortcuts.keepUpToDate() }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
