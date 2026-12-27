import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// A request a test server received.
final class SeenRequest {
  const SeenRequest(this.method, this.uri, this.headers, this.body);

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String body;
}

/// A web server on this machine that answers by path.
final class TestServer {
  TestServer._(this._server) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<TestServer> start({String address = '127.0.0.1'}) async {
    final server = TestServer._(await HttpServer.bind(address, 0));
    addTearDown(() => server._server.close(force: true));
    return server;
  }

  final HttpServer _server;
  final Map<String, FutureOr<void> Function(HttpRequest request, String body)>
  routes = {};
  final List<SeenRequest> requests = [];

  int get port => _server.port;

  /// A URL of this server under a host name the test resolver knows.
  Uri url(String path, {String host = 'site.test'}) =>
      Uri.parse('http://$host:$port$path');

  /// Answers [path] with a text.
  void text(
    String path,
    String body, {
    String type = 'text/html; charset=utf-8',
    int status = 200,
    Map<String, String> headers = const {},
  }) => bytes(
    path,
    utf8.encode(body),
    type: type,
    status: status,
    headers: headers,
  );

  void bytes(
    String path,
    List<int> body, {
    required String type,
    int status = 200,
    Map<String, String> headers = const {},
  }) => routes[path] = (request, _) {
    request.response
      ..statusCode = status
      ..headers.set('content-type', type);
    headers.forEach(request.response.headers.set);
    request.response.add(body);
  };

  void redirect(String path, String to, {int status = 302}) =>
      text(path, '', status: status, headers: {'location': to});

  Future<void> _answer(HttpRequest request) async {
    try {
      final body = await utf8.decoder.bind(request).join();
      final headers = <String, String>{};
      request.headers.forEach(
        (name, values) => headers[name] = values.join(', '),
      );
      requests.add(SeenRequest(request.method, request.uri, headers, body));
      final route = routes[request.uri.path];
      if (route == null) {
        request.response.statusCode = 404;
      } else {
        await route(request, body);
      }
      await request.response.close();
    } on Exception {
      // The client went away, which some tests do on purpose.
    }
  }
}

/// Matches a text that contains all of [parts].
Matcher mentions(List<String> parts) => allOf(parts.map(contains).toList());
