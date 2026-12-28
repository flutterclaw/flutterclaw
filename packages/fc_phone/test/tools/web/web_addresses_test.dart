import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/web/web_addresses.dart';
import 'package:test/test.dart';

void main() {
  final names = <String, List<String>>{
    'good.test': ['93.184.216.34'],
    'home.test': ['192.168.1.1'],
    'mixed.test': ['10.0.0.1', '93.184.216.34'],
    'meta.test': ['169.254.169.254'],
    'six.test': ['::ffff:127.0.0.1'],
    'nas': ['192.168.1.5'],
  };
  var lookups = 0;
  var allowed = <String>{};
  late ManualClock clock;
  late WebAddresses addresses;

  setUp(() {
    lookups = 0;
    allowed = {};
    clock = ManualClock();
    addresses = WebAddresses(
      allowedHosts: () => allowed,
      clock: clock,
      lookup: (host) async {
        lookups++;
        final found = names[host];
        if (found == null) throw const SocketException('unknown');
        return [for (final text in found) InternetAddress(text)];
      },
    );
  });

  Future<bool> allows(String text) => addresses.allows(Uri.parse(text));

  test('allows public servers, also for web sockets', () async {
    expect(await allows('https://good.test/a?b'), isTrue);
    expect(await allows('http://good.test:8080/'), isTrue);
    expect(await allows('wss://good.test/live'), isTrue);
    expect(await allows('https://93.184.216.34/'), isTrue);
  });

  test(
    'refuses names and numbers that lead to the phone or its network',
    () async {
      for (final text in [
        'https://home.test/',
        'https://meta.test/',
        'https://six.test/',
        'https://nas/',
        'http://localhost/',
        'http://a.localhost/',
        'ws://127.0.0.1:18789/',
        'http://127.1/',
        'http://2130706433/',
        'http://0x7f000001/',
        'http://0177.0.0.1/',
        'http://0.0.0.0/',
        'http://[::]/',
        'http://[::1]/',
        'http://[fe80::1]/',
        'http://[fd00::1]/',
        'http://[::ffff:10.0.0.1]/',
        'http://[64:ff9b::7f00:1]/',
        'http://100.100.100.200/',
        'http://printer.local/',
        'http://unknown.test/',
      ]) {
        expect(await allows(text), isFalse, reason: text);
      }
    },
  );

  test('refuses what is not the web', () async {
    for (final text in [
      'file:///data/x',
      'content://sms',
      'intent://x#Intent;end',
      'javascript:1',
      'about:config',
      'chrome://version',
      'ftp://good.test/',
      'filesystem:https://good.test/x',
    ]) {
      expect(await allows(text), isFalse, reason: text);
    }
  });

  test('allows what a page makes itself', () async {
    for (final text in [
      'about:blank',
      'about:srcdoc',
      'data:image/png;base64,AA',
      'blob:https://good.test/1',
    ]) {
      expect(await allows(text), isTrue, reason: text);
    }
    expect(lookups, 0);
  });

  test('connects only to the public one of several addresses', () async {
    final found = await addresses.resolve('mixed.test', 443);
    expect([for (final it in found) it.address], ['93.184.216.34']);
  });

  test('allows a host the user allowed, at once and only as given', () async {
    expect(await allows('http://nas:5000/'), isFalse);
    allowed = {'nas:5000'};
    expect(await allows('http://nas:5000/'), isTrue);
    expect(await allows('http://nas/'), isFalse);
    allowed = {'nas'};
    expect(await allows('http://NAS/'), isTrue);
    allowed = WebAddresses.hostsOf(['nas:80', '[fd00:0::1]:5000']);
    expect(await allows('http://nas/'), isTrue);
    expect(await allows('http://nas:5000/'), isFalse);
    expect(await allows('http://[fd00::1]:5000/'), isTrue);
    expect(await allows('http://[fd00::1]/'), isFalse);
    allowed = {};
    expect(await allows('http://nas:5000/'), isFalse);
  });

  test('says where the user can allow it, unless nobody can', () async {
    Future<String?> refusal(String text) =>
        addresses.refusalOf(Uri.parse(text));
    expect(await refusal('http://192.168.1.4/'), contains('settings'));
    expect(await refusal('http://nas:5000/'), contains('settings'));
    expect(
      await refusal('http://169.254.169.254/'),
      isNot(contains('settings')),
    );
  });

  test('reads the hosts of the setting however people write them', () {
    expect(
      WebAddresses.hostsOf([
        ' NAS.local ',
        'http://192.168.1.20:8080/films?x=1',
        'https://printer.local/',
        'fd00::1',
        '[FD00:0:0::2]:81',
        'router:80',
        '',
        '://',
        7,
      ]),
      {
        'nas.local',
        '192.168.1.20:8080',
        'printer.local',
        'fd00::1',
        '[fd00::2]:81',
        'router:80',
      },
    );
    expect(WebAddresses.hostsOf(null), isEmpty);
    expect(WebAddresses.hostsOf('nas'), isEmpty);
  });

  test('never allows a metadata server', () async {
    allowed = {'169.254.169.254', 'meta.test'};
    expect(await allows('http://169.254.169.254/'), isFalse);
    expect(await allows('http://meta.test/'), isFalse);
  });

  test('looks a name up once for the parts of a page', () async {
    for (var i = 0; i < 5; i++) {
      await allows('https://good.test/$i');
    }
    expect(lookups, 1);
    clock.advance(const Duration(minutes: 1));
    await allows('https://good.test/');
    expect(lookups, 2);
  });
}
