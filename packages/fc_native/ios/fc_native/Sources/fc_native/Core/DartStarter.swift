import Foundation

/// Starts Dart when something needs it and no window did.
///
/// A window starts Dart by itself. A button of a notification, a background task or Siri can bring
/// up the process without one.
@MainActor
final class DartStarter {
  /// Starts an engine without a window. Set by the app when it launches.
  var start: (() -> Void)?

  /// The plugin of the engine that runs now.
  private weak var plugin: AnyObject?

  func ensure() {
    guard plugin == nil else { return }
    guard let start else {
      Log.system.error("Dart is needed, but the app did not say how to start it")
      return
    }
    start()
  }

  /// An engine registered `plugin`, whoever started it.
  func didStart(_ plugin: AnyObject) {
    self.plugin = plugin
  }

  /// False when another engine took over in the meantime.
  func didStop(_ plugin: AnyObject) -> Bool {
    guard self.plugin === plugin || self.plugin == nil else { return false }
    self.plugin = nil
    return true
  }
}
