import Foundation

/// Starts Dart when something needs it and no window did.
///
/// A window starts Dart by itself. A button of a notification, a background task or Siri can bring
/// up the process without one.
@MainActor
final class DartStarter {
  /// Starts an engine without a window. Set by the app when it launches.
  var start: (() -> Void)? {
    didSet { if isWaiting, start != nil { ensure() } }
  }

  /// An intent of the system can be faster than the launch of the app.
  private var isWaiting = false

  /// The plugin of the engine that runs now.
  private weak var plugin: AnyObject?

  func ensure() {
    guard plugin == nil else { return }
    isWaiting = start == nil
    start?()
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
