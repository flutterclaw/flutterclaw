import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:test/test.dart';

void main() {
  group('HostRule', () {
    final rule = HostRule(extra: ['Phone.Example.com']);

    test('lets in addresses and names no stranger can point at us', () {
      for (final host in [
        '127.0.0.1:9120',
        '192.168.1.40',
        '[::1]:9120',
        '[fd00::1]',
        'localhost:18789',
        'pixel:9120',
        'pixel.local:9120',
        'pixel.tail1234.ts.net',
        // Names that the routers of a home give.
        'pixel.fritz.box:9120',
        'pixel.lan',
        'pixel.home',
        'pixel.home.arpa',
        'phone.example.com:443',
      ]) {
        expect(rule.allows(host), isTrue, reason: host);
      }
    });

    test('refuses the name of a web site, and nonsense', () {
      for (final host in [
        null,
        '',
        'evil.example',
        'evil.example:9120',
        'phone.example.com.evil.example',
        'ts.net.evil.example',
        'fritz.box.evil.example',
        'lan.example',
        'user@192.168.1.40',
        '192.168.1.40/path',
        '192.168.1.40.evil.example',
        'a b',
      ]) {
        expect(rule.allows(host), isFalse, reason: '$host');
      }
    });
  });

  group('OriginRule', () {
    final rule = OriginRule(extra: ['https://claw.example:8443/']);
    bool allows(String? origin, {String host = '192.168.1.40:9120'}) =>
        rule.allows(origin, host: host);

    test('lets in programs, our own pages and configured ones', () {
      expect(allows(null), isTrue);
      expect(allows('null'), isTrue);
      expect(allows('file://'), isTrue);
      expect(allows('app://hermes'), isTrue);
      expect(allows('http://192.168.1.40:9120'), isTrue);
      expect(allows('https://claw.example:8443'), isTrue);
      expect(allows('https://pixel.ts.net', host: 'pixel.ts.net'), isTrue);
    });

    test('refuses other web pages', () {
      expect(allows('http://evil.example'), isFalse);
      expect(allows('http://192.168.1.40'), isFalse);
      expect(allows('http://192.168.1.40:9121'), isFalse);
      expect(allows('http://192.168.1.41:9120'), isFalse);
      expect(allows('https://claw.example'), isFalse);
      expect(allows('http://claw.example:8443'), isFalse);
      expect(allows('not an origin'), isFalse);
    });
  });

  group('AttemptLimiter', () {
    test('waits longer and longer, and forgives after a while', () {
      final clock = ManualClock();
      final limiter = AttemptLimiter(clock, free: 2);
      Duration fail([String address = 'a']) => limiter.failed(address);
      expect(fail(), Duration.zero);
      expect(fail(), Duration.zero);
      expect(fail(), const Duration(milliseconds: 250));
      expect(fail(), const Duration(milliseconds: 500));
      expect(fail('b'), Duration.zero);
      for (var i = 0; i < 50; i++) {
        fail();
      }
      expect(fail(), const Duration(seconds: 3));
      clock.advance(const Duration(seconds: 61));
      expect(fail(), Duration.zero);
    });

    test('a success clears the record', () {
      final limiter = AttemptLimiter(ManualClock(), free: 0);
      expect(limiter.failed('a'), isNot(Duration.zero));
      limiter.succeeded('a');
      expect(limiter.failed('a'), const Duration(milliseconds: 250));
    });

    test('remembers a limited number of addresses', () {
      final limiter = AttemptLimiter(ManualClock(), free: 0);
      limiter.failed('first');
      for (var i = 0; i < 300; i++) {
        limiter.failed('$i');
      }
      expect(limiter.failed('first'), const Duration(milliseconds: 250));
      expect(limiter.failed('299'), const Duration(milliseconds: 500));
    });
  });
}
