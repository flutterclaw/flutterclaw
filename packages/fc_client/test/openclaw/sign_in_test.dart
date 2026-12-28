import 'dart:convert';

import 'package:fc_client/src/api/fleet.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/rig.dart';

Refusal pairingRequired(String id) => Refusal(
  'NOT_PAIRED',
  'pairing required: device is not approved yet (requestId: $id)',
  details: {
    'code': 'PAIRING_REQUIRED',
    'requestId': id,
    'reason': 'not-paired',
  },
);

void main() {
  late Rig rig;

  setUp(() => rig = Rig());

  Future<SignIn> signIn(SignInWay way, {String? key}) async {
    final signIn = rig.machine.signIn(way, key: key);
    await rig.until(() => signIn.state.value is! SignInConnecting, 'sign-in');
    return signIn;
  }

  String stored() => rig.keys.entries.values.join(' ');

  test('a token signs in and is kept', () async {
    final done = await signIn(SignInWay.key, key: ' shared ');
    expect(done.state.value, isA<SignInDone>());
    expect(rig.operator.connectParams!['auth'], {'token': 'shared'});
    expect(rig.operator.connectParams!['scopes'], operatorScopes);
    expect(stored(), contains('shared'));
    await rig.until(() => rig.machine.link.value is LinkUp);
    expect(rig.outbox.events, contains('attach'));
  });

  test('a password is tried when the gateway asks for one', () async {
    rig.gateway.onConnect = (params) {
      final auth = params['auth']! as Map;
      if (auth['password'] == null) {
        throw const Refusal(
          'INVALID_REQUEST',
          'unauthorized: gateway password missing',
          details: {'code': 'AUTH_PASSWORD_MISSING'},
        );
      }
      return {'role': 'operator', 'scopes': params['scopes']};
    };
    final done = await signIn(SignInWay.key, key: 'secret');
    expect(done.state.value, isA<SignInDone>());
    expect(rig.operator.connectParams!['auth'], {'password': 'secret'});
  });

  test('a wrong token keeps nothing', () async {
    rig.gateway.onConnect = (_) => throw const Refusal(
      'INVALID_REQUEST',
      'unauthorized: gateway token mismatch',
      details: {'code': 'AUTH_TOKEN_MISMATCH'},
    );
    final failed = await signIn(SignInWay.key, key: 'wrong');
    expect(
      (failed.state.value as SignInFailed).trouble.kind,
      TroubleKind.signedOut,
    );
    await settle();
    expect(rig.keys.entries, isEmpty);
    expect(rig.machine.link.value, isA<LinkResting>());
  });

  test('waits until somebody approves this phone', () async {
    var approved = false;
    rig.gateway.onConnect = (params) {
      if (!approved) throw pairingRequired('req-7');
      return {
        'role': 'operator',
        'scopes': params['scopes'],
        'deviceToken': 'dt-1',
      };
    };
    final waiting = await signIn(SignInWay.approval);
    final state = waiting.state.value as SignInWaitsForApproval;
    expect(state.requestId, 'req-7');
    expect(state.command, 'openclaw devices approve req-7');
    expect(rig.gateway.peers.first.connectParams?['auth'], isNull);
    approved = true;
    await rig.time.advance(const Duration(seconds: 40));
    await rig.until(() => waiting.state.value is SignInDone, 'approved');
  });

  test('giving up while waiting leaves nothing behind', () async {
    rig.gateway.onConnect = (_) => throw pairingRequired('req-8');
    final waiting = await signIn(SignInWay.approval);
    waiting.cancel();
    await settle(30);
    expect(rig.keys.entries, isEmpty);
    expect(rig.time.armed, 0, reason: 'nothing left to wake the phone');
  });

  group('a setup code', () {
    final code = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'url': 'ws://127.0.0.1:18789',
          'bootstrapToken': 'boot-secret',
        }),
      ),
    );

    /// Takes the code as a gateway does: from a node without scopes, once.
    void takeCodes({bool forOperator = true}) {
      var isSpent = false;
      rig.gateway.onConnect = (params) {
        final auth = params['auth']! as Map;
        if (auth['bootstrapToken'] == null) {
          if (auth['deviceToken'] == 'dt-operator' ||
              auth['token'] == 'dt-operator') {
            return {'role': 'operator', 'scopes': params['scopes']};
          }
          throw pairingRequired('req-1');
        }
        if (isSpent ||
            params['role'] != 'node' ||
            (params['scopes']! as List).isNotEmpty ||
            (params['client']! as Map)['mode'] != 'node') {
          throw pairingRequired('req-2');
        }
        isSpent = true;
        return {
          'role': 'node',
          'scopes': <String>[],
          'deviceToken': 'dt-node',
          'deviceTokens': [
            if (forOperator)
              {
                'role': 'operator',
                'scopes': ['operator.read', 'operator.write'],
                'deviceToken': 'dt-operator',
              },
          ],
        };
      };
    }

    test('is used as a node, and then the operator signs in', () async {
      takeCodes();
      final done = await signIn(SignInWay.setupCode, key: code);

      expect(done.state.value, isA<SignInDone>());
      expect(
        [for (final p in rig.gateway.peers) p.connectParams!['role']],
        ['node', 'operator'],
      );
      expect(rig.gateway.peers.first.isOpen, isFalse);
      expect(rig.machine.link.value, isA<LinkUp>());
      expect(stored(), isNot(contains('boot-secret')));
      expect(stored(), contains('dt-operator'));
    });

    test('for a node alone is refused and leaves nothing', () async {
      takeCodes(forOperator: false);
      final failed = await signIn(SignInWay.setupCode, key: code);

      expect(
        (failed.state.value as SignInFailed).trouble.kind,
        TroubleKind.notAllowed,
      );
      await settle();
      expect(rig.keys.entries, isEmpty);
      expect(rig.gateway.peers.every((p) => !p.isOpen), isTrue);
    });

    test('given up half way leaves nothing', () async {
      takeCodes();
      late final SignIn started;
      final answer = rig.gateway.onConnect;
      rig.gateway.onConnect = (params) {
        started.cancel();
        return answer(params);
      };
      started = rig.machine.signIn(SignInWay.setupCode, key: code);
      await rig.until(() => rig.gateway.peers.isNotEmpty, 'the node');
      await settle(40);

      expect(rig.keys.entries, isEmpty);
      expect(rig.gateway.peers.every((p) => !p.isOpen), isTrue);
      expect(rig.time.armed, 0);
    });
  });

  test('an unreadable setup code is not an address', () async {
    final failed = await signIn(SignInWay.setupCode, key: 'nonsense');
    expect(
      (failed.state.value as SignInFailed).trouble.kind,
      TroubleKind.notAnAddress,
    );
    expect(rig.gateway.peers, isEmpty);
  });

  test('an unreachable gateway says so', () async {
    rig.gateway.isDown = true;
    final failed = await signIn(SignInWay.key, key: 'shared');
    expect(
      (failed.state.value as SignInFailed).trouble.kind,
      TroubleKind.unreachable,
    );
  });

  test('signing out removes every key', () async {
    await rig.signIn();
    rig.gateway.methods['device.pair.remove'] = (p, _) => <String, Object?>{};
    await rig.machine.signOut();
    expect(rig.requests('device.pair.remove'), hasLength(1));
    expect(rig.keys.entries, isEmpty);
    expect(rig.machine.link.value, isA<LinkResting>());
  });

  test('nothing connects before a sign-in', () async {
    rig.machine.wake();
    await settle(20);
    expect(rig.gateway.peers, isEmpty);
    expect(
      (rig.machine.link.value as LinkBlocked).trouble.kind,
      TroubleKind.signInNeeded,
    );
    expect(rig.time.armed, 0);
  });

  test('rest closes the connection and wake opens it again', () async {
    await rig.signIn();
    await rig.machine.rest();
    await settle(20);
    expect(rig.machine.link.value, isA<LinkResting>());
    expect(rig.gateway.peers.every((p) => !p.isOpen), isTrue);
    expect(rig.time.armed, 0, reason: 'a resting machine wakes nothing');
    rig.machine.wake();
    await rig.until(() => rig.machine.link.value is LinkUp);
  });

  test('examines the way step by step', () async {
    await rig.signIn();
    final reports = await rig.machine.examine().toList();
    expect(reports.last.isDone, isTrue);
    expect(reports.last.problem, isNull);
    expect(reports.last.steps.values, everyElement(CheckResult.ok));
    final away = rig.build(address: 'wss://gateway.example');
    addTearDown(away.close);
    away.networkChanged(isOnline: false);
    final offline = await away.examine().toList();
    expect(offline.last.problem?.kind, TroubleKind.offline);
    expect(offline.last.steps[CheckStep.network], CheckResult.failed);
    expect(offline.last.steps[CheckStep.signIn], CheckResult.skipped);
  });

  test('a gateway on this phone needs no network to be examined', () async {
    await rig.signIn();
    rig.machine.networkChanged(isOnline: false);
    final reports = await rig.machine.examine().toList();
    expect(reports.last.problem, isNull);
    expect(reports.last.steps.values, everyElement(CheckResult.ok));
  });

  test('abilities follow what was granted', () async {
    rig.gateway.methods.addAll({
      'sessions.compact': (p, _) => <String, Object?>{},
      'cron.list': (p, _) => {'jobs': <JsonMap>[]},
    });
    await rig.signIn();
    final info = rig.machine.info.value;
    expect(info.version, '2026.12.21');
    expect(info.can(Ability.compact), isTrue);
    expect(info.can(Ability.deleteChat), isTrue);
    expect(info.can(Ability.edit), isFalse);
    expect(info.can(Ability.branch), isFalse);
    expect(info.can(Ability.editRoutines), isFalse, reason: 'no cron.add');
    expect(rig.machine.routines, isNotNull);
  });
}
