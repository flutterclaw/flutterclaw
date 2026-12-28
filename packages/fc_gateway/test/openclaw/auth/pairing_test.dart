import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

const _android = {
  'id': 'openclaw-android',
  'displayName': 'My Pixel',
  'platform': 'android',
  'deviceFamily': 'Android',
  'modelIdentifier': 'Google Pixel 10',
};
const _reader = ['operator.read', 'operator.write'];

void main() {
  late Lab lab;
  late PairingDesk desk;

  setUp(() async {
    lab = await Lab.open();
    desk = lab.gateway.context.pairing;
  });

  Future<JsonMap> connect({
    int seed = 7,
    Map<String, Object?>? auth,
    Map<String, Object?> client = _android,
    List<String> scopes = _reader,
    String role = 'operator',
    Wire? wire,
  }) async => (wire ?? await lab.wire()).connect(
    identity: await identityOf(seed),
    auth: auth ?? {'token': lab.key},
    client: client,
    scopes: scopes,
    role: role,
  );

  JsonMap detailsOf(JsonMap reply) {
    final error = reply['error']! as JsonMap;
    expect(error['code'], 'NOT_PAIRED');
    return error['details']! as JsonMap;
  }

  test('an app waits for the owner and connects once he agreed', () async {
    final admin = await lab.operator();
    final wire = await lab.wire();
    final reply = await connect(wire: wire);
    final device = (await identityOf(7)).deviceId;
    final request = desk.waiting.single;
    expect(reply['error'], {
      'code': 'NOT_PAIRED',
      'message':
          'pairing required: device is not approved yet. '
          'Approve it on the phone',
      'details': {
        'code': 'PAIRING_REQUIRED',
        'reason': 'not-paired',
        'requestId': request.id,
        'remediationHint': 'Approve it on the phone',
        'deviceId': device,
        'requestedRole': 'operator',
        'requestedScopes': _reader,
      },
    });
    expect(await wire.closed, (
      1008,
      'pairing required: Approve it on the phone '
          '(requestId: ${request.id})',
    ));
    expect(request.label, 'My Pixel');
    expect(request.address, '127.0.0.1');
    final announced = await admin.event('device.pair.requested');
    expect(announced['requestId'], request.id);
    expect(announced['isRepair'], isFalse);

    // Asking again does not make a second request.
    expect(detailsOf(await connect())['requestId'], request.id);

    desk.approve(request.id, canApprove: true, canAdminister: false);
    final resolved = await admin.event('device.pair.resolved');
    expect(resolved['decision'], 'approved');
    final welcome = await connect();
    final auth = (welcome['payload']! as JsonMap)['auth']! as JsonMap;
    expect(auth['scopes'], _reader);

    // The token of the device is enough from now on, but not for more.
    final token = auth['deviceToken'];
    expect((await connect(auth: {'deviceToken': token}))['ok'], isTrue);
    final more = await connect(
      auth: {'deviceToken': token},
      scopes: ['operator.admin'],
    );
    expect(
      ((more['error']! as JsonMap)['details']! as JsonMap)['code'],
      'AUTH_SCOPE_MISMATCH',
    );
    expect(desk.waiting, isEmpty);
  });

  test('a terminal waits for the owner, a single command does not', () async {
    Future<Object?> pauses(int seed, Map<String, Object?> client) async {
      final code = lab.gateway.context.setupCodes.create();
      final reply = await connect(
        seed: seed,
        client: client,
        auth: {'bootstrapToken': code.token},
      );
      return detailsOf(reply)['pauseReconnect'];
    }

    expect(await pauses(1, const {'id': 'openclaw-tui'}), isFalse);
    expect(await pauses(2, const {'id': 'cli', 'mode': 'cli'}), isNull);
  });

  test('every kind of upgrade is asked for', () async {
    await connect();
    desk.approve(desk.waiting.single.id);

    final scopes = detailsOf(await connect(scopes: allScopes));
    expect(scopes['reason'], 'scope-upgrade');
    expect(scopes['approvedRoles'], ['operator']);
    expect(scopes['approvedScopes'], _reader);
    expect(desk.waiting.single.isRepair, isTrue);

    final role = detailsOf(
      await connect(role: 'node', scopes: const [], client: _node),
    );
    expect(role['reason'], 'role-upgrade');
    expect(role['recommendedNextStep'], 'wait_then_retry');
    expect(role['pauseReconnect'], isFalse);

    final other = detailsOf(
      await connect(
        role: 'node',
        scopes: const [],
        client: {..._node, 'platform': 'iOS 26.1.0', 'deviceFamily': 'iPhone'},
      ),
    );
    expect(other['reason'], 'metadata-upgrade');

    for (final request in desk.waiting) {
      expect(desk.deny(request.id), isTrue);
    }
    expect((await connect())['ok'], isTrue);
    // An update of Android is no reason to ask.
    expect(
      (await connect(client: {..._android, 'platform': 'Android 17'}))['ok'],
      isTrue,
    );
  });

  test('a setup code lets one phone in for both roles', () async {
    final admin = await lab.operator();
    final made = await admin.call('device.pair.setupCode', {
      'publicUrl': 'http://192.0.2.1:18789',
    });
    expect(made['gatewayUrl'], 'ws://192.0.2.1:18789');
    expect(made['access'], 'full');
    final code = lab.gateway.context.setupCodes.create();
    final used = lab.gateway.context.setupCodes.used.first;
    final wire = await lab.wire();
    final reply = await connect(
      wire: wire,
      role: 'node',
      scopes: const [],
      client: _node,
      auth: {'bootstrapToken': code.token},
    );
    expect(reply['ok'], isTrue, reason: '$reply');
    final auth = (reply['payload']! as JsonMap)['auth']! as JsonMap;
    expect(auth['method'], 'bootstrap-token');
    expect(auth['role'], 'node');
    expect(auth['scopes'], isEmpty);
    final handedOver = ((auth['deviceTokens']! as List).single as Map)
        .cast<String, Object?>();
    expect(handedOver['role'], 'operator');
    expect(handedOver['scopes'], [
      'operator.approvals',
      'operator.questions',
      'operator.read',
      'operator.talk.secrets',
      'operator.write',
    ]);
    expect((await used).codeId, code.id);
    final completed = await admin.event('device.pair.setup.completed');
    expect(completed['setupId'], code.id);
    expect(completed['access'], 'limited');

    final operator = await connect(
      auth: {'deviceToken': handedOver['deviceToken']},
      scopes: _reader,
    );
    expect(operator['ok'], isTrue, reason: '$operator');
    // One role's token does not open the other.
    expect(
      (await connect(auth: {'deviceToken': auth['deviceToken']}))['ok'],
      isFalse,
    );
    final thief = await connect(
      seed: 9,
      role: 'node',
      scopes: const [],
      client: _node,
      auth: {'bootstrapToken': code.token},
    );
    expect(
      ((thief['error']! as JsonMap)['details']! as JsonMap)['authReason'],
      'bootstrap_token_invalid',
    );
  });

  test('a setup code in another program ends up with the owner', () async {
    final code = lab.gateway.context.setupCodes.create();
    Future<JsonMap> show([int seed = 7]) => connect(
      seed: seed,
      role: 'node',
      scopes: const [],
      client: {'id': 'node-host', 'mode': 'node'},
      auth: {'bootstrapToken': code.token},
    );
    expect(detailsOf(await show())['reason'], 'not-paired');
    expect(desk.waiting.single.role, 'node');
    // It asks again until he agreed, and nobody else can with this code.
    expect(detailsOf(await show())['reason'], 'not-paired');
    expect(
      ((await show(9))['error']! as JsonMap)['message'],
      contains('setup code invalid'),
    );
    desk.approve(desk.waiting.single.id);
    expect((await show())['ok'], isTrue);
    expect(
      ((await show())['error']! as JsonMap)['message'],
      contains('setup code invalid'),
    );
  });

  test('Control UI waits on the line', () async {
    final wire = await lab.wire(
      headers: {'Origin': 'http://127.0.0.1:${lab.port}'},
    );
    final reply = await connect(
      wire: wire,
      client: {'id': 'openclaw-control-ui', 'mode': 'webchat'},
    );
    final details = detailsOf(reply);
    expect(details['waitForResolution'], isTrue);
    expect(details['tickIntervalMs'], 60000);
    desk.approve(desk.waiting.single.id);
    final resolved = await wire.event('device.pair.resolved');
    expect(resolved['decision'], 'approved');
    expect(await wire.closed, (1008, 'pairing approved'));
  });

  group('devices', () {
    test(
      'are listed for whoever may do everything, else only his own',
      () async {
        await lab.operator();
        await connect();
        Future<int> waitingFor(int seed) async {
          final wire = await lab.operator(
            seed: seed,
            scopes: ['operator.pairing'],
          );
          final list = await wire.call('device.pair.list');
          return (list['pending']! as List).length;
        }

        // The command line asks only for what a command needs.
        expect(await waitingFor(1), 1);
        expect(await waitingFor(5), 0);
      },
    );

    test('are listed, approved, renamed and removed', () async {
      final admin = await lab.operator();
      await connect();
      final before = await admin.call('device.pair.list');
      final pending = (before['pending']! as List).single as JsonMap;
      expect(pending['displayName'], 'My Pixel');
      final approved = await admin.call('device.pair.approve', {
        'requestId': pending['requestId'],
      });
      final device = approved['device']! as JsonMap;
      expect(device['deviceId'], pending['deviceId']);
      expect(device['tokens'], [
        {'role': 'operator', 'scopes': _reader, 'createdAtMs': isA<int>()},
      ]);
      expect(
        (await admin.refusal('device.pair.approve', {
          'requestId': pending['requestId'],
        }))['message'],
        'unknown requestId',
      );

      final wire = await lab.wire();
      expect((await connect(wire: wire))['ok'], isTrue);
      final id = {'deviceId': pending['deviceId']};
      await admin.call('device.pair.rename', {...id, 'label': ' Work '});
      final rows = (await admin.call('device.pair.list'))['paired']! as List;
      expect(
        rows.cast<JsonMap>().firstWhere((r) => r['deviceId'] == id['deviceId']),
        allOf(
          containsPair('displayName', 'Work'),
          containsPair('connected', true),
        ),
      );
      expect(await admin.call('device.pair.remove', id), id);
      expect((await wire.closed).$1, 4001);
      expect(
        (await admin.refusal('device.pair.remove', id))['message'],
        'unknown deviceId',
      );
    });

    test('get a new token, or lose it', () async {
      final wire = await lab.operator();
      final mine = {
        'deviceId': (await identityOf(1)).deviceId,
        'role': 'operator',
      };
      final rotated = await wire.call('device.token.rotate', mine);
      expect(rotated['tokenDelivery'], 'in-band');
      expect((await wire.closed).$1, 4001);
      final again = await lab.operator(auth: {'deviceToken': rotated['token']});
      expect(
        (await again.refusal('device.token.rotate', {
          ...mine,
          'role': 'node',
        }))['message'],
        'device token rotation denied',
      );
      final revoked = await again.call('device.token.revoke', mine);
      expect(revoked['revokedAtMs'], isA<int>());
      expect((await again.closed).$1, 4001);
      final last = await (await lab.wire()).connect(
        identity: await identityOf(1),
        auth: {'deviceToken': rotated['token']},
      );
      expect(last['ok'], isFalse);
    });

    test('somebody without rights manages only his own', () async {
      final admin = await lab.operator();
      final key = lab.newKey(canAdminister: false);
      final guest = await lab.operator(
        seed: 2,
        auth: {'token': key},
        scopes: ['operator.read', 'operator.pairing'],
      );
      expect(
        (await guest.refusal('device.pair.list'))['message'],
        'missing scope: operator.pairing',
      );
      await admin.call('device.pair.list');
    });
  });
}

const _node = {..._android, 'mode': 'node'};
