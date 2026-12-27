import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/this_phone/reach.dart';
import 'package:flutterclaw/local/this_phone.dart';

LocalAddress _address(String text, {bool isPrivate = false}) => LocalAddress(
  address: InternetAddress(text),
  interface: 'x',
  isPrivateNetwork: isPrivate,
);

void main() {
  Reach reach({
    GatewayReach mode = GatewayReach.network,
    List<LocalAddress>? networks,
  }) => Reach(
    GatewayStatus(
      reach: mode,
      networks: networks ?? [_address('192.168.1.34'), _address('100.64.0.7')],
      ports: const [
        PortStatus(use: GatewayPort.hermes, port: 9120, problem: 'taken'),
        PortStatus(
          use: GatewayPort.openClaw,
          port: 9121,
          addresses: ['127.0.0.1', '100.64.0.7', 'fe80::1'],
        ),
      ],
    ),
  );

  test('addresses are complete, and there is none that cannot work', () {
    expect(
      reach().addressFor(GatewayPort.openClaw, on: _address('100.64.0.7')),
      'http://100.64.0.7:9121',
    );
    expect(
      reach().addressFor(
        GatewayPort.openClaw,
        on: _address('fe80::1'),
        path: '/mcp',
      ),
      'http://[fe80::1]:9121/mcp',
    );
    expect(reach().addressFor(GatewayPort.apiServer), isNull);
    expect(reach(networks: []).addressFor(GatewayPort.openClaw), isNull);
    expect(reach(networks: []).isAlone, isTrue);
    // A port that somebody else has, and a network where it does not answer.
    expect(reach().addressFor(GatewayPort.hermes), isNull);
    expect(reach().addressFor(GatewayPort.openClaw), isNull);
    expect(
      reach().addressesOf(GatewayPort.openClaw).single.$2,
      contains('100'),
    );
    // An old address is not shown after the door was closed.
    expect(
      reach(mode: GatewayReach.loopback)
          .addressFor(GatewayPort.openClaw, on: _address('100.64.0.7')),
      isNull,
    );
  });

  test('another port is one the app itself does not use', () {
    final broken = reach().problems.single;
    expect(broken.use, GatewayPort.hermes);
    expect(reach().freePortFor(broken), 9122);
    expect(
      reach().freePortFor(
        const PortStatus(use: GatewayPort.hermes, port: 65535),
      ),
      9120,
    );
  });

  test('those who are connected come first, then the last ones', () {
    ClientRecord client(String id, {int? day}) => ClientRecord(
      id: id,
      kind: ClientKind.login,
      label: id,
      createdAt: DateTime(2026, 1, id.codeUnitAt(0) - 96),
      lastUsedAt: day == null ? null : DateTime(2026, 2, day),
      canApprove: true,
      canAdminister: false,
    );
    expect(
      [
        for (final sorted in sortClients(
          [
            client('a'),
            client('b'),
            client('c', day: 3),
            client('d', day: 9),
            client('e', day: 1),
          ],
          {'e'},
        ))
          sorted.id,
      ],
      ['e', 'd', 'c', 'b', 'a'],
    );
  });

  test('a name that Hermes accepts', () {
    expect(peerNameOf("Ana's iPhone"), 'anas-iphone');
    expect(peerNameOf('Pixel 9 (Pro)'), 'pixel-9-pro');
    expect(peerNameOf('アナの電話'), 'phone');
    expect(peerNameOf('_x_'), 'x');
    expect(peerNameOf('a' * 80), hasLength(64));
  });

  test('the line for the terminal', () {
    expect(
      terminalCommand('http://10.0.0.2:9120', 'fcgw_a-b_c', isWindows: false),
      "HERMES_TUI_GATEWAY_URL='ws://10.0.0.2:9120/api/ws?token=fcgw_a-b_c' "
      'hermes --tui',
    );
    expect(
      terminalCommand('http://10.0.0.2:9120', 'k', isWindows: true),
      r"$env:HERMES_TUI_GATEWAY_URL='ws://10.0.0.2:9120/api/ws?token=k'; "
      'hermes --tui',
    );
  });
}
