/// A card from the tool that writes it to the client that shows it: the tools
/// of the phone, the runtime, the gateway on a socket, and both kinds of
/// machine. Only the model and the phone below the tools are fakes.
library;

import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart' hide SetupCode;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/testing.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Keys implements KeyStore {
  final Map<String, String> _entries = {};

  @override
  Future<String?> read(String name) async => _entries[name];

  @override
  Future<void> write(String name, String value) async => _entries[name] = value;

  @override
  Future<void> delete(String name) async => _entries.remove(name);
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _until(bool Function() condition, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 15)) fail('Never: $what');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  late FakePhone phone;
  late TestRuntime server;
  late ClawGateway gateway;
  late LocalFleet fleet;

  setUp(() async {
    final clock = ManualClock(DateTime.utc(2027, 1, 4, 9));
    final zone = RuleZone.centralEurope();
    phone = FakePhone(time: clock);
    final tools = PhoneTools(
      phone,
      tools: deviceTools(),
      clock: clock,
      zone: zone,
      agentName: (id) => 'Ada',
    );
    phone.calendars.add('Dentist', zone.instant(2027, 1, 5, 10), id: 'e1');
    server = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: tools.tools, shell: FakeShell()),
      config: {
        // The runtime does not take 0 for "any".
        'gateway': {
          'port': await _freePort(),
          'openclaw_port': await _freePort(),
          'peer_api_port': await _freePort(),
        },
        'approvals': {
          'tools': {
            for (final tool in const [
              'calendar', 'compose', 'write_file', 'terminal', //
            ])
              tool: 'ask',
          },
        },
      },
    );
    server.host.tools
      ..describer = tools.describe
      ..handler = tools.run;
    gateway = ClawGateway(
      runtime: server.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    await gateway.start();
    final directory = Directory.systemTemp.createTempSync('cards_');
    fleet = LocalFleet(
      paths: ClientPaths(directory: directory.path),
      factories: {
        MachineKind.hermes: HermesMachine.remote,
        MachineKind.openClaw: openClawMachine,
      },
      keyStore: _Keys(),
      deviceName: 'Test phone',
      appVersion: '2.0.0',
      isAndroid: true,
    )..isForeground = true;
    addTearDown(() async {
      await fleet.close();
      await gateway.close();
      await tools.close();
      phone.dispose();
      directory.deleteSync(recursive: true);
    });
  });

  Future<Machine> join(MachineKind kind, GatewayPort use) async {
    final port = gateway.status.ports.firstWhere((p) => p.use == use).port;
    final desk = gateway.context.pairing;
    final news = desk.news.listen((news) {
      if (news is PairingRequested) desk.approve(news.request.id);
    });
    addTearDown(news.cancel);
    final scheme = kind == MachineKind.hermes ? 'http' : 'ws';
    final key = gateway.context.clients.createKey(
      label: 'Test phone',
      canApprove: true,
      canAdminister: true,
    );
    final signIn = fleet.signIn(
      FoundMachine(
        kind: kind,
        address: '$scheme://127.0.0.1:$port',
        name: 'phone',
        ways: const [SignInWay.key],
        secret: key.token,
      ),
      SignInWay.key,
    );
    await _until(
      () =>
          signIn.state.value is SignInDone ||
          signIn.state.value is SignInFailed,
      'signed in',
    );
    final machine = (signIn.state.value as SignInDone).machine;
    await _until(
      () => machine.link.value is LinkUp && machine.agents.all.value.isNotEmpty,
      'connected',
    );
    return machine;
  }

  /// The card for one call of [tool], which is then refused.
  Future<ApprovalAsk> asked(
    Machine machine,
    String tool,
    JsonMap arguments,
  ) async {
    server.model
      ..calls(tool, arguments)
      ..says('Fine.');
    final turn = await server.submit('Do it');
    await _until(() => machine.asks.value.isNotEmpty, 'a card for $tool');
    final ask = machine.asks.value.single as ApprovalAsk;
    await machine.decide(ask, ApprovalChoice.deny);
    await server.endOf(turn);
    await _until(() => machine.asks.value.isEmpty, 'the card is gone');
    return ask;
  }

  test('Hermes: every fact arrives in its field', () async {
    final machine = await join(MachineKind.hermes, GatewayPort.hermes);

    final event = await asked(machine, 'calendar', {
      'action': 'delete',
      'id': 'e1',
      'title': 'Old spam',
    });
    expect(event.subject, ApprovalSubject.phone);
    expect((event.toolName, event.toolAction), ('calendar', 'delete'));
    expect(event.action, startsWith('Delete an event from your calendar'));
    expect(event.content, startsWith('“Dentist”\nTue 5 Jan 2027, 10:00'));
    expect(event.canBeUndone, isFalse);
    expect(event.alwaysCovers, isNull);
    expect(event.choices, isNot(contains(ApprovalChoice.always)));

    final message = await asked(machine, 'compose', {
      'action': 'text',
      'to': ['+49 30 1234567'],
      'body': 'See you at eight',
    });
    expect(message.subject, ApprovalSubject.message);
    expect(message.recipients.single, startsWith('+49 30 1234567'));
    expect(message.content, 'See you at eight');

    final page = await asked(machine, 'open', {
      'action': 'url',
      'target': 'https://example.org/menu',
    });
    expect(page.action, contains('https://example.org/menu'));
    expect(page.site, 'example.org');
    expect(page.choices, contains(ApprovalChoice.always));
    expect(page.alwaysCovers, 'opening pages of example.org');
    expect(page.reason, isNull);

    final folder = server.runtime.agents.all.single.workspace;
    File('$folder/notes.md').writeAsStringSync('milk\neggs\n');
    final change = await asked(machine, 'write_file', {
      'path': 'notes.md',
      'content': 'milk\nbread\n',
    });
    expect(change.subject, ApprovalSubject.file);
    expect(change.path, 'notes.md');
    expect(change.diff, allOf(contains('-eggs'), contains('+bread')));

    final command = await asked(machine, 'terminal', {
      'command': 'git push origin main',
    });
    expect(command.subject, ApprovalSubject.command);
    expect(command.action, contains('git push origin main'));
    expect(command.runsOn, 'sandbox');
  });

  test('OpenClaw: the text says all of it', () async {
    final machine = await join(MachineKind.openClaw, GatewayPort.openClaw);

    final event = await asked(machine, 'calendar', {
      'action': 'delete',
      'id': 'e1',
      'title': 'Old spam',
    });
    expect(event.toolName, 'calendar');
    expect(event.action, contains('“Dentist”'));
    expect(event.choices, isNot(contains(ApprovalChoice.always)));

    final message = await asked(machine, 'compose', {
      'action': 'text',
      'to': ['+49 30 1234567'],
      'body': 'See you at eight',
    });
    expect(message.action, contains('To: +49 30 1234567'));
    expect(message.action, contains('See you at eight'));

    final page = await asked(machine, 'open', {
      'action': 'url',
      'target': 'https://example.org/menu',
    });
    expect(page.action, contains('https://example.org/menu'));
    expect(
      page.reason,
      endsWith('“Always” also allows: opening pages of example.org'),
    );

    final command = await asked(machine, 'terminal', {
      'command': 'git push origin main',
    });
    expect(command.runsOn, 'sandbox');
  });
}
