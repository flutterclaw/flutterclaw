import Flutter

/// Tells Dart what the user did in the bars.
@MainActor
final class ChromeEvents {
  private let channel: FlutterMethodChannel

  init(_ channel: FlutterMethodChannel) { self.channel = channel }

  func send(_ event: String, _ arguments: [String: Any]? = nil) {
    channel.invokeMethod(event, arguments: arguments)
  }
}
