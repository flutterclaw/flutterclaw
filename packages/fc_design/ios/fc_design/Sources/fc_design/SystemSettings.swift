import Flutter
import UIKit

/// Tells Dart about settings that Flutter does not report, and UIKit about those of the app.
@MainActor
final class SystemSettings {
  private let channel: FlutterMethodChannel
  private var observers: [any NSObjectProtocol] = []
  private weak var container: FcChromeController?
  private var style = UIUserInterfaceStyle.unspecified
  private var isRightToLeft: Bool?

  /// Whether the bars of the system are there.
  var hasBars: () -> Bool = { false }

  init(_ messenger: any FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "ai.flutterclaw/design/system", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      nonisolated(unsafe) let call = call
      nonisolated(unsafe) let result = result
      MainActor.assumeIsolated { self?.handle(call, result) ?? result(nil) }
    }
    for name in [
      UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      UIAccessibility.prefersCrossFadeTransitionsStatusDidChange,
    ] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
          [weak self] _ in
          MainActor.assumeIsolated { self?.report() }
        })
    }
  }

  func attach(to container: FcChromeController) {
    self.container = container
    // The window comes with the first layout.
    DispatchQueue.main.async { [weak self] in self?.applyAppearance() }
    report()
  }

  func detach() {
    channel.setMethodCallHandler(nil)
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
  }

  private var values: [String: Any] {
    [
      "nativeBars": hasBars(),
      "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
      "crossFade": UIAccessibility.prefersCrossFadeTransitions,
    ]
  }

  private func report() { channel.invokeMethod("changed", arguments: values) }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    switch call.method {
    case "get":
      result(values)
    case "appearance":
      let arguments = call.arguments as? [String: Any]
      style = (arguments?["dark"] as? Bool).map { $0 ? .dark : .light } ?? .unspecified
      isRightToLeft = arguments?["rightToLeft"] as? Bool
      applyAppearance()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Of the window, so that alerts and menus follow as well.
  private func applyAppearance() {
    guard let container else { return }
    container.viewIfLoaded?.window?.overrideUserInterfaceStyle = style
    if #available(iOS 17.0, *), let isRightToLeft {
      container.traitOverrides.layoutDirection = isRightToLeft ? .rightToLeft : .leftToRight
    }
  }
}
