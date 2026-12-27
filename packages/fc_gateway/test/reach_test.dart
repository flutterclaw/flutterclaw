import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'openclaw/support_gwo.dart' show Wire, identityOf;
import 'support/gwh_lab.dart' show EventFrame, Talk;
import 'support/ipv6_loopback.dart';
import 'support/other_address.dart';

final class _Network implements NetworkView {
  List<LocalAddress> now = const [];

  @override
  Future<List<LocalAddress>> addresses() async => now;
}

/// Ports that nobody uses at the moment.
Future<List<int>> _freePorts(int count) async {
  final sockets = [
    for (var i = 0; i < count; i++)
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
  ];
  final ports = [for (final socket in sockets) socket.port];
  for (final socket in sockets) {
    await socket.close();
  }
  return ports;
}

const _goodbye = (1012, 'service restart');

/// Who can reach the gateway of a real runtime, and until when.
void main() {
  late TestRuntime phone;
  late ClawGateway gateway;
  late _Network network;
  late String key;
  late int hermesPort;
  late int openClawPort;

  Future<void> start([JsonMap settings = const {}]) async {
    [hermesPort, openClawPort] = await _freePorts(2);
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      config: {
        'gateway': {
          'port': hermesPort,
          'openclaw_port': openClawPort,
          ...settings,
        },
      },
    );
    network = _Network();
    gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
      network: network,
    );
    addTearDown(gateway.close);
    key = gateway.context.clients.createKey(label: 'Laptop').token;
    await gateway.start();
  }

  /// Changes the settings and waits until the gateway has followed.
  Future<void> set(JsonMap settings) async {
    final followed = gateway.changes.first;
    await phone.runtime.config.patch({'gateway': settings});
    await followed;
  }

  Future<Talk> desktop([String host = '127.0.0.1']) async {
    final client = Talk(
      await IoMessageSocket.connect(
        Uri.parse('ws://$host:$hermesPort/api/ws?token=$key'),
      ),
    );
    await client.event('gateway.ready');
    return client;
  }

  Future<(int, String)> endOf(MessageSocket socket) async {
    final end = await socket.done.timeout(const Duration(seconds: 2));
    return (end.code, end.reason);
  }

  Future<Wire> operator() async {
    final wire = await Wire.open(openClawPort);
    final reply = await wire.connect(
      identity: await identityOf(1),
      auth: {'token': key},
    );
    expect(reply['ok'], isTrue, reason: '$reply');
    return wire;
  }

  /// A client that is asked to identify itself, and has not answered yet.
  Future<IoMessageSocket> newcomer([String host = '127.0.0.1']) =>
      IoMessageSocket.connect(Uri.parse('ws://$host:$openClawPort/'));

  List<int> openPorts() => [
    for (final port in gateway.status.ports)
      if (port.isListening) port.port,
  ];

  Future<void> expectClosed(Object host, int port) =>
      expectLater(Socket.connect(host, port), throwsA(isA<SocketException>()));

  test('before the app is frozen everybody hears it, and finds the same ports '
      'afterwards', () async {
    await start();
    final app = Talk(gateway.connectApp());
    final client = await desktop();
    final id = await client.create();
    phone.model.says('Hello.');
    await client.ask(id, 'hi');
    final node = await operator();
    final stranger = await newcomer();
    // A browser keeps its connection for the next request.
    final browser = HttpClient();
    addTearDown(() => browser.close(force: true));
    Future<int> open() async {
      final request = await browser.get('127.0.0.1', hermesPort, '/api/status');
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await open(), 200);
    expect(openPorts(), [hermesPort, openClawPort]);
    expect(gateway.context.connections.all, hasLength(3));

    await gateway.suspend();
    // Nobody is left when this is over, whether they have signed in or not.
    expect(gateway.context.connections.all.single.address, isEmpty);
    expect(await endOf(client.socket), _goodbye);
    expect(await node.closed, _goodbye);
    expect(await endOf(stranger), _goodbye);
    expect(openPorts(), isEmpty);
    await expectClosed('127.0.0.1', hermesPort);
    await expectClosed('127.0.0.1', openClawPort);
    await expectLater(open(), throwsA(isA<SocketException>()));

    // The app itself is still connected, and nothing opens the ports early.
    await app.call('session.resume', {'session_id': id});
    phone.model.says('This happened meanwhile.');
    await app.ask(id, 'Go on');
    await gateway.networkChanged();
    await set({
      'allowed_hosts': ['claw.example.com'],
    });
    await gateway.suspend();
    expect(openPorts(), isEmpty);
    await expectClosed('127.0.0.1', hermesPort);

    await gateway.resumed();
    expect(openPorts(), [hermesPort, openClawPort]);
    expect(await open(), 200);
    await (await operator()).close();
    final again = await desktop();
    final seen = client.eventsOf(id).last;
    final hello = await again.call('client.hello', {
      'capabilities': {'server_requests': false},
      'watermarks': {id: seen.sequence},
      'session_epochs': {id: seen.params['replay_epoch']},
    });
    final missed = hello.objects('per_session_replay').single;
    expect(missed['snapshot_required'], isFalse);
    expect(
      [
        for (final event in missed.objects('events'))
          if (EventFrame(event) case EventFrame(
            type: 'message.complete',
            :final payload,
          ))
            payload['text'],
      ],
      ['This happened meanwhile.'],
    );

    // Coming back without having been away changes nothing.
    await gateway.resumed();
    expect(again.socket.isOpen, isTrue);
    expect(openPorts(), [hermesPort, openClawPort]);
    await again.hangUp();
  });

  test('a gateway that is turned off keeps nobody but the app', () async {
    await start();
    final app = Talk(gateway.connectApp());
    final client = await desktop();
    final stranger = await newcomer();
    await set({'enabled': false});
    expect(await endOf(client.socket), _goodbye);
    expect(await endOf(stranger), _goodbye);
    expect(gateway.status.ports, isEmpty);
    await expectClosed('127.0.0.1', hermesPort);
    expect(app.socket.isOpen, isTrue);
    expect(gateway.context.connections.all.single.address, isEmpty);
  });

  test('other machines have to go when the owner closes the network', () async {
    final other = await otherAddress();
    if (other == null) {
      markTestSkipped('This machine has only a loopback address');
      return;
    }
    await start();
    network.now = [LocalAddress(address: other, interface: 'wlan0')];
    await set({'lan': true});
    final near = await desktop();
    final nearStranger = await newcomer();
    final far = await desktop(other.address);
    final farStranger = await newcomer(other.address);
    expect(gateway.context.connections.all.map((client) => client.isLocal), [
      true,
      false,
    ]);
    await set({'lan': false});
    expect(await endOf(far.socket), _goodbye);
    expect(await endOf(farStranger), _goodbye);
    await expectClosed(other, hermesPort);
    expect(near.socket.isOpen, isTrue);
    expect(nearStranger.isOpen, isTrue);
    expect(gateway.context.connections.all.single.isLocal, isTrue);
    await near.hangUp();
    await nearStranger.close();
  });

  test('a change of the settings disturbs only those it is about', () async {
    await start();
    final client = await desktop();
    final node = await operator();
    await set({
      'allowed_hosts': ['claw.example.com'],
    });
    expect(client.socket.isOpen, isTrue);
    expect(node.isClosed, isFalse);

    final [moved] = await _freePorts(1);
    await set({'openclaw_port': moved});
    expect(await node.closed, _goodbye);
    await expectClosed('127.0.0.1', openClawPort);
    expect(openPorts(), [hermesPort, moved]);
    expect(client.socket.isOpen, isTrue);
    await client.hangUp();
  });

  test(
    'programs that prefer IPv6 find the same ports',
    () => withIpv6Loopback(() async {
      await start();
      for (final port in gateway.status.ports) {
        expect(port.addresses, ['127.0.0.1', '::1']);
        expect(port.problem, isNull);
      }
      final client = await desktop('[::1]');
      final live = gateway.context.connections.all.single;
      expect((live.address, live.isLocal), ('::1', true));
      final stranger = await newcomer('[::1]');
      expect(await stranger.messages.first, contains('connect.challenge'));

      // Being on this phone is no credential, whatever the address.
      await expectLater(
        WebSocket.connect('ws://[::1]:$hermesPort/api/ws?token=wrong'),
        throwsA(isA<WebSocketException>()),
      );
      final browser = HttpClient();
      addTearDown(() => browser.close(force: true));
      Future<int> open(String origin) async {
        final request = await browser.getUrl(
          Uri.parse('http://[::1]:$hermesPort/api/status'),
        );
        request.headers.set('origin', origin);
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await open('http://[::1]:$hermesPort'), 200);
      expect(await open('http://[::1]:1'), 403);

      await gateway.suspend();
      expect(await endOf(client.socket), _goodbye);
      expect(await endOf(stranger), _goodbye);
      await expectClosed(InternetAddress.loopbackIPv6, hermesPort);
      await gateway.resumed();
      await (await desktop('[::1]')).hangUp();
      expect(await open('http://[::1]:$hermesPort'), 200);
    }),
  );
}
