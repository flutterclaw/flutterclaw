import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../model/error.dart';

/// Waits on this device for the browser to come back from a sign-in page.
///
/// It listens on 127.0.0.1 only and is closed as soon as the sign-in ends.
/// Every page and app on the device can send requests to it, so it does not
/// react to an address that this sign-in did not hand out.
final class LoopbackListener {
  LoopbackListener._(this._server, this.path, this._state) {
    _server.listen(_answer);
  }

  /// With [state], only a request that carries it as a parameter counts.
  /// Otherwise [path] has to be impossible to guess. Takes the first of [ports]
  /// that is free, where 0 stands for any. Throws an [LlmException].
  static Future<LoopbackListener> bind(
    String path, {
    String? state,
    List<int> ports = const [0],
  }) async {
    IOException? problem;
    for (final port in ports) {
      try {
        final server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        return LoopbackListener._(server, path, state);
      } on IOException catch (error) {
        problem = error;
      }
    }
    throw LlmException(
      LlmFailure.unknown,
      'This device cannot receive the answer of a sign-in: $problem',
    );
  }

  static const String _page =
      '<!doctype html><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width">'
      '<title>FlutterClaw</title>'
      '<body style="font:18px system-ui;text-align:center;margin-top:20vh">'
      'You can close this page and return to FlutterClaw.</body>';

  final HttpServer _server;
  final String path;
  final String? _state;
  final Completer<Uri> _redirect = Completer();

  int get port => _server.port;

  /// The URL the browser was sent back to.
  Future<Uri> get redirect => _redirect.future;

  /// Whether [address] is one this sign-in handed out, whatever its host.
  bool isOurs(Uri address) {
    if (!constantTimeEquals(address.path, path)) return false;
    try {
      final state = address.queryParameters['state'] ?? '';
      return _state == null || constantTimeEquals(state, _state);
    } on FormatException {
      return false; // Not valid UTF-8.
    }
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final isAnswer = request.method == 'GET' && isOurs(request.uri);
    response.statusCode = isAnswer ? HttpStatus.ok : HttpStatus.notFound;
    if (isAnswer) {
      response.headers.contentType = ContentType.html;
      // The address holds a one-time code.
      response.headers.set('referrer-policy', 'no-referrer');
      response.write(_page);
    }
    try {
      await response.close();
    } on IOException {
      // The browser left early; its request is all that matters.
    }
    if (isAnswer) take(request.requestedUri);
  }

  /// Counts [address] as the one the browser came back with.
  void take(Uri address) {
    if (!_redirect.isCompleted) _redirect.complete(address);
  }

  Future<void> close() => _server.close(force: true);
}
