import 'dart:math';

import 'package:fc_client/src/finder/pasted_text.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import '../support/api.dart';

void main() {
  final clock = ManualClock();

  String code({
    String url = 'wss://studio.example.com',
    Duration life = const Duration(minutes: 10),
  }) => SetupCode(
    addresses: [GatewayAddress.parse(url)],
    bootstrapToken: 'bootstrap-token-of-this-test',
    expiresAt: clock.now().add(life),
  ).encode();

  Lead read(String text) => readPastedText(text, clock: clock);

  /// Host, port, encryption, path and secret, for short expectations.
  List<Object?> parts(String text) {
    final lead = read(text) as AddressLead;
    return [lead.host, lead.port, lead.isEncrypted, lead.path, lead.secret];
  }

  Matcher trouble(TroubleKind kind) =>
      throwsA(isA<Trouble>().having((t) => t.kind, 'kind', kind));

  group('addresses', () {
    for (final (text, expected) in <(String, List<Object?>)>[
      ('studio', ['studio', null, null, '', null]),
      (' Studio.local ', ['studio.local', null, null, '', null]),
      ('studio:9120', ['studio', 9120, null, '', null]),
      ('localhost:9120', ['localhost', 9120, null, '', null]),
      ('192.168.1.5', ['192.168.1.5', null, null, '', null]),
      ('192.168.1.5:9120/', ['192.168.1.5', 9120, null, '', null]),
      ('fd7a:115c:a1e0::1', ['fd7a:115c:a1e0::1', null, null, '', null]),
      ('[fd7a::1]:9120', ['fd7a::1', 9120, null, '', null]),
      ('http://[::1]:9120', ['::1', 9120, false, '', null]),
      ('mac.tail1234.ts.net', ['mac.tail1234.ts.net', null, null, '', null]),
      ('https://a.b/hermes/', ['a.b', null, true, '/hermes', null]),
      ('HTTPS://A.b:443', ['a.b', null, true, '', null]),
      (
        'ws://10.0.0.2:9120/api/ws?token=abc%2F1',
        ['10.0.0.2', 9120, false, '', 'abc/1'],
      ),
      (
        'http://10.0.0.2:18789/#token=abc',
        ['10.0.0.2', 18789, false, '', 'abc'],
      ),
      (
        'http://10.0.0.2:18789/chat?session=main#/?token=abc',
        ['10.0.0.2', 18789, false, '/chat', 'abc'],
      ),
      (
        'http://localhost:5173/?gatewayUrl=wss%3A%2F%2Fgw.example.com%3A18789'
            '#token=abc',
        ['gw.example.com', 18789, true, '', 'abc'],
      ),
      (
        'openclaw://gateway?host=mac.local&port=18789&tls=1&token=abc',
        ['mac.local', 18789, true, '', 'abc'],
      ),
      (
        'openclaw://gateway/add?url=https%3A%2F%2Fgw.example.com%2Fop%2F&name=R',
        ['gw.example.com', null, true, '/op', null],
      ),
      (
        'flutterclaw://connect?url=192.168.1.5:9120&key=fcgw_abc',
        ['192.168.1.5', 9120, null, '', 'fcgw_abc'],
      ),
    ]) {
      test(text, () => expect(parts(text), expected));
    }

    test('in the middle of other text', () {
      for (final text in [
        'Open <http://192.168.1.5:9120>.',
        '[Hermes](http://192.168.1.5:9120)',
        '"http://192.168.1.5:9120",',
        '  Local:   http://localhost:9120\n  Network: http://192.168.1.5:9120\n',
        '\u200bhttp://192.168.1.5:9120\u200b',
      ]) {
        expect(parts(text), ['192.168.1.5', 9120, false, '', null]);
      }
      expect(parts('The server listens on 192.168.1.5:9120, see readme.txt'), [
        '192.168.1.5',
        9120,
        null,
        '',
        null,
      ]);
      expect(parts('Mail me@example.com or use hermes.example.com!'), [
        'hermes.example.com',
        null,
        null,
        '',
        null,
      ]);
    });

    test('with the key next to it', () {
      for (final text in [
        'URL: http://10.0.0.2:9120\nToken: s3cret-value',
        'Session token = `s3cret-value` at http://10.0.0.2:9120',
        'http://10.0.0.2:9120 password: s3cret-value',
      ]) {
        expect(parts(text), ['10.0.0.2', 9120, false, '', 's3cret-value']);
      }
      final key = 'fcgw_${'a' * 43}';
      expect(parts('10.0.0.2:9120 $key').last, key);
    });

    test('know what a link was made for', () {
      AddressLead lead(String text) => read(text) as AddressLead;
      expect(
        lead('openclaw://gateway/add?url=https://a.b&name=Work').name,
        'Work',
      );
      expect(lead('openclaw://gateway?host=a.b').kind, MachineKind.openClaw);
      expect(lead('hermes://connect?host=a.b').kind, MachineKind.hermes);
      expect(lead('flutterclaw://connect?host=a.b').kind, isNull);
    });
  });

  group('setup codes', () {
    test('as a link, alone, in a page address and in our own link', () {
      final plain = code();
      for (final text in [
        plain,
        ' $plain\n',
        'oc-pair://$plain',
        'Scan this:\noc-pair://$plain\nor type the address',
        'Setup code: $plain.',
        'https://docs.example.com/pair#$plain',
        'https://docs.example.com/pair?code=$plain',
        'flutterclaw://connect?code=$plain&name=Work',
        '{"setupCode":"$plain","gatewayUrl":"wss://studio.example.com"}',
        '${plain.substring(0, 60)}\n  ${plain.substring(60)}\nThat is all',
      ]) {
        final lead = read(text) as SetupLead;
        expect(lead.code.encode(), plain, reason: text);
      }
    });

    test('that cannot be used say why', () {
      expect(
        () => read(code(life: Duration.zero)),
        trouble(TroubleKind.codeExpired),
      );
      expect(
        () => read(code(url: 'ws://gateway.example.com')),
        trouble(TroubleKind.notEncrypted),
      );
      expect(
        () => read('https://gateway.example.com/j/abc'),
        trouble(TroubleKind.unsupported),
      );
    });

    test('a sign-in token of something else is not one', () {
      expect(
        () => read('eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl'),
        trouble(TroubleKind.notAnAddress),
      );
    });
  });

  group('is not an address', () {
    for (final text in [
      '',
      '   ',
      'hello world',
      'http://',
      'http://user:password@evil.example.com',
      'http://good.example.com@evil.example.com:9120',
      'http://a:99999',
      'http://a:0',
      '2130706433',
      'http://2130706433:9120',
      '1.2.3',
      '0x7f.1',
      'ftp://example.com',
      'javascript:alert(1)',
      'flutterclaw://callback?code=abc',
      'hermes://open/settings',
      'openclaw://gateway?host=a.b&port=70000',
      'me@example.com',
      'münchen.example.com',
      '%zz',
      'http://%zz/',
    ]) {
      test(text, () {
        expect(() => read(text), trouble(TroubleKind.notAnAddress));
      });
    }
  });

  test('a trouble never repeats the input', () {
    for (final text in [
      'secret',
      code(life: Duration.zero),
      'http://user:secret@host',
    ]) {
      try {
        read(text);
      } on Trouble catch (error) {
        expect('$error', isNot(contains('secret')));
        expect('$error', isNot(contains('eyJ')));
      }
    }
  });

  test('random and hostile text ends quickly, in a lead or a trouble', () {
    final random = Random(7);
    const pieces = [
      'http://',
      'oc-pair://',
      'eyJ',
      'openclaw://',
      '[',
      ']',
      ':',
      '/',
      '?',
      '#',
      '%',
      '%zz',
      '&',
      '=',
      'token',
      'code',
      'url',
      'host',
      '@',
      '.',
      '-',
      'a',
      '1',
      '::',
      '999999',
      '\n',
      ' ',
      '\u0000',
      '\ud800',
      '日本',
      '(',
      ')',
      'gatewayUrl=',
      'password: ',
      '\\',
      '"',
      '192.168.1.5',
    ];
    var worst = Duration.zero;
    for (var i = 0; i < 20000; i++) {
      final text = [
        for (var n = random.nextInt(14); n >= 0; n--)
          pieces[random.nextInt(pieces.length)],
      ].join();
      try {
        read(text);
      } on Trouble {
        // Fine.
      }
    }
    for (final piece in [...pieces, 'a.', 'eyJ ', 'eyJa', 'http://a ', '((']) {
      final watch = Stopwatch()..start();
      try {
        read(piece * 100000);
      } on Trouble {
        // Fine.
      }
      if (watch.elapsed > worst) worst = watch.elapsed;
    }
    printOnFailure('$worst');
    expect(worst, lessThan(const Duration(milliseconds: 500)));
  });
}
