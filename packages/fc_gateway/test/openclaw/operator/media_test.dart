import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../../support/raw_http.dart';
import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late String source;

  setUp(() async {
    lab = await Lab.open();
    final wire = await lab.operator();
    await wire.call('chat.send', {
      'sessionKey': 'main',
      'message': 'look',
      'idempotencyKey': 'r1',
      'attachments': [
        {'type': 'image', 'fileName': 'dot.png', 'content': _dot},
      ],
    });
    await wire.event('chat', (p) => p['state'] == 'final');
    final history = await wire.call('chat.history', {'sessionKey': 'main'});
    final row = (history['messages']! as List<Object?>).first! as JsonMap;
    final meta = row['__openclaw']! as JsonMap;
    final file = (meta['media']! as List<Object?>).single! as JsonMap;
    source = file['url']! as String;
  });

  Future<RawReply> load({
    String? token,
    String key = 'agent:default:main',
    String? name,
    Map<String, String> headers = const {},
  }) => rawHttp(
    lab.port,
    path: Uri(
      path: '/__openclaw__/assistant-media',
      queryParameters: {'source': name ?? source, 'sessionKey': key},
    ).toString(),
    headers: {if (token != null) 'Authorization': 'Bearer $token', ...headers},
  );

  test('an app loads the picture of a message', () async {
    final reply = await load(token: lab.key);
    expect(reply.status, 200);
    expect(reply.headers['content-type'], 'image/png');
    expect(reply.headers['content-security-policy'], contains('sandbox'));
    final again = await load(
      token: lab.key,
      headers: {'If-None-Match': reply.headers['etag']!},
    );
    expect(again.status, 304);
  });

  test('with the token of its device, if that may read', () async {
    Future<String> tokenOf(int seed, String role) async {
      final other = await lab.wire();
      final hello = await other.connect(
        identity: await identityOf(seed),
        role: role,
        scopes: role == 'node' ? const [] : allScopes,
        auth: {'token': lab.key},
      );
      final payload = hello['payload']! as JsonMap;
      return (payload['auth']! as JsonMap)['deviceToken']! as String;
    }

    final token = await tokenOf(5, 'operator');
    expect((await load(token: token)).status, 200);
    expect((await load()).status, 401);
    expect((await load(token: 'wrong')).status, 401);
    final nodeToken = await tokenOf(6, 'node');
    expect((await load(token: nodeToken)).status, 401);
  });

  test('only from the conversation it belongs to', () async {
    expect((await load(token: lab.key, key: 'agent:default:x')).status, 404);
    expect(
      (await load(token: lab.key, name: 'media://inbound/none')).status,
      404,
    );
    expect((await load(token: lab.key, name: '/etc/passwd')).status, 404);
  });
}

const String _dot =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8A'
    'AAAASUVORK5CYII=';
