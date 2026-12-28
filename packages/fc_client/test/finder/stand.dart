import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// What a server got to see.
typedef Seen = ({String method, Uri uri, String all});

/// A server on this computer that answers as [handler] wants, and writes down
/// everything it receives.
final class Stand {
  Stand._(this._server, this._handler) {
    _server.listen((request) async {
      final headers = StringBuffer();
      request.headers.forEach(
        (name, values) => headers.write('$name=$values;'),
      );
      final body = await utf8.decodeStream(request);
      seen.add((
        method: request.method,
        uri: request.uri,
        all: '${request.uri} $headers $body',
      ));
      await _handler(request);
    }, onError: (Object _) {});
  }

  static Future<Stand> open(
    Future<void> Function(HttpRequest request) handler, {
    SecurityContext? tls,
  }) async {
    final address = InternetAddress.loopbackIPv4;
    final server = tls == null
        ? await HttpServer.bind(address, 0)
        : await HttpServer.bindSecure(address, 0, tls);
    addTearDown(() => server.close(force: true));
    return Stand._(server, handler);
  }

  final HttpServer _server;
  final Future<void> Function(HttpRequest request) _handler;
  final List<Seen> seen = [];

  int get port => _server.port;
}

Future<void> answer(
  HttpRequest request,
  int status,
  Object body, {
  Map<String, String> headers = const {},
}) async {
  request.response.statusCode = status;
  headers.forEach(request.response.headers.set);
  if (body is! String) request.response.headers.contentType = ContentType.json;
  request.response.write(body is String ? body : jsonEncode(body));
  await request.response.close();
}

/// Hermes as it answers on its port for apps.
Future<void> Function(HttpRequest) hermes({
  bool requiresSignIn = true,
  bool hasBrowserSignIn = true,
  bool isThisApp = false,
  String path = '',
}) =>
    (request) => request.uri.path == '$path/api/status'
    ? answer(request, 200, {
        'version': '0.9.1',
        'auth_required': requiresSignIn,
        'auth_flows': [if (hasBrowserSignIn) 'native_pkce'],
        'auth_providers': [isThisApp ? 'flutterclaw' : 'basic'],
      })
    : answer(request, 404, {'detail': 'Not Found'});

/// The other service of Hermes, for programs.
Future<void> hermesApi(HttpRequest request) => request.uri.path == '/health'
    ? answer(request, 200, {'status': 'ok', 'platform': 'hermes-agent'})
    : answer(request, 401, {'error': 'Invalid API key'});

/// OpenClaw: a page for every path, and a greeting for sockets.
Future<void> openClaw(HttpRequest request) async {
  if (WebSocketTransformer.isUpgradeRequest(request)) {
    // Closed by the client, or with the server.
    // ignore: close_sinks
    final socket = await WebSocketTransformer.upgrade(request);
    socket
      ..add(
        jsonEncode({
          'type': 'event',
          'event': 'connect.challenge',
          'payload': {'nonce': 'n', 'ts': 1},
        }),
      )
      ..listen(null);
    return;
  }
  if (request.uri.path == '/health') {
    return answer(request, 200, {'ok': true, 'status': 'live'});
  }
  return answer(request, 200, '<!doctype html><title>OpenClaw</title>');
}

/// Certificates made for this run, so that no key is kept in the repository.
final class Certificates {
  Certificates._(this._directory);

  static Future<Certificates> make() async {
    final directory = await Directory.systemTemp.createTemp('fc_client_tls');
    final result = Certificates._(directory);
    await result._make('trusted', days: 2);
    await result._make('stranger', days: 2);
    return result;
  }

  final Directory _directory;

  String _path(String name) => '${_directory.path}/$name';

  Future<void> _make(String name, {required int days}) => _run([
    ...['req', '-x509', '-newkey', 'ec', '-days', '$days', '-nodes'],
    ...['-pkeyopt', 'ec_paramgen_curve:prime256v1'],
    ...['-subj', '/CN=$name.test'],
    ...['-addext', 'subjectAltName=IP:127.0.0.1,DNS:localhost'],
    ...['-keyout', _path('$name.key'), '-out', _path('$name.pem')],
  ]);

  /// One that the trusted one has signed, but that ended yesterday.
  Future<void> makeExpired() async {
    await _run([
      ...['req', '-newkey', 'ec', '-nodes', '-subj', '/CN=expired.test'],
      ...['-pkeyopt', 'ec_paramgen_curve:prime256v1'],
      ...['-keyout', _path('expired.key'), '-out', _path('expired.csr')],
    ]);
    File(_path('names')).writeAsStringSync('subjectAltName=IP:127.0.0.1');
    await _run([
      ...['x509', '-req', '-days', '-1', '-in', _path('expired.csr')],
      ...['-CA', _path('trusted.pem'), '-CAkey', _path('trusted.key')],
      ...['-extfile', _path('names'), '-set_serial', '7'],
      ...['-out', _path('expired.pem')],
    ]);
  }

  static Future<String> _run(List<String> arguments) async {
    final made = await Process.run('openssl', arguments);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    return '${made.stdout}';
  }

  SecurityContext server(String name) =>
      SecurityContext(withTrustedRoots: false)
        ..useCertificateChain(_path('$name.pem'))
        ..usePrivateKey(_path('$name.key'));

  /// From now on, for everything in this isolate.
  void trust() => SecurityContext.defaultContext.setTrustedCertificates(
    _path('trusted.pem'),
  );

  Future<String> fingerprintOf(String name) async => (await _run([
    ...['x509', '-in', _path('$name.pem'), '-noout', '-fingerprint', '-sha256'],
  ])).split('=').last.trim().replaceAll(':', '').toLowerCase();

  void delete() => _directory.deleteSync(recursive: true);
}
