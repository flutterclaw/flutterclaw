import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

void main() {
  test('accepts what people type and paste', () {
    for (final (input, base, token) in [
      ('mac.example.com', 'https://mac.example.com', null),
      ('mac.example.com:8443', 'https://mac.example.com:8443', null),
      ('192.168.1.20:9119', 'http://192.168.1.20:9119', null),
      ('100.100.1.2:9119', 'http://100.100.1.2:9119', null),
      ('studio.local:9119', 'http://studio.local:9119', null),
      ('localhost:9119', 'http://localhost:9119', null),
      (' https://h.example/hermes/ ', 'https://h.example/hermes', null),
      (
        'ws://127.0.0.1:9119/api/ws?token=abc%20d',
        'http://127.0.0.1:9119',
        'abc d',
      ),
      ('wss://h.example/x/api/ws?token=', 'https://h.example/x', null),
      ('http://[fd00::1]:9119', 'http://[fd00::1]:9119', null),
    ]) {
      final address = GatewayAddress.parse(input);
      expect('$address', base, reason: input);
      expect(address.token, token, reason: input);
    }
  });

  test('refuses what is no address', () {
    for (final input in ['', '  ', 'ftp://host', 'http://', 'http://h:x']) {
      expect(
        () => GatewayAddress.parse(input),
        throwsFormatException,
        reason: input,
      );
    }
  });

  test('its text never shows the key', () {
    final address = GatewayAddress.parse('http://h.lan/?token=secret');
    expect('$address', isNot(contains('secret')));
  });

  test('warns about open connections outside private networks', () {
    bool exposed(String input) => GatewayAddress.parse(input).isExposed;
    expect(exposed('http://example.com'), isTrue);
    expect(exposed('http://172.32.0.1'), isTrue);
    expect(exposed('http://172.31.0.1'), isFalse);
    expect(exposed('http://100.64.0.1'), isFalse);
    expect(exposed('http://[fe80::1]'), isFalse);
    expect(exposed('https://example.com'), isFalse);
    expect(exposed('http://127.example.com'), isTrue);
  });

  test('only a number is this machine', () {
    bool loopback(String input) => GatewayAddress.parse(input).isLoopback;
    expect(loopback('127.0.0.1:9119'), isTrue);
    expect(loopback('localhost'), isTrue);
    expect(loopback('http://[::1]:1'), isTrue);
    expect(loopback('127.example.com'), isFalse);
    expect(loopback('127.0.0.1.example.com'), isFalse);
    expect(GatewayAddress.parse('127.example.com').isEncrypted, isTrue);
  });

  test('keeps a path prefix in every address', () {
    final address = GatewayAddress.parse('https://h.example/hermes');
    expect(
      '${address.resolve('/api/status', {'a': 'b c'})}',
      'https://h.example/hermes/api/status?a=b+c',
    );
    expect('${address.socket()}', 'wss://h.example/hermes/api/ws');
  });
}
