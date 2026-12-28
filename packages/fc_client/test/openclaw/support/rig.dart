import 'dart:async';

import 'package:fc_client/src/api/fleet.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/openclaw/openclaw_core.dart';
import 'package:fc_client/src/openclaw/openclaw_machine.dart';
import 'package:fc_client/src/ports/loans.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../../support/viewer.dart' show describeSide;
import 'fake_gateway.dart';
import 'fake_ports.dart';
import 'fake_time.dart';

const operatorScopes = [
  'operator.admin',
  'operator.read',
  'operator.write',
  'operator.approvals',
  'operator.questions',
];

/// A machine, the gateway it talks to and everything around it.
final class Rig {
  Rig({this.scopes = operatorScopes, Loans? loans}) {
    time = FakeTime();
    gateway = FakeGateway(time.clock);
    outbox = FakeOutbox(time.clock);
    gateway.onConnect = (params) => {
      'role': params['role'],
      'scopes': params['role'] == 'node' ? <String>[] : scopes,
      'method': 'token',
      'deviceToken': 'dt-${params['role']}',
    };
    _install();
    addTearDown(() => expect(gateway.schemaProblems, isEmpty));
    machine = build(loans: loans);
    addTearDown(() => machine.close());
  }

  final List<String> scopes;
  late final FakeTime time;
  late final FakeGateway gateway;
  late final FakeOutbox outbox;
  late final OpenClawMachine machine;
  final FakeKeys keys = FakeKeys();
  final FakeMemory memory = FakeMemory();
  int busyChanges = 0;

  /// Transcripts by session key.
  final Map<String, List<JsonMap>> transcripts = {};
  final Map<String, JsonMap> sessions = {};
  JsonMap? inFlight;

  OpenClawMachine build({
    Loans? loans,
    Outbox? outbox,
    ClientMemory? memory,
    String address = 'ws://127.0.0.1:18789',
  }) => OpenClawMachine(
    MachineRecord(
      id: 'm1',
      kind: MachineKind.openClaw,
      address: address,
      addedAt: time.clock.now(),
    ),
    MachineContext(
      keys: keys,
      memory: memory ?? this.memory,
      outbox: outbox ?? this.outbox,
      deviceName: 'Test phone',
      appVersion: '2.0.0',
      isAndroid: true,
      loans: loans,
      busyChanged: () => busyChanges++,
    ),
    setup: OpenClawSetup(
      connector: gateway.connect,
      clock: time.clock,
      timers: time.timer,
    ),
  );

  void _install() {
    Object? ok(JsonMap params, FakePeer peer) => <String, Object?>{};
    gateway.methods.addAll({
      'sessions.subscribe': ok,
      'sessions.messages.subscribe': ok,
      'sessions.messages.unsubscribe': ok,
      'sessions.list': (p, _) => {
        'sessions': [...sessions.values],
        'hasMore': false,
      },
      'sessions.describe': (p, _) => {'session': sessions[p['key']]},
      'sessions.create': (p, _) => {'key': p['key']},
      'sessions.patch': (p, _) => {'ok': true},
      'sessions.delete': (p, _) => {'deleted': true},
      'chat.history': (p, _) => {
        'sessionKey': p['sessionKey'],
        'sessionId': 'session-1',
        'messages': transcripts[p['sessionKey']] ?? <JsonMap>[],
        'hasMore': false,
        'inFlightRun': ?inFlight,
      },
      'chat.send': (p, _) => {
        'runId': p['idempotencyKey'],
        'status': 'started',
      },
      'chat.abort': (p, _) => {'aborted': true},
      'agents.list': (p, _) => {
        'defaultId': 'main',
        'agents': [
          {
            'id': 'main',
            'name': 'Claw',
            'model': {'primary': 'mock/mock-1'},
          },
        ],
      },
      'exec.approval.list': (p, _) => <Object?>[],
      'plugin.approval.list': (p, _) => <Object?>[],
      'question.list': (p, _) => {'questions': <Object?>[]},
      'exec.approval.resolve': ok,
    });
  }

  /// Lets everything run until [condition] holds.
  Future<void> until(bool Function() condition, [String what = '']) async {
    for (var i = 0; i < 400; i++) {
      if (condition()) return;
      await settle(1);
    }
    fail('Nothing happened: $what');
  }

  /// Signs in with the shared token and waits until the connection is up.
  Future<void> signIn() async {
    final signIn = machine.signIn(SignInWay.key, key: 'shared');
    await until(() => signIn.state.value is! SignInConnecting, 'sign-in');
    expect(signIn.state.value, isA<SignInDone>());
    await until(() => machine.link.value is LinkUp);
    await settle();
  }

  /// The connection of the operator.
  FakePeer get operator => gateway.peers.lastWhere(
    (p) => p.connectParams?['role'] == 'operator' && p.isOpen,
  );

  List<JsonMap> requests(String method) => [
    for (final peer in gateway.peers) ...peer.paramsOf(method),
  ];

  /// Sends a recorded or made-up event.
  Future<void> event(String name, Object? payload) async {
    operator.broadcast(name, payload);
    await settle(3);
  }
}

/// The items of a timeline in a form that shows all that a screen would.
List<String> shown(Timeline timeline) => [
  for (final item in timeline.items) describeItem(item),
];

String describeItem(TimelineItem item) => switch (item) {
  UserMessage() =>
    '${item.id} "${item.text}" ${item.send.runtimeType}'
        '${item.wasSteering ? ' steering' : ''}',
  AgentReply() =>
    '${item.id} "${item.text}" ${item.isLive ? 'live' : item.end.name}',
  Work() =>
    '${item.id} ${item.isRunning ? 'running' : 'over'}'
        '${item.waitsFor == null ? '' : ' waits:${item.waitsFor!.reason.name}'}'
        ' [${item.entries.map(describeEntry).join('; ')}]',
  AskItem() => '${item.id} ${item.state.runtimeType}',
  ChatFailure() => '${item.id} ${item.kind.name}',
  ChatNotice() => '${item.id} ${item.kind.name}',
  TodoList() => item.id,
  SideItem(:final ask, :final state) => '$ask > ${describeSide(state)}',
};

String describeEntry(WorkEntry entry) => switch (entry) {
  ToolStep() =>
    '${entry.id} ${entry.tool} ${entry.state.name}'
        '${entry.output == null ? '' : ' =${entry.output}'}',
  Thought() => '${entry.id} "${entry.live?.text ?? entry.text}"',
  Interim() => '${entry.id} "${entry.text}"',
  Helper() => entry.id,
};
