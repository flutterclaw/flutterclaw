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
    FcNative.shared.didFinishLaunching { [weak self] in
      _ = self?.engine
    }
    if #available(iOS 16.0, *) { AgentShortcuts.keepUpToDate() }
    keepWhatsAppOutOfBackups()
    // The directory may be made while the app is open. A backup is made while it is not.
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in keepWhatsAppOutOfBackups() }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

/// Keeps what links this phone to WhatsApp out of the backups of iCloud and of computers: the
/// keys that change with every message would be used twice from an old copy.
///
/// Dart makes the directories, so one that is not there yet is left alone.
func keepWhatsAppOutOfBackups(
  support: URL = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0],
  documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
) {
  let folders = [
    support.appendingPathComponent("flutterclaw/whatsapp", isDirectory: true),
    // Where version 1 kept the keys, until they are deleted.
    documents.appendingPathComponent("whatsapp-auth", isDirectory: true),
  ]
  var values = URLResourceValues()
  values.isExcludedFromBackup = true
  for var folder in folders {
    try? folder.setResourceValues(values)
  }
}
