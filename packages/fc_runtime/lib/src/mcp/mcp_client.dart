import 'package:fc_core/fc_core.dart';

/// Talks to one server, whatever the way to it is.
abstract interface class McpClient {
  static const Duration quickTimeout = Duration(seconds: 20);

  /// Sends a request and returns its result. Throws an `McpException`, which
  /// knows whether the server may have done something.
  ///
  /// [headers] are for servers with an address that want them, [timeout] counts
  /// once the server is ready to listen.
  Future<JsonMap> request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    Map<String, String> headers = const {},
    Duration timeout = quickTimeout,
    void Function(JsonMap progress)? onProgress,
  });

  /// Whether the server has said that it offers resources. Known after the first
  /// request.
  bool get hasResources;

  /// Ends the connection, and a program with it.
  Future<void> close();
}
