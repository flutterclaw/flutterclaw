import Flutter
import UIKit

/// The channel of the bars. Before iOS 26 it takes no part: Flutter draws them there.
@MainActor
final class ChromeBars {
  private let channel: FlutterMethodChannel
  /// A `ChromeHost`, which cannot be named in a property that exists on every version.
  private var host: AnyObject?
  private weak var container: FcChromeController?

  /// The engine outlives its window. The bars of the next one get what the last one had, because Dart
  /// only sends what has changed.
  private var last: ChromeSpec?
  private var shade: ChromeShade?
  private var pictures: [String: UIImage] = [:]

  init(_ messenger: any FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "ai.flutterclaw/design/chrome", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      nonisolated(unsafe) let call = call
      nonisolated(unsafe) let result = result
      MainActor.assumeIsolated { self?.handle(call, result) ?? result(nil) }
    }
  }

  var isAttached: Bool { host != nil && container != nil }

  func attach(to container: FcChromeController) {
    guard #available(iOS 26.0, *), self.container !== container else { return }
    (host as? ChromeHost)?.remove()
    let host = ChromeHost(container: container, events: ChromeEvents(channel))
    host.pictures = pictures
    if let last { host.update(last) }
    host.show(shade)
    self.host = host
    self.container = container
  }

  func windowDidResize() {
    if #available(iOS 26.0, *) { (host as? ChromeHost)?.windowDidResize() }
  }

  func detach() {
    channel.setMethodCallHandler(nil)
    if #available(iOS 26.0, *) { (host as? ChromeHost)?.remove() }
    host = nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    // Dart only asks for bars after it has heard that they are there.
    guard #available(iOS 26.0, *), let host = host as? ChromeHost else {
      return result(FlutterMethodNotImplemented)
    }
    switch call.method {
    case "update":
      let spec = ChromeSpec(Payload(call.arguments))
      last = spec
      host.update(spec)
      // The insets are right by now, which Dart waits for.
      result(nil)
    case "shade":
      shade = ChromeShade(Payload(call.arguments))
      host.show(shade)
      result(nil)
    case "art":
      let arguments = call.arguments as? [String: Any]
      let scale = (arguments?["scale"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
      guard let key = arguments?["key"] as? String,
        let data = arguments?["png"] as? FlutterStandardTypedData,
        let picture = UIImage(data: data.data, scale: scale)
      else {
        return result(
          FlutterError(code: "bad_picture", message: "Not a picture with a key", details: nil))
      }
      pictures[key] = picture
      host.pictures = pictures
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
