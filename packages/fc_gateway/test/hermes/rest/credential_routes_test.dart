import 'package:test/test.dart';

import 'rest_routes.dart';

/// Keys and accounts stay on the phone, and the pages about them still open.
void main() {
  late Rest rest;

  setUp(() async => rest = await Rest.open());

  test('the lists are empty', () async {
    expect(await rest.get('/api/env'), isEmpty);
    expect(await rest.get('/api/providers/oauth'), {'providers': isEmpty});
    expect(await rest.get('/api/providers/custom-endpoints'), {
      'endpoints': isEmpty,
    });
    expect(await rest.get('/api/pairing'), {
      'pending': isEmpty,
      'approved': isEmpty,
    });
  });

  test('a key is not taken', () async {
    final reply = await rest.send(
      'PUT',
      '/api/env',
      body: {'key': 'OPENAI_API_KEY', 'value': 'not-a-key'},
    );
    expect(reply.status, 403);
  });
}
