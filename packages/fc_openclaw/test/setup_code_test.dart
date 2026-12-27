import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

void main() {
  final clock = ManualClock(DateTime.utc(2027));

  String encode(Object json) => base64UrlNoPad(utf8.encode(jsonEncode(json)));

  SetupCode parse(String input) => SetupCode.parse(input, clock: clock);

  Matcher fails(SetupCodeProblem problem) => throwsA(
    isA<SetupCodeException>().having((e) => e.problem, 'problem', problem),
  );

  final valid = {
    'url': 'ws://192.168.1.5:18789',
    'bootstrapToken': 'tok',
    'expiresAtMs': clock.now().millisecondsSinceEpoch + 600000,
  };

  group('SetupCode.parse reads', () {
    test('a bare code, a QR payload and a URL', () {
      final code = encode(valid);
      for (final input in [
        code,
        ' ${code.substring(0, 20)}\n${code.substring(20)} ',
        '$code==',
        'oc-pair://$code',
        'OC-PAIR://$code',
        'https://gw.example/pair?code=$code',
        'https://gw.example/pair#$code',
        'openclaw://setup/$code',
      ]) {
        final setup = parse(input);
        expect(setup.addresses.single.toString(), 'ws://192.168.1.5:18789');
        expect(setup.bootstrapToken, 'tok');
        expect(setup.expiresAt, clock.now().add(const Duration(minutes: 10)));
      }
    });

    test('several addresses, without duplicates', () {
      final setup = parse(
        encode({
          ...valid,
          'urls': ['wss://gw.example', 'ws://192.168.1.5:18789', 'nonsense'],
        }),
      );
      expect(setup.addresses.map((a) => '$a'), [
        'ws://192.168.1.5:18789',
        'wss://gw.example',
      ]);
    });

    test('what it wrote', () {
      final setup = SetupCode(
        addresses: [
          GatewayAddress.parse('wss://gw.example/claw'),
          GatewayAddress.parse('ws://10.0.0.2:18789'),
        ],
        bootstrapToken: 'tok',
        expiresAt: clock.now().add(const Duration(minutes: 1)),
        tlsFingerprint: 'ab' * 32,
      );
      expect(setup.encode(), isNot(contains('=')));
      final again = parse(setup.toQrPayload());
      expect(again.addresses, setup.addresses);
      expect(again.expiresAt, setup.expiresAt);
      expect(again.tlsFingerprint, setup.tlsFingerprint);
      expect('$again', isNot(contains('tok,')));
    });
  });

  group('SetupCode.parse refuses', () {
    test('everything that is not a setup code', () {
      for (final input in [
        '',
        'hello world',
        'oc-pair://',
        'https://gw.example/',
        encode([1]),
        encode({'url': 'ws://10.0.0.1'}),
        encode({'bootstrapToken': 't'}),
        encode({...valid, 'url': 'ftp://10.0.0.1'}),
        encode({...valid, 'url': 'ws://user:pw@10.0.0.1'}),
        encode({...valid, 'expiresAtMs': 'soon'}),
        encode({...valid, 'expiresAtMs': -1}),
        encode({...valid, 'urls': 'ws://10.0.0.1'}),
        encode({...valid, 'tlsFingerprint': 'ab'}),
      ]) {
        expect(
          () => parse(input),
          fails(SetupCodeProblem.malformed),
          reason: input,
        );
      }
    });

    test('an expired one, unless asked not to', () {
      final code = encode({
        ...valid,
        'expiresAtMs': clock.now().millisecondsSinceEpoch,
      });
      expect(() => parse(code), fails(SetupCodeProblem.expired));
      expect(
        SetupCode.parse(code, clock: clock, allowExpired: true).bootstrapToken,
        'tok',
      );
    });

    test('a join link for servers', () {
      expect(
        () => parse('https://gw.example/j/abcdefghijklmnopqrstuv'),
        fails(SetupCodeProblem.serverLink),
      );
    });

    test('clear text over a public network', () {
      expect(
        () => parse(encode({...valid, 'url': 'ws://gw.example'})),
        fails(SetupCodeProblem.unsafeAddress),
      );
    });
  });

  group('GatewayAddress', () {
    test('completes what a person types', () {
      for (final (input, expected) in [
        ('192.168.1.5', 'ws://192.168.1.5:18789'),
        ('localhost:9', 'ws://localhost:9'),
        ('studio.local', 'ws://studio.local:18789'),
        ('gw.example', 'wss://gw.example'),
        ('gw.example:8443', 'wss://gw.example:8443'),
        ('https://gw.example:443/claw/', 'wss://gw.example/claw'),
        ('http://10.0.0.1:80', 'ws://10.0.0.1'),
        ('wss://GW.example/?token=x#y', 'wss://gw.example'),
        ('[fe80::1]:18789', 'ws://[fe80::1]:18789'),
      ]) {
        expect('${GatewayAddress.parse(input)}', expected, reason: input);
      }
      for (final input in ['', 'ftp://x', 'wss://', 'wss://a:b@c']) {
        expect(GatewayAddress.tryParse(input), isNull, reason: input);
      }
    });

    test('knows where clear text is acceptable', () {
      for (final host in [
        'localhost',
        '127.8.8.8',
        '10.0.2.2',
        '10.1.2.3',
        '172.16.0.1',
        '172.31.0.1',
        '192.168.0.1',
        '169.254.1.1',
        'my-mac.local',
        'My-Mac.local.',
        '::1',
        '[fe80::1%25en0]',
        'fd00::1',
        '::ffff:192.168.0.1',
        'nas',
        'my_server',
        'nas.lan',
        'nas.home.arpa',
        'laptop.tail1a2b.ts.net',
        'Laptop.tail1a2b.ts.net.',
        '100.64.0.1',
        '100.127.255.255',
        'fd7a:115c:a1e0::1',
        '::ffff:100.64.0.1',
      ]) {
        expect(GatewayAddress.allowsCleartext(host), isTrue, reason: host);
      }
      for (final host in [
        '',
        'gw.example',
        '8.8.8.8',
        '172.32.0.1',
        '100.63.255.255',
        '100.128.0.1',
        '100.64.0.1.example',
        'ts.net',
        'evil-ts.net',
        'tail1a2b.ts.net.example',
        '134744072',
        '0x08080808',
        '::ffff:8.8.8.8',
        'nas nas',
        '192.168.0.1.evil.example',
        '.local',
        '-x.local',
        '2001:db8::1',
      ]) {
        expect(GatewayAddress.allowsCleartext(host), isFalse, reason: host);
      }
    });
  });

  group('GatewayTarget', () {
    GatewayTarget targetOf(List<String> addresses) =>
        GatewayTarget.fromSetupCode(
          SetupCode(
            addresses: addresses.map(GatewayAddress.parse),
            bootstrapToken: 'tok',
          ),
        );

    test('leaves out unsafe addresses if there are others', () {
      final target = targetOf(['ws://gw.example', 'wss://gw.example']);
      expect('${target.addresses.single}', 'wss://gw.example');
      expect(target.id, 'wss://gw.example');
    });

    test('keeps an unsafe address that is alone, to be reported', () {
      expect(targetOf(['ws://gw.example']).addresses, hasLength(1));
    });

    test('needs an address', () {
      expect(() => GatewayTarget(addresses: const []), throwsArgumentError);
    });
  });

  test('normalizes certificate fingerprints', () {
    expect(normalizeTlsFingerprint('SHA256:${'AB' * 32}'), 'ab' * 32);
    expect(normalizeTlsFingerprint(List.filled(32, 'AB').join(':')), 'ab' * 32);
    expect(normalizeTlsFingerprint('ab' * 31), isNull);
  });
}
