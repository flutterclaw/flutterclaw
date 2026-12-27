/// The whole fleet with the real machines, against the real gateway over
/// sockets on this computer. Only the model is scripted.
library;

import 'dart:io';

import 'package:fc_client/src/finder/address_finder.dart';
import 'package:fc_client/src/fleet/client_paths.dart';
import 'package:fc_client/src/fleet/local_fleet.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/openclaw/openclaw_machine.dart';
import 'package:fc_gateway/fc_gateway.dart' hide SetupCode;
import 'package:fc_openclaw/fc_openclaw.dart' show GatewayAddress, SetupCode;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../fleet/fakes.dart';
import '../hermes/support/rig.dart' show until;
import '../support/api.dart';

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  late TestRuntime server;
  late ClawGateway gateway;
  late Directory directory;
  late FakeKeyStore keys;
  late LocalFleet fleet;

  void open() {
    fleet = LocalFleet(
      paths: ClientPaths(directory: directory.path),
      factories: {
        MachineKind.hermes: HermesMachine.remote,
        MachineKind.openClaw: openClawMachine,
      },
      keyStore: keys,
      deviceName: 'Test phone',
      appVersion: '2.0.0',
      isAndroid: true,
      finder: AddressFinder(
        userAgent: 'FlutterClaw/test',
        knownPorts: const [],
      ),
    )..isForeground = true;
  }

  setUp(() async {
    server = await TestRuntime.open(
      tearDown: addTearDown,
      config: {
        // The runtime does not take 0 for "any".
        'gateway': {
          'port': await _freePort(),
          'openclaw_port': await _freePort(),
        },
      },
    );
    gateway = ClawGateway(
      runtime: server.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    await gateway.start();
    directory = Directory.systemTemp.createTempSync('fc_client_e2e');
    keys = FakeKeyStore();
    open();
  });
  tearDown(() async {
    await fleet.close();
    await gateway.close();
    directory.deleteSync(recursive: true);
  });

  int port(GatewayPort use) =>
      gateway.status.ports.firstWhere((port) => port.use == use).port;

  Future<Machine> join(FoundMachine found) async {
    final signIn = fleet.signIn(found, found.ways.first);
    // The owner of the gateway accepts this phone.
    final desk = gateway.context.pairing;
    final news = desk.news.listen((news) {
      if (news is PairingRequested) desk.approve(news.request.id);
    });
    addTearDown(news.cancel);
    await until(
      () =>
          signIn.state.value is SignInDone ||
          signIn.state.value is SignInFailed,
    );
    final state = signIn.state.value;
    if (state is SignInFailed) fail('${state.trouble}');
    final machine = (state as SignInDone).machine;
    await until(() => machine.link.value is LinkUp);
    return machine;
  }

  Future<void> talk(Machine machine) async {
    await until(() => machine.agents.all.value.isNotEmpty);
    server.model.says('Four.');
    final chat = machine.newChat(machine.agents.all.value.first.id);
    chat.send(const ChatMessage(text: 'Two and two?'), mode: SendMode.now);
    final feed = fleet.chats(const ChatFilter());
    await until(
      () =>
          feed.state.value.chats.any((row) => row.ref.machineId == machine.id),
    );
    await until(() => chat.details.value.ref?.isUnborn == false);
    final rows = feed.state.value.chats;
    expect(rows.map((row) => row.ref).toSet(), hasLength(rows.length));
    feed.close();
    chat.close();
  }

  test('by address and key, over the protocol of Hermes', () async {
    final key = gateway.context.clients.createKey(label: 'Phone').token;
    final machine = await join(
      await fleet.identify('http://127.0.0.1:${port(GatewayPort.hermes)} $key'),
    );
    expect(machine.kind, MachineKind.hermes);
    await fleet.close();
    open();
    final again = fleet.find(machine.id)!;
    await until(() => again.link.value is LinkUp);

    await fleet.remove(machine.id);
    expect(fleet.machines.value, isEmpty);
    expect(keys.entries, isEmpty);
  });

  test('by key, over the protocol of OpenClaw', () async {
    // This gateway speaks both protocols at both ports, and is then taken for
    // Hermes, so the answer of the finder is given here.
    final machine = await join(
      FoundMachine(
        kind: MachineKind.openClaw,
        address: 'ws://127.0.0.1:${port(GatewayPort.openClaw)}',
        name: 'phone',
        ways: const [SignInWay.key],
        secret: gateway.context.clients.createKey(label: 'Phone').token,
      ),
    );
    await talk(machine);

    await fleet.close();
    open();
    final again = fleet.find(machine.id)!;
    await until(() => again.link.value is LinkUp);
    await fleet.remove(machine.id);
    expect(fleet.machines.value, isEmpty);
    expect(keys.entries, isEmpty);
  });

  test('by setup code, over the protocol of OpenClaw', () async {
    final code = SetupCode(
      addresses: [
        GatewayAddress.parse('ws://127.0.0.1:${port(GatewayPort.openClaw)}'),
      ],
      bootstrapToken: gateway.context.setupCodes.create().token,
    );
    final machine = await join(await fleet.identify(code.toQrPayload()));
    expect(machine.kind, MachineKind.openClaw);
    await talk(machine);
  });

  test('a wrong key leaves nothing behind', () async {
    final found = await fleet.identify(
      'http://127.0.0.1:${port(GatewayPort.hermes)}',
    );
    final signIn = fleet.signIn(found, SignInWay.key, key: 'fcgw_wrong');
    await until(() => signIn.state.value is SignInFailed);
    await until(() => keys.entries.isEmpty);
    expect(fleet.machines.value, isEmpty);
  });
}
