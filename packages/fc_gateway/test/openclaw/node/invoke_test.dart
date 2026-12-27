import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/node/broker.dart';
import 'package:fc_gateway/src/openclaw/node/encode.dart';
import 'package:fc_gateway/src/openclaw/node/invoker.dart';
import 'package:fc_gateway/src/openclaw/wire/errors.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'gwn_nodes.dart';

Matcher refused(String code, String message, [Object? details]) => throwsA(
  isA<OpenClawError>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.message, 'message', message)
      .having((e) => e.details, 'details', details ?? anything),
);

void main() {
  late TestRuntime phone;
  late Nodes nodes;
  late NodeInvoker invoker;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    nodes = Nodes(phone.runtime.storage);
    invoker = NodeInvoker(nodes.registry, nodes.clock);
    addTearDown(nodes.registry.close);
  });

  Future<InvokeResult> invoke(
    String command, {
    String nodeId = 'pixel',
    Object? params,
    Duration? timeout,
    String key = 'k1',
    bool fromAgent = false,
  }) => invoker.invoke(
    InvokeRequest(
      nodeId: nodeId,
      command: command,
      params: params,
      timeout: timeout,
      idempotencyKey: key,
      callerId: 'test',
      isFromAgent: fromAgent,
    ),
  );

  FakeLink android({bool approve = true}) {
    final link = nodes.join('pixel', androidConnect);
    if (approve) {
      nodes.registry.approve(
        nodes.registry.store.find('pixel')!.pending!.requestId,
      );
    }
    return link;
  }

  test('a command is sent and answered as the reference does it', () async {
    final link = android()..answer = (_, _) => const NodeReply.ok('{"a":1}');

    final result = await invoke('device.info', params: {'x': true});

    expect(link.requests.single, {
      'id': isA<String>(),
      'nodeId': 'pixel',
      'command': 'device.info',
      'paramsJSON': '{"x":true}',
      'timeoutMs': 30000,
      'idempotencyKey': 'k1',
    });
    expect(result.toJson(), {
      'ok': true,
      'nodeId': 'pixel',
      'command': 'device.info',
      'payload': {'a': 1},
      'payloadJSON': '{"a":1}',
    });
  });

  test('a command before the approval is refused', () async {
    android(approve: false);

    await expectLater(
      invoke('device.info'),
      refused(
        'INVALID_REQUEST',
        "node command not allowed: the node's declared command surface is "
            'pending approval; run `openclaw nodes pending`, then `openclaw '
            'nodes approve <requestId>`',
        {'reason': 'node did not declare commands', 'command': 'device.info'},
      ),
    );
  });

  test('a command the platform may not run is refused', () async {
    android();

    await expectLater(
      invoke('canvas.present'),
      refused(
        'INVALID_REQUEST',
        'node command not allowed: "canvas.present" is not in the allowlist '
            'for platform "android"',
      ),
    );
    await expectLater(
      invoke('system.execApprovals.get'),
      refused(
        'INVALID_REQUEST',
        'node.invoke does not allow system.execApprovals.*; use '
            'exec.approvals.node.*',
      ),
    );
  });

  test('a node that is away or unknown', () async {
    final link = android();
    nodes.registry.disconnected(link.connId);

    await expectLater(
      invoke('device.info'),
      refused('UNAVAILABLE', 'node not connected', {
        'code': 'NOT_CONNECTED',
        'nodeError': {'code': 'NOT_CONNECTED', 'message': 'node not connected'},
        'nodeCommandDispatched': false,
      }),
    );
    await expectLater(
      invoke('device.info', nodeId: 'nobody', key: 'k2'),
      refused(
        'UNAVAILABLE',
        'node pairing changed while invocation was active',
        {'code': 'PAIRING_CHANGED'},
      ),
    );
  });

  test('silence, a lost socket and a late answer', () async {
    final link = android();

    await expectLater(
      invoke('device.info', timeout: const Duration(milliseconds: 20)),
      refused('UNAVAILABLE', 'TIMEOUT: node invoke timed out'),
    );
    final late = link.requests.single['id']! as String;
    expect(
      nodes.registry.broker.complete(
        link.connId,
        late,
        const NodeReply.ok(null),
      ),
      isFalse,
    );

    final open = invoke('device.info', key: 'k2');
    final failed = expectLater(
      open,
      refused('UNAVAILABLE', 'DISCONNECTED: node disconnected (device.info)'),
    );
    nodes.registry.disconnected(link.connId);
    await failed;
    expect(nodes.registry.broker.openCount, 0);
  });

  test('the same key asks the node once', () async {
    final link = android()..answer = (_, _) => const NodeReply.ok('1');

    final both = await Future.wait([
      invoke('device.info'),
      invoke('device.info'),
    ]);
    final third = await invoke('device.info');

    expect(link.requests, hasLength(1));
    expect(both.first, same(third));

    await invoke('device.info', params: {'other': 1});
    expect(link.requests, hasLength(2));
  });

  test('a failed command can be tried again with the same key', () async {
    final link = android()
      ..answer = (_, _) =>
          const NodeReply.failed(NodeFailure('BROKEN', 'broken'));

    await expectLater(
      invoke('device.info'),
      refused('UNAVAILABLE', 'BROKEN: broken', {
        'nodeError': {'code': 'BROKEN', 'message': 'broken'},
        'nodeCommandDispatched': true,
      }),
    );
    link.answer = (_, _) => const NodeReply.ok(null);
    final result = await invoke('device.info');

    expect(result.payloadJson, isNull);
    expect(result.toJson(), isNot(contains('payload')));
  });

  test('a node that is still starting is asked again', () async {
    var attempts = 0;
    android().answer = (_, _) => ++attempts < 3
        ? const NodeReply.failed(NodeFailure('NODE_NOT_READY', 'starting'))
        : const NodeReply.ok('true');

    expect((await invoke('device.info')).payload, isTrue);
    expect(attempts, 3);
  });

  group('an iPhone in the background', () {
    const background = NodeReply.failed(
      NodeFailure(
        'NODE_BACKGROUND_UNAVAILABLE',
        'NODE_BACKGROUND_UNAVAILABLE: camera/screen/talk commands require '
            'foreground',
      ),
    );

    FakeLink iphone() =>
        nodes.join('iphone', iphoneConnect, isPairedWithoutAsking: true)
          ..answer = (_, _) => background;

    test('queues what it can do later', () async {
      iphone();

      final matcher = throwsA(
        isA<OpenClawError>()
            .having((e) => e.code, 'code', 'UNAVAILABLE')
            .having(
              (e) => e.message,
              'message',
              'node command queued until iOS returns to foreground',
            )
            .having((e) => e.retryable, 'retryable', isTrue)
            .having(
              (e) => e.details!['code'],
              'code',
              'QUEUED_UNTIL_FOREGROUND',
            ),
      );
      await expectLater(invoke('talk.ptt.start', nodeId: 'iphone'), matcher);
      await expectLater(invoke('talk.ptt.start', nodeId: 'iphone'), matcher);

      expect(nodes.registry.queue.of('iphone'), hasLength(1));
    });

    test('keeps nothing for the agent, nor for the camera', () async {
      final link = iphone();

      await expectLater(
        invoke('talk.ptt.start', nodeId: 'iphone', fromAgent: true),
        refused(
          'UNAVAILABLE',
          'NODE_BACKGROUND_UNAVAILABLE: NODE_BACKGROUND_UNAVAILABLE: '
              'camera/screen/talk commands require foreground',
        ),
      );
      // The reference runs the camera through a plugin, with its own shape.
      await expectLater(
        invoke('location.get', nodeId: 'iphone', key: 'k2'),
        refused(
          'INVALID_REQUEST',
          'NODE_BACKGROUND_UNAVAILABLE: camera/screen/talk commands require '
              'foreground',
        ),
      );
      expect(link.requests, hasLength(2));
      expect(nodes.registry.queue.of('iphone'), isEmpty);
    });
  });

  test('a missing permission says what to grant', () async {
    android().answer = (_, _) => const NodeReply.failed(
      NodeFailure(
        'PERMISSION_MISSING',
        'PERMISSION_MISSING: Location access is off',
        details: {
          'capabilities': ['location'],
          'state': 'denied',
        },
      ),
    );

    await expectLater(
      invoke('location.get'),
      refused(
        'INVALID_REQUEST',
        'PERMISSION_MISSING: Location required on node Lab Pixel (pixel) '
            '(denied). Grant access in the OpenClaw Mac app: Settings → This '
            'Mac → Permissions. Do not retry until the user confirms that '
            'access has been granted.',
      ),
    );
  });

  test('the list shows the node as the reference does', () {
    android(approve: false);
    JsonMap view() => nodeView(
      nodes.registry.store.find('pixel')!,
      nodes.registry.session('pixel')?.live,
    );

    final waiting = view();
    expect(waiting['approvalState'], 'pending-approval');
    expect(waiting['commands'], isEmpty);
    expect(waiting['pendingDeclaredCommands'], contains('device.info'));
    expect(waiting['connected'], isTrue);
    expect(waiting['nodePluginTools'], isEmpty);
    expect(nodes.announced.single.event, 'node.pair.requested');

    nodes.registry.approve(waiting['pendingRequestId']! as String);
    final approved = view();
    expect(approved['approvalState'], 'approved');
    expect(approved['commands'], contains('device.info'));
    expect(approved, isNot(contains('pendingRequestId')));
  });

  test('approval, rename and removal reach the node and survive', () {
    final link = android();
    expect(link.sent.single.payload, containsPair('decision', 'approved'));

    nodes.registry.rename('pixel', 'Kitchen');
    nodes.registry.disconnected(link.connId);
    final again = Nodes(phone.runtime.storage, clock: nodes.clock);
    addTearDown(again.registry.close);
    final back = again.join('pixel', androidConnect);

    final record = again.registry.store.find('pixel')!;
    expect(record.displayName, 'Kitchen');
    expect(record.approvalState, 'approved');
    expect(again.announced, isEmpty);

    expect(again.registry.remove('pixel'), isTrue);
    expect(back.closedBecause, isNotNull);
    expect(again.registry.store.find('pixel'), isNull);
    expect(again.announced.single.payload, containsPair('decision', 'removed'));
  });

  test('a second socket of the same device takes over', () async {
    final first = android();
    final open = invoke('device.info');
    final failed = expectLater(open, throwsA(isA<OpenClawError>()));

    final second = nodes.join('pixel', androidConnect)
      ..answer = (_, _) => const NodeReply.ok('2');
    await failed;
    nodes.registry.disconnected(first.connId);

    expect((await invoke('device.info', key: 'k2')).payload, 2);
    expect(second.requests, hasLength(1));
  });
}
