import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('readers treat null, missing and mistyped values as absent', () {
    final json = <String, Object?>{
      'a': null,
      'b': 3,
      'c': '4',
      'd': 2.0,
      'e': ' ',
    };
    expect(json.str('a'), isNull);
    expect(json.str('b'), isNull);
    expect(json.integer('c'), 4);
    expect(json.integer('d'), 2);
    expect(json.text('e'), isNull);
    expect(json.list('zz'), isEmpty);
    expect(() => json.requireStr('b'), throwsA(isA<JsonShapeError>()));
  });

  test('canonicalJson is independent of key order', () {
    expect(
      canonicalJson({
        'b': [
          1,
          {'y': null, 'x': 'é'},
        ],
        'a': true,
      }),
      '{"a":true,"b":[1,{"x":"é","y":null}]}',
    );
    expect(canonicalJson({'a': 1, 'b': 2}), canonicalJson({'b': 2, 'a': 1}));
  });

  test('redactSecrets hides credentials and keeps the rest', () {
    const samples = {
      'ws://h:9120/api/ws?token=abc123&x=1':
          'ws://h:9120/api/ws?token=[redacted]&x=1',
      'Authorization: Bearer sk-ant-REDACTED': null,
      '{"api_key":"abcdef123456"}': null,
      'https://api.telegram.org/bot123456789:AAEabcdefghijklmnopqrstuvwxyz01234567/getMe':
          null,
      'login failed for fcgw_abcdef123456abcdef123456abcdef123456': null,
    };
    samples.forEach((input, expected) {
      final out = redactSecrets(input);
      if (expected != null) expect(out, expected);
      expect(out, contains('[redacted]'));
      expect(out, isNot(contains('abcdef123456')));
      expect(out, isNot(contains('api03')));
      expect(out, isNot(contains('AAEabc')));
    });
    final body = 'A1b2C3d4' * 5;
    for (final key in [
      'sk-or-v1-$body',
      'xai-$body',
      'gsk_$body',
      'hf_$body',
      'nvapi-$body',
      'pplx-$body',
      'tvly-dev-$body',
      'AIza$body',
      'AQ.$body',
      'ya29.$body',
      'AKIA${'A1B2' * 4}:$body',
      'AKIA${'A1B2' * 4}:$body:$body',
      'ABSK$body',
      'bedrock-api-key-$body',
      '${'0a1b2c3d' * 4}.$body',
      'eyJ$body.eyJ$body.$body',
    ]) {
      expect(redactSecrets('Key "$key" is wrong'), 'Key "[redacted]" is wrong');
    }
    for (final harmless in [
      'The token budget is 4000',
      'https://mcp.example.com/mcp?token=***&team=blue',
      'https://mcp.example.com/mcp?token=***',
    ]) {
      expect(redactSecrets(harmless), harmless);
    }
    for (final name in [
      ...[
        'token',
        'key',
        'secret',
        'api_key',
        'apikey',
        'api-key',
        'exaApiKey',
      ],
      ...['access_token', 'refresh_token', 'client_secret', 'password'],
      ...['bot_token', 'x-api-key', 'authorization', 'signature'],
    ]) {
      for (final rest in ['', '&profile=home', '#part']) {
        final shown = 'https://mcp.example.com/@a/b/mcp?$name=***$rest';
        expect(redactSecrets(shown), shown);
      }
      expect(
        redactSecrets('/mcp?$name=***&password=hunter2-long'),
        '/mcp?$name=***&password=[redacted]',
      );
    }
    expect(redactSecrets('api_key=***abcdef'), 'api_key=[redacted]');
    // Only the app writes three stars, and only an address goes on after them.
    for (final (text, clean) in [
      ('password=***#mysecret99', 'password=[redacted]'),
      ('password: *&Hunter2secret', 'password: [redacted]'),
      ('{"password":"*#Hunter2secret"}', '{"password":"[redacted]"}'),
      ('api_key: *&abcdef1234', 'api_key: [redacted]'),
      ('password=***&mysecret99', 'password=[redacted]'),
      ('/mcp?api_key=*&abcdef1234', '/mcp?api_key=[redacted]&abcdef1234'),
      ('password=***', 'password=***'),
    ]) {
      expect(redactSecrets(text), clean);
    }
    expect(redactSecrets('/mcp?token=***a'), '/mcp?token=[redacted]');
  });

  test('ids', () {
    expect(
      newUuid(),
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(randomToken(), hasLength(43));
    final bytes = randomBytes(33);
    expect(base64UrlDecodeLenient(base64UrlNoPad(bytes)), bytes);
    expect(hexDecode(hexEncode(bytes)), bytes);
    expect(constantTimeEquals('abc', 'abc'), isTrue);
    expect(constantTimeEquals('abc', 'abd'), isFalse);
    expect(constantTimeEquals('abc', 'abcabc'), isFalse);
    expect(constantTimeEquals('', 'a'), isFalse);
    expect(constantTimeEquals('a', ''), isFalse);
  });

  test('epoch seconds round-trip to the microsecond', () {
    final t = DateTime.utc(2026, 12, 26, 23, 34, 5, 678, 901);
    expect(dateTimeFromEpochSeconds(t.epochSeconds), t);
  });
}
