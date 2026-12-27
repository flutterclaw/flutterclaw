import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import 'fake_hermes.dart';

/// A [FakeHermes] on a port of this machine, guarded by an access key, as a
/// server that only listens for itself is.
final class FakeSite {
  FakeSite._(this._server, this.hermes) {
    _server.listen((request) => unawaited(_serve(request)));
  }

  static Future<FakeSite> start([FakeHermes? hermes]) async => FakeSite._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    hermes ?? FakeHermes(),
  );

  static const String key = 'the-access-key';

  final HttpServer _server;
  final FakeHermes hermes;

  String get address => 'http://127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);

  Future<void> _serve(HttpRequest request) async {
    final path = request.uri.path;
    if (path == '/api/ws') {
      if (request.uri.queryParameters['token'] != key) {
        request.response.statusCode = 403;
        return request.response.close();
      }
      hermes.attach(
        IoMessageSocket(await WebSocketTransformer.upgrade(request)),
      );
      return;
    }
    final body = BytesBuilder();
    await request.forEach(body.add);
    final isOpen = path == '/api/status';
    final reply =
        !isOpen && request.headers.value('x-hermes-session-token') != key
        ? HttpReply.json({'detail': 'Unauthorized'}, status: 401)
        : await hermes.send(
            HttpCall(
              request.method,
              path,
              query: request.uri.queryParameters,
              body: body.takeBytes(),
            ),
          );
    request.response.statusCode = reply.status;
    reply.headers.forEach(request.response.headers.set);
    request.response.add(reply.body);
    await request.response.close();
  }

  /// What the server says about itself, for tests that look at it directly.
  static String statusText() =>
      jsonEncode({'version': '0.21.0', 'auth_required': false});
}
