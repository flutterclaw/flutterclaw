import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

/// Waits on this device for the browser to come back from a sign-in page.
///
/// Only programs on the same phone can reach it, it accepts one answer, and
/// only one with the state it made up itself.
final class LoopbackSignIn {
  LoopbackSignIn._(this._server, this._page);

  /// Listens on a free port of 127.0.0.1. [page] is the HTML the browser
  /// shows at the end; the default says to return to the app.
  static Future<LoopbackSignIn> start({
    String Function(bool succeeded)? page,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final flow = LoopbackSignIn._(server, page ?? _defaultPage);
    server.listen((request) => unawaited(flow._serve(request)));
    return flow;
  }

  final HttpServer _server;
  final String Function(bool succeeded) _page;
  final Completer<String> _code = Completer();

  final String state = base64UrlNoPad(randomBytes(24));
  final String verifier = base64UrlNoPad(randomBytes(32));

  /// What the server gets to see of [verifier] until the very end.
  String get challenge =>
      base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes);

  /// The host must be the number: Hermes refuses `localhost`.
  Uri get redirectUri => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    path: '/callback',
  );

  /// The one-time code from the browser.
  ///
  /// Throws [SignInRefused] if the user or the server said no,
  /// [TimeoutException] after [timeout], and [CancelledException].
  Future<String> code({
    Duration timeout = const Duration(minutes: 5),
    CancelToken? cancel,
  }) {
    final code = _code.future.timeout(timeout);
    return cancel == null ? code : cancel.race(code);
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('Referrer-Policy', 'no-referrer');
    try {
      final query = _queryOf(request.uri);
      final isAnswer =
          request.method == 'GET' &&
          request.uri.path == redirectUri.path &&
          constantTimeEquals(query['state'] ?? '', state);
      if (!isAnswer || _code.isCompleted) {
        // A stray request must not end the sign-in that is waiting.
        response.statusCode = isAnswer
            ? HttpStatus.gone
            : HttpStatus.badRequest;
        await response.close();
        return;
      }
      final code = query['code'];
      final succeeded = code != null && code.isNotEmpty;
      response
        ..headers.contentType = ContentType.html
        ..write(_page(succeeded));
      if (succeeded) {
        _code.complete(code);
      } else {
        // Without a listener yet this must not count as unhandled.
        _code.future.ignore();
        _code.completeError(SignInRefused(query['error'] ?? 'no code'));
      }
      await response.close();
    } on IOException {
      // The browser went away. The answer, if there was one, is kept.
    }
  }

  /// Empty if the escapes in [address] cannot be read.
  static Map<String, String> _queryOf(Uri address) {
    try {
      return address.queryParameters;
    } on ArgumentError {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  /// Frees the port and ends the wait for a code. Lets the last page reach the
  /// browser first.
  Future<void> close() {
    if (!_code.isCompleted) {
      _code.future.ignore();
      _code.completeError(const CancelledException('Closed'));
    }
    return _server.close();
  }

  static String _defaultPage(bool succeeded) =>
      '''
<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>Hermes</title></head>
<body style="font-family:system-ui;text-align:center;padding-top:20vh">
<h1>${succeeded ? 'You are signed in' : 'You are not signed in'}</h1>
<p>You can close this page and return to the app.</p>
</body></html>''';
}

/// The browser came back without a sign-in.
final class SignInRefused implements Exception {
  const SignInRefused(this.error);

  /// `access_denied` if the user declined.
  final String error;

  @override
  String toString() => 'The sign-in was refused ($error)';
}
