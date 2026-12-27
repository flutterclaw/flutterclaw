import 'dart:convert';

import 'package:test/test.dart';

import '../../support/raw_http.dart';
import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  setUp(() async => lab = await Lab.open());

  test('the probes answer as those of the reference', () async {
    for (final path in ['/health', '/healthz']) {
      final reply = await rawHttp(lab.port, path: path);
      expect(reply.status, 200, reason: path);
      expect(reply.json, {'ok': true, 'status': 'live'});
      expect(reply.headers['cache-control'], 'no-store');
    }
    for (final path in ['/ready', '/readyz']) {
      final reply = await rawHttp(lab.port, path: path);
      expect(reply.status, 200, reason: path);
      // Asked from the phone itself, which may know more.
      expect(reply.json, containsPair('ready', true));
      expect(reply.json, containsPair('failing', <Object?>[]));
    }
    final head = await rawHttp(lab.port, method: 'HEAD', path: '/health');
    expect(head.status, 200);
    expect(head.body, isEmpty);
    final post = await rawHttp(lab.port, method: 'POST', path: '/healthz');
    expect(post.status, 405);
    expect(post.headers['allow'], 'GET, HEAD');
  });

  test('the first page says what this is, in the language asked for', () async {
    final english = await rawHttp(lab.port);
    expect(english.status, 200);
    expect(english.headers['content-type'], startsWith('text/html'));
    expect(english.body, contains('FlutterClaw'));
    expect(english.body, contains('OpenClaw'));
    final spanish = await rawHttp(
      lab.port,
      headers: {'Accept-Language': 'es-AR,es;q=0.9'},
    );
    expect(utf8.encode(spanish.body), isNotEmpty);
    expect(spanish.body, contains('cliente de OpenClaw'));
  });

  test('nothing else is served, and tools are not run over HTTP', () async {
    for (final (method, path) in const [
      ('GET', '/tools/invoke'),
      ('POST', '/tools/invoke'),
      ('GET', '/api/users'),
      ('GET', '/__openclaw__/canvas/'),
      ('GET', '/config.json'),
      ('POST', '/'),
    ]) {
      final reply = await rawHttp(lab.port, method: method, path: path);
      expect(reply.status, 404, reason: '$method $path');
    }
  });
}
