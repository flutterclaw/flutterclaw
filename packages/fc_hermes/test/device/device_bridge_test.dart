import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_gateway.dart';
import '../support/fake_shell.dart';
import '../support/json_schema.dart';
import '../support/rig.dart';

const _facts = DeviceFacts(
  osVersion: 'Alpine Linux v3.21 on Android 16',
  arch: 'arm64',
  hostname: 'phone',
  shell: 'bash',
  isShellAvailable: true,
  hardware: DeviceHardware(cpu: 'X', cores: 8, memoryGb: 12),
);

const _allFeatures = {
  'device_bridge': true,
  'device_bridge_hardware': true,
  'device_bridge_profiles': true,
  'device_bridge_connections': true,
  'device_bridge_allowlist': true,
};

DeviceBridgeSettings _settings({
  DeviceAccess others = DeviceAccess.off,
  Map<String, DeviceAccess> agents = const {'work': DeviceAccess.ask},
}) => DeviceBridgeSettings(
  deviceId: 'phone-0001',
  connectionId: 'c1',
  otherAgents: others,
  agents: agents,
);

void main() {
  late FakeShell shell;
  late List<DeviceConsentRequest> asked;
  late Future<DeviceConsent> Function(CancelToken cancel) answer;
  late DeviceBridge bridge;
  var requests = 0;

  Future<void> run(
    Future<void> Function(Rig rig) body, {
    DeviceBridgeSettings? settings,
    JsonMap features = _allFeatures,
    int maxRunning = 8,
  }) async {
    shell = FakeShell();
    asked = [];
    answer = (_) async => DeviceConsent.forThisChat;
    bridge = DeviceBridge(
      shell: shell,
      askConsent: (request, cancel) {
        asked.add(request);
        return answer(cancel);
      },
      facts: _facts,
      settings: settings ?? _settings(),
      maxRunning: maxRunning,
    );
    final server = FakeGateway()..features = features;
    await Rig.run(server: server, device: bridge, body);
    await bridge.close();
  }

  List<JsonMap> declarations(Rig rig) => [
    for (final params in rig.server.paramsOf('client.capabilities'))
      ?params.object('device'),
  ];

  /// Sends a device request; the answer comes when it is there.
  Future<JsonMap Function()> ask(Rig rig, String method, JsonMap params) async {
    final id = 'd${++requests}';
    final complete = {
      'session_id': 'a',
      'device_id': 'phone-0001',
      'profile': 'work',
      ...params,
    };
    expect(
      HermesContract.instance
          .serverRequest(method, 'params')
          .problemsOf(complete),
      isEmpty,
    );
    rig.server.ask(id, method, complete);
    await rig.time.settle();
    return () {
      final reply = rig.server.answers[id];
      if (reply == null) return const {'waiting': true};
      final result = reply.object('result');
      if (result == null) return reply.object('error')!;
      expect(
        HermesContract.instance
            .serverRequest(method, 'result')
            .problemsOf(result),
        isEmpty,
      );
      return result;
    };
  }

  Future<JsonMap> authorize(Rig rig, [JsonMap params = const {}]) async =>
      (await ask(rig, 'device.authorize', {
        'tool': 'terminal',
        'summary': 'Run a command: ls',
        'detail': 'ls',
        ...params,
      }))();

  Future<JsonMap Function()> execute(
    Rig rig,
    Object? grant, {
    String id = 'e1',
    JsonMap params = const {},
  }) => ask(rig, 'device.exec', {
    'exec_id': id,
    'grant': grant,
    'command': 'ls',
    'timeout_s': 60,
    ...params,
  });

  group('announces', () {
    test('only the agents the user allowed', () async {
      await run((rig) async {
        final device = declarations(rig).single;
        expect(device['mode'], 'always');
        expect(device['on_profiles'], ['work']);
        expect(device['connection_id'], 'c1');
        expect(device.object('hardware'), {
          'cpu': 'X',
          'cores': 8,
          'memory_gb': 12,
        });
        expect(bridge.isOffered, isTrue);
      });
    });

    test('nothing that an older server would misread', () async {
      await run(
        features: const {'device_bridge': true, 'device_bridge_profiles': true},
        (rig) async {
          // Without a list of allowed agents all of them would get access.
          expect(declarations(rig), isEmpty);
          expect(bridge.isServerTooOld, isTrue);
          bridge.update(settings: _settings(others: DeviceAccess.ask));
          await rig.time.settle();
          final device = declarations(rig).single;
          expect(device, isNot(contains('on_profiles')));
          expect(device, isNot(contains('hardware')));
          expect(device, isNot(contains('connection_id')));
          expect(bridge.isServerTooOld, isFalse);
        },
      );
    });

    test('nothing when it is off, or without the feature', () async {
      await run(
        settings: _settings(agents: const {}),
        (rig) async => expect(declarations(rig), isEmpty),
      );
      await run(features: const {}, (rig) async {
        expect(declarations(rig), isEmpty);
      });
    });

    test('itself again on each connection, and off when withdrawn', () async {
      await run((rig) async {
        await rig.reconnect();
        expect(declarations(rig), hasLength(2));
        bridge.update(facts: _facts);
        await rig.time.settle();
        expect(declarations(rig), hasLength(2), reason: 'Nothing changed');
        bridge.update(settings: _settings(agents: const {}));
        await rig.time.settle();
        expect(declarations(rig).last['mode'], 'off');
        expect(bridge.isOffered, isFalse);
      });
    });
  });

  group('consent', () {
    test('for the chat covers later commands of that chat only', () async {
      await run((rig) async {
        shell.instantOutput = 'files';
        final grant = await authorize(rig);
        expect(grant['scope'], 'session');
        expect(asked.single.detail, 'ls');
        expect((await execute(rig, grant['grant']))()['output'], 'files');
        expect((await execute(rig, grant['grant']))()['exit_code'], 0);
        for (final other in <JsonMap>[
          {'session_id': 'b'},
          {'profile': 'default'},
          {'grant': 'guess'},
        ]) {
          expect(
            (await execute(rig, grant['grant'], params: other))()['code'],
            4403,
            reason: '$other',
          );
        }
        expect(shell.scripts, hasLength(2));
      });
    });

    test('once ends with the release', () async {
      await run((rig) async {
        shell.instantOutput = '';
        answer = (_) async => DeviceConsent.once;
        final grant = await authorize(rig);
        expect(grant['scope'], 'once');
        final release = await ask(rig, 'device.release', {
          'grant': grant['grant'],
        });
        expect(release(), {'released': true});
        expect((await execute(rig, grant['grant']))()['code'], 4403);
      });
    });

    test('once does not outlive the connection', () async {
      await run((rig) async {
        answer = (_) async => DeviceConsent.once;
        await authorize(rig);
        expect(bridge.liveGrants, hasLength(1));
        await rig.reconnect();
        expect(bridge.liveGrants, isEmpty);
      });
    });

    test('whose question is put away is refused', () async {
      await run((rig) async {
        answer = (_) async => throw const CancelledException();
        final reply = await ask(rig, 'device.authorize', const {
          'tool': 'terminal',
          'summary': 'Run a command',
        });
        expect(reply(), {'denied': true});
      });
    });

    test('refused and off run nothing', () async {
      await run((rig) async {
        answer = (_) async => DeviceConsent.refused;
        expect(await authorize(rig), {'denied': true});
        expect(await authorize(rig, {'profile': 'default'}), {
          'denied': true,
          'reason': 'off',
        });
        expect(asked, hasLength(1));
        expect(bridge.liveGrants, isEmpty);
      });
    });

    test('is not asked for when always allowed', () async {
      await run(
        settings: _settings(agents: const {'work': DeviceAccess.allow}),
        (rig) async {
          expect(await authorize(rig), contains('grant'));
          expect(asked, isEmpty);
        },
      );
    });

    test('that comes after the server gave up is worth nothing', () async {
      await run((rig) async {
        final gate = Completer<DeviceConsent>();
        late CancelToken question;
        answer = (cancel) {
          question = cancel;
          return gate.future;
        };
        await authorize(rig);
        rig.server.withdraw('d$requests', 'device.authorize');
        await rig.time.settle();
        expect(question.isCancelled, isTrue);
        gate.complete(DeviceConsent.forThisChat);
        await rig.time.settle();
        expect(rig.server.answers, isEmpty);
        expect(bridge.liveGrants, isEmpty);
      });
    });

    test('that crossed with the end of the question is taken back', () async {
      await run((rig) async {
        final grant = (await authorize(rig))['grant'];
        rig.server.withdraw('d$requests', 'device.authorize');
        await rig.time.settle();
        expect(bridge.liveGrants, isEmpty);
        expect((await execute(rig, grant))()['code'], 4403);
      });
    });

    test('given while the agent is switched off counts as off', () async {
      await run((rig) async {
        final gate = Completer<DeviceConsent>();
        answer = (_) => gate.future;
        final reply = await ask(rig, 'device.authorize', {
          'tool': 'terminal',
          'summary': 's',
        });
        bridge.update(settings: _settings(agents: const {}));
        gate.complete(DeviceConsent.forThisChat);
        await rig.time.settle();
        expect(reply()['denied'], isTrue);
        expect(bridge.liveGrants, isEmpty);
      });
    });

    test('of an older server without agents is the strictest', () {
      expect(
        _settings(
          others: DeviceAccess.allow,
          agents: const {'work': DeviceAccess.ask},
        ).accessOf(null),
        DeviceAccess.ask,
      );
    });
  });

  group('a running command', () {
    test('is killed by the agent, the user and the end of access', () async {
      await run((rig) async {
        final grant = (await authorize(rig))['grant'];

        final first = await execute(rig, grant);
        expect(first(), {'waiting': true});
        expect(bridge.running.single.command, 'ls');
        final cancel = await ask(rig, 'device.cancel', {'exec_id': 'e1'});
        expect(cancel(), {'cancelled': true});
        await rig.time.elapse(const Duration(seconds: 1));
        expect(first()['exit_code'], 130);

        final second = await execute(rig, grant);
        await bridge.stopEverything();
        await rig.time.elapse(const Duration(seconds: 1));
        expect(second()['exit_code'], 130);
        expect(bridge.liveGrants, isEmpty);
        expect(shell.stopped, [null]);

        final again = (await authorize(rig))['grant'];
        final third = await execute(rig, again);
        bridge.update(settings: _settings(agents: const {}));
        await rig.time.elapse(const Duration(seconds: 1));
        expect(third()['exit_code'], 130);
        expect(shell.processes.every((process) => process.kills == 1), isTrue);
      });
    });

    test('cannot be cancelled by another chat', () async {
      await run((rig) async {
        final grant = (await authorize(rig))['grant'];
        await execute(rig, grant);
        final cancel = await ask(rig, 'device.cancel', {
          'exec_id': 'e1',
          'session_id': 'b',
        });
        expect(cancel(), {'cancelled': false});
        expect(shell.last.kills, 0);
        await bridge.stopEverything();
        await rig.time.elapse(const Duration(seconds: 1));
      });
    });

    test('is killed when the connection ends, but the grant stays', () async {
      await run((rig) async {
        final grant = (await authorize(rig))['grant'];
        await execute(rig, grant);
        await rig.reconnect();
        expect(shell.last.kills, 1);
        expect(bridge.running, isEmpty);
        shell.instantOutput = 'ok';
        expect((await execute(rig, grant))()['output'], 'ok');
      });
    });

    test('is one of a limited number, each with its own id', () async {
      await run(maxRunning: 2, (rig) async {
        final grant = (await authorize(rig))['grant'];
        await execute(rig, grant);
        expect((await execute(rig, grant))()['code'], 4403);
        await execute(rig, grant, id: 'e2');
        expect((await execute(rig, grant, id: 'e3'))()['code'], 4500);
        shell.processes.first.finish(0);
        await rig.time.settle();
        expect((await execute(rig, grant, id: 'e3'))(), {'waiting': true});
        await bridge.stopEverything();
        await rig.time.elapse(const Duration(seconds: 1));
      });
    });
  });

  test('requests for another device are refused', () async {
    await run((rig) async {
      expect(
        await authorize(rig, {'device_id': 'phone-9999'}),
        containsPair('code', 4404),
      );
      expect(asked, isEmpty);
    });
  });

  test('without a shell the agent is told so', () async {
    await run((rig) async {
      bridge.update(
        facts: const DeviceFacts(
          osVersion: 'x',
          arch: 'arm64',
          hostname: 'h',
          shell: '',
          isShellAvailable: false,
        ),
      );
      final grant = (await authorize(rig))['grant'];
      expect((await execute(rig, grant))()['code'], 4500);
    });
  });

  test('a grant ends after its lifetime', () async {
    // The clock of the bridge is moved by hand here.
    final clock = ManualClock();
    final bridge = DeviceBridge(
      shell: FakeShell()..instantOutput = '',
      askConsent: (_, _) async => DeviceConsent.forThisChat,
      facts: _facts,
      settings: _settings(),
      clock: clock,
    )..connected(HermesServerFeatures.fromJson(_allFeatures), (_) async {});
    const target = {
      'session_id': 'a',
      'device_id': 'phone-0001',
      'profile': 'work',
    };
    final grant = await bridge.handle('1', 'device.authorize', target);
    final exec = {
      ...target,
      'exec_id': 'e',
      'command': 'ls',
      'grant': grant['grant'],
    };
    expect(await bridge.handle('2', 'device.exec', exec), contains('output'));
    clock.advance(Duration(seconds: grant['expires_in_s']! as int));
    await expectLater(
      bridge.handle('3', 'device.exec', exec),
      throwsA(isA<RpcError>().having((e) => e.code, 'code', 4403)),
    );
    await bridge.close();
  });
}
