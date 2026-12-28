import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

/// Scrolls to a client on the page of connections and opens its guide.
Future<void> openGuide(WidgetTester tester, String title) async {
  // The name may also be that of somebody who has access.
  final row = find.text(title).last;
  await tester.scrollUntilVisible(
    find.text(shownWords.phoneProgram),
    400,
    scrollable: find.byType(Scrollable).last,
  );
  await reveal(tester, row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

GatewayStatus statusWith(
  TestApp app, {
  List<PortStatus>? ports,
  List<LocalAddress>? networks,
  GatewayReach reach = GatewayReach.network,
}) {
  final old = app.thisPhone.connections.status.value;
  return GatewayStatus(
    reach: reach,
    ports: ports ?? old.ports,
    networks: networks ?? old.networks,
  );
}

/// Something else has the port for Hermes.
void blockPort(TestApp app) {
  app.thisPhone.connections.status.value = statusWith(
    app,
    ports: const [
      PortStatus(
        use: GatewayPort.hermes,
        port: 9120,
        problem: 'Port 9120 is already in use',
      ),
      PortStatus(
        use: GatewayPort.openClaw,
        port: 18789,
        addresses: ['192.168.1.34'],
      ),
    ],
  );
}

/// Other agents may already write to those of this phone.
void openPeerPort(TestApp app) {
  app.thisPhone.settings['gateway.peer_api'] = true;
  final connections = app.thisPhone.connections;
  connections.status.value = statusWith(
    app,
    ports: [
      ...connections.status.value.ports,
      const PortStatus(
        use: GatewayPort.apiServer,
        port: 8642,
        addresses: ['192.168.1.34'],
      ),
    ],
  );
}

/// Every port answers in Wi-Fi and in a VPN.
void joinVpn(TestApp app) =>
    app.thisPhone.connections.status.value = statusWith(
      app,
      networks: [wifi, vpn],
      ports: [
        for (final port in app.thisPhone.connections.status.value.ports)
          PortStatus(
            use: port.use,
            port: port.port,
            addresses: [...port.addresses, vpn.address.address],
          ),
      ],
    );

/// Another device that lends its camera.
const helper = NodeSummary(
  nodeId: 'tab-1',
  name: 'Ana’s tablet',
  platform: 'android',
  isConnected: true,
  commands: ['camera.snap'],
  sensitive: {'camera.snap': true, 'camera.clip': false},
);

/// Brings [what] to the middle, where no bar covers it.
Future<void> reveal(WidgetTester tester, Finder what) async {
  final element = tester.element(what);
  if (Scrollable.maybeOf(element) == null) return;
  await Scrollable.ensureVisible(element, alignment: 0.5);
}

/// At home, and in a VPN at the same time.
final wifi = LocalAddress(
  address: InternetAddress('192.168.1.34'),
  interface: 'wlan0',
);
final vpn = LocalAddress(
  address: InternetAddress('100.101.7.12'),
  interface: 'tailscale0',
  isPrivateNetwork: true,
);

/// Taps [what], wherever it is on the page, and waits for the end of it.

Future<void> tapOn(WidgetTester tester, Finder what) async {
  await reveal(tester, what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}
