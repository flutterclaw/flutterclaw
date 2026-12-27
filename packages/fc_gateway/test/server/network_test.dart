import 'dart:io';

import 'package:fc_gateway/src/server/network.dart';
import 'package:test/test.dart';

final class _Interface implements NetworkInterface {
  _Interface(this.name, List<String> addresses)
    : addresses = [
        for (final address in addresses) _Address(InternetAddress(address)),
      ];

  @override
  final String name;
  @override
  final List<InterfaceAddress> addresses;
  @override
  int get index => 1;
}

final class _Address implements InterfaceAddress {
  _Address(this._inner);
  final InternetAddress _inner;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Function.apply(_read(invocation.memberName), const []);

  Function _read(Symbol name) => switch (name) {
    #address => () => _inner.address,
    #type => () => _inner.type,
    #isLoopback => () => _inner.isLoopback,
    #isLinkLocal => () => _inner.isLinkLocal,
    #rawAddress => () => _inner.rawAddress,
    _ => throw UnsupportedError('$name'),
  };
}

void main() {
  test('never offers the network of the mobile operator', () {
    final found = SystemNetworks.pick([
      _Interface('lo', ['127.0.0.1']),
      _Interface('rmnet_data0', ['10.20.30.40', '2001:db8::1']),
      _Interface('v4-rmnet_data1', ['192.0.0.4']),
      _Interface('ccmni1', ['100.80.1.2']),
      _Interface('pdp_ip0', ['10.1.2.3']),
      _Interface('r_rmnet_data0', ['10.20.30.41']),
      _Interface('ccemni0', ['10.20.30.42']),
      _Interface('cc2mni0', ['10.20.30.43']),
      _Interface('sipa_eth0', ['10.20.30.44']),
      _Interface('tun0', ['100.101.102.103']),
      _Interface('dummy0', ['169.254.3.4']),
      _Interface('ap0', ['192.168.43.1']),
      _Interface('wlan0', ['192.168.1.40', 'fe80::1', '2001:db8::2']),
    ]);
    expect(found.map((a) => '$a ${a.isPrivateNetwork}'), [
      '192.168.1.40 (wlan0) false',
      '100.101.102.103 (tun0) true',
      '192.168.43.1 (ap0) false',
    ]);
  });

  test('writes mapped addresses as IPv4 and drops the zone', () {
    expect(plainAddress(InternetAddress('::ffff:192.168.1.7')), '192.168.1.7');
    expect(plainAddress(InternetAddress('192.168.1.7')), '192.168.1.7');
    expect(plainAddress(InternetAddress('::1')), '::1');
    expect(isLoopbackAddress(InternetAddress('::ffff:127.0.0.1')), isTrue);
    expect(isLoopbackAddress(InternetAddress('192.168.1.7')), isFalse);
  });
}
