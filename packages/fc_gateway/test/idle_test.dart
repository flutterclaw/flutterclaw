import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'openclaw/openclaw_lab.dart' show Wire, identityOf;
import 'support/free_ports.dart';
import 'support/hermes_lab.dart' show Talk;
import 'support/other_address.dart';

const _hour = Duration(hours: 1);

/// Where the OpenClaw side sets the timer that its protocol demands: a client
/// that hears nothing for two intervals takes the connection for dead.
final _tick = startsWith('openclaw/wire/hub.dart');

/// What wakes the phone while clients are connected and nothing happens. A real
/// gateway with real sockets, in a time that passes when the test says so.
void main() {
  late FakeTime time;
  late ClawGateway gateway;
  late String key;
  late String host;
  late int hermesPort;
  late int openClawPort;

  setUp(() async {
    // From another machine if there is a network, because the gateway watches
    // connections of this one less closely.
    final other = await otherAddress();
    host = (other ?? InternetAddress.loopbackIPv4).address;
    time = FakeTime();
    final int apiPort;
    [hermesPort, openClawPort, apiPort] = await freePorts(3);
    await time.run(() async {
      final phone = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
        config: {
          'gateway': {
            'port': hermesPort,
            'openclaw_port': openClawPort,
            'peer_api_port': apiPort,
            'lan': other != null,
          },
        },
      );
      gateway = ClawGateway(
        runtime: phone.runtime,
        clients: ClientStore(GatewayDb.memory(), clock: time.clock),
        clock: time.clock,
        network: _Network([
          if (other != null) LocalAddress(address: other, interface: 'wlan0'),
        ]),
      );
      addTearDown(gateway.close);
      await gateway.start();
    });
    key = gateway.context.clients.createKey(label: 'Laptop').token;
  });

  /// Lets what belongs to the start and to connecting come to its end.
  Future<void> calm() async {
    await time.elapse(const Duration(minutes: 5));
    time.forget();
  }

  Future<Talk> desktop() async {
    final client = Talk(
      await IoMessageSocket.connect(
        Uri.parse('ws://$host:$hermesPort/api/ws?token=$key'),
      ),
    );
    await client.event('gateway.ready');
    return client;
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

  test('nobody is connected: nothing', () async {
    await calm();
    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
    expect(time.running, isEmpty);
  });

  test('a port that was taken is opened when it is free, and is not asked for '
      'ever', () async {
    final taken = await ServerSocket.bind('127.0.0.1', 0);
    await gateway.close();
    await time.run(() async {
      final phone = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
        config: {
          'gateway': {'port': taken.port, 'openclaw_port': openClawPort},
        },
      );
      gateway = ClawGateway(
        runtime: phone.runtime,
        clients: ClientStore(GatewayDb.memory(), clock: time.clock),
        clock: time.clock,
      );
      addTearDown(gateway.close);
      await gateway.start();
    });
    PortStatus hermes() => gateway.status.ports.firstWhere(
      (port) => port.use == GatewayPort.hermes,
    );
    expect(hermes().isListening, isFalse);
    await time.elapse(const Duration(seconds: 2));
    expect(hermes().isListening, isFalse);

    // Such as when the memory of the agent that has ended is cleaned up.
    await taken.close();
    await time.elapse(const Duration(seconds: 6));
    expect(hermes().problem, isNull);
    expect(hermes().isListening, isTrue);
    await calm();
    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
  });

  test('a Hermes client is connected: nothing', () async {
    final client = await desktop();
    final id = await client.create();
    await calm();
    final frames = client.frames.length;

    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
    expect(time.running, isEmpty);
    expect(client.frames, hasLength(frames));
    // And it still works.
    expect(await client.call('session.resume', {'session_id': id}), isNotEmpty);
    await client.hangUp();
  });

  test('OpenClaw clients are connected: one tick a minute for all of them, '
      'also for those that wait for the owner', () async {
    final first = await operator();
    final second = await operator();
    // The page of the gateway keeps its connection until the owner decides.
    final waiting = await Wire.open(
      openClawPort,
      headers: {'Origin': 'http://127.0.0.1:$openClawPort'},
    );
    final reply = await waiting.connect(
      identity: await identityOf(2),
      auth: {'token': key},
      client: {'id': 'openclaw-control-ui', 'mode': 'webchat'},
    );
    final details = (reply['error']! as JsonMap)['details']! as JsonMap;
    expect(details['waitForResolution'], isTrue);
    time.forget();
    await time.elapse(const Duration(minutes: 3));
    await time.settle();
    expect(waiting.eventsOf('tick'), hasLength(3));
    expect(
      time.wakes.where((wake) => _tick.matches(wake.origin, {})),
      hasLength(3),
    );
    await waiting.close();
    await calm();
    final heard = first.eventsOf('tick').length;

    await time.elapse(_hour);
    expect(time.wakes, hasLength(60));
    expect(time.wakes.map((wake) => wake.origin), everyElement(_tick));
    await time.settle();
    expect(first.eventsOf('tick').length - heard, 60);

    await first.close();
    await second.close();
    await time.settle(const Duration(milliseconds: 40));
    expect(time.running, isEmpty);
  });

  test('a browser that was here leaves nothing behind', () async {
    final browser = HttpClient();
    addTearDown(() => browser.close(force: true));
    final request = await browser.get(host, hermesPort, '/api/status');
    await (await request.close()).drain<void>();
    await time.elapse(const Duration(minutes: 10));
    time.forget();
    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
    expect(time.running, isEmpty);
  });
}

final class _Network implements NetworkView {
  const _Network(this._addresses);

  final List<LocalAddress> _addresses;

  @override
  Future<List<LocalAddress>> addresses() async => _addresses;
}
