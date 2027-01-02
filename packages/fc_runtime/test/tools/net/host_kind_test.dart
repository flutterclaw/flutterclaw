import 'package:fc_runtime/src/tools/net/host_kind.dart';
import 'package:test/test.dart';

void main() {
  void all(HostKind kind, HostPlace place, List<String> hosts) {
    for (final host in hosts) {
      test('"$host"', () => expect(kindOfHost(host, place: place), kind));
    }
  }

  group('at home, whoever says it', () {
    all(HostKind.home, HostPlace.unsure, [
      '192.168.1.1', '10.0.0.1', '172.16.0.1', '172.31.255.255', //
      '169.254.7.7', '100.64.0.1', '100.127.255.254', '0xc0.0xa8.1.1',
      '0300.0250.1.1', '010.0.0.1', '192.168.001.001', 'fe80::1',
      'fe80::1%wlan0', 'fd12:3456::1', '::ffff:192.168.1.1', '::ffff:c0a8:101',
      '64:ff9b::c0a8:101',
    ]);
  });

  group('at home where a host belongs', () {
    all(HostKind.home, HostPlace.likely, [
      'printer.local', 'PRINTER.LOCAL.', 'nas.home.arpa', 'pi.lan', //
      'db.internal', 'nas.home', 'nas.localdomain', 'nas.fritz.box',
      'fritz.box', 'phone.tail1234.ts.net', '１９２.１６８.１.１', '192。168。1。1',
    ]);
  });

  group('at home where nothing else can stand', () {
    all(HostKind.home, HostPlace.certain, [
      'nas', 'homeassistant', '3232235777', '0xc0a80101', '030052000401', //
      '192.168.257', '10.1', '192.11010305', '٠.١',
    ]);
  });

  group('this phone', () {
    all(HostKind.thisPhone, HostPlace.certain, [
      'localhost', 'LOCALHOST.', 'app.localhost', 'localhost.localdomain', //
      'ip6-localhost', '127.0.0.1', '127.1', '2130706433', '0x7f000001', '0',
      '0.0.0.0', '8080', '::1', '::', '::ffff:127.0.0.1',
    ]);
  });

  group('the server with the credentials of a cloud machine', () {
    all(HostKind.metadata, HostPlace.certain, [
      '169.254.169.254', '2852039166', '0xa9fea9fe', '169.254.43518', //
      '::ffff:169.254.169.254', 'fd00:ec2::254', 'metadata.google.internal',
    ]);
  });

  group('neither', () {
    all(HostKind.public, HostPlace.certain, [
      '',
      '.',
      '1.1.1.1',
      '8.8.8.8',
      '134744072',
      '172.32.0.1',
      '100.128.0.1', //
      '2606:4700:4700::1111', 'example.com', 'local.example.com',
      '1.1.168.192.in-addr.arpa', '-v', '99999999999999999999', '1.2.3.4.5',
      '300.1.1.1',
    ]);
  });

  group('perhaps something else', () {
    all(HostKind.public, HostPlace.unsure, [
      'nas', '10.1', '3232235777', 'settings.local', 'notes.home', //
    ]);
    all(HostKind.public, HostPlace.likely, ['nas', '10.1', '3232235777']);
  });

  test('an address leads home when its host does', () {
    bool isHome(String url) => isAtHome(Uri.parse(url));
    for (final url in [
      'http://localhost:11434/v1',
      'http://192.168.1.4:1234',
      'http://[fd12:3456::1]:8080',
      'http://nas:11434/v1',
      'http://pc.local',
      'http://nas.fritz.box:11434/v1',
      'http://nas.home',
      'http://nas.localdomain/v1',
      'https://pc.tail1234.ts.net',
      'http://100.101.102.103:11434/v1',
    ]) {
      expect(isHome(url), isTrue, reason: url);
    }
    for (final url in [
      'http://8.8.8.8:8000/v1',
      'http://134744072',
      'https://example.com',
      'http://home.example.com',
      'http://fritz.box.example.com',
      'http://notfritz.box',
      '',
    ]) {
      expect(isHome(url), isFalse, reason: url);
    }
  });

  test('an unusual spelling is shown with its meaning', () {
    expect(shownHost('3232235777'), '3232235777 (192.168.1.1)');
    expect(shownHost('0xc0.0xa8.1.1'), '0xc0.0xa8.1.1 (192.168.1.1)');
    expect(shownHost('192.168.1.1'), '192.168.1.1');
    expect(shownHost('nas'), 'nas');
  });
}
