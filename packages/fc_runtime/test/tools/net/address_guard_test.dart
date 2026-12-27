import 'dart:io';

import 'package:fc_runtime/src/tools/net/address_guard.dart';
import 'package:test/test.dart';

void main() {
  group('addresses that are not public', () {
    for (final address in [
      '127.0.0.1', '127.8.8.8', '0.0.0.0', '10.0.0.1', '172.16.0.1', //
      '172.31.255.255', '192.168.1.1', '169.254.169.254', '100.64.0.1',
      '100.100.100.100', '192.0.0.1', '198.18.0.1', '224.0.0.1', '240.0.0.1',
      '255.255.255.255', '::1', '::', 'fe80::1', 'fc00::1', 'fd00:ec2::254',
      'ff02::1', '::ffff:127.0.0.1', '::ffff:7f00:1', '::127.0.0.1',
      '64:ff9b::a9fe:a9fe', '64:ff9b::7f00:1', '2002:7f00:1::',
      '2002:c0a8:101::', '192.0.2.1', '2001:db8::1',
    ]) {
      test(address, () {
        expect(isPublicAddress(InternetAddress(address)), isFalse);
      });
    }
  });

  group('public addresses', () {
    for (final address in [
      '1.1.1.1', '8.8.8.8', '172.15.0.1', '172.32.0.1', '100.63.255.255', //
      '100.128.0.1', '2606:4700:4700::1111', '::ffff:8.8.8.8',
      '64:ff9b::808:808',
    ]) {
      test(address, () {
        expect(isPublicAddress(InternetAddress(address)), isTrue);
      });
    }
  });

  group('refused spellings', () {
    for (final url in [
      'http://localhost/', 'http://localhost./', 'http://foo.localhost/', //
      'http://127.1/', 'http://2130706433/', 'http://0x7f000001/',
      'http://0177.0.0.1/', 'http://0/', 'http://router.local/',
      'http://nas/', 'http://db.internal/', 'ftp://example.com/',
      'file:///etc/passwd', 'http://user:pw@example.com/',
    ]) {
      test(url, () => expect(refusalOfUrl(Uri.parse(url)), isNotNull));
    }

    test('an ordinary address is fine', () {
      expect(refusalOfUrl(Uri.parse('https://example.com/a?b=c')), isNull);
    });

    test('a configured server may be in the local network', () {
      expect(
        refusalOfUrl(Uri.parse('http://nas:8080/'), isTrusted: true),
        null,
      );
      expect(
        refusalOfUrl(Uri.parse('http://2130706433/'), isTrusted: true),
        isNotNull,
      );
    });
  });
}
