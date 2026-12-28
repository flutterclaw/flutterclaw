import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/setup.dart';

void main() {
  late Bench bench;
  late FakeGateway gateway;
  late NodeHandlers handlers;
  late OpenClawConnection connection;
  late OpenClawNode node;
  late int runs;

  setUp(() async {
    bench = await Bench.create();
    gateway = bench.gateway;
    gateway.methods['node.invoke.result'] = (_, _) => {'ok': true};
    runs = 0;
    handlers = NodeHandlers()
      ..on(NodeOperations.contactsSearch, (query, _) async {
        runs++;
        return [Contact(identifier: '1', displayName: '${query.query}')];
      })
      ..on(
        NodeOperations.cameraSnap,
        (_, _) async => const CameraPhoto(base64: 'QUJD', width: 4, height: 3),
      );
  });

  Future<void> open({
    NodePlatform platform = NodePlatform.android,
    bool isForeground = true,
  }) async {
    connection = bench.connection(profile: handlers.profile(platform));
    node = OpenClawNode(
      connection,
      platform: platform,
      handlers: handlers,
      isForeground: isForeground,
      clock: bench.time.clock,
      timers: bench.time.timer,
    );
    addTearDown(connection.close);
    addTearDown(node.close);
    connection.start();
    await settle();
  }

  void invoke(
    String id,
    String command, {
    JsonMap? params,
    String key = '',
    int? timeoutMs,
  }) => gateway.peer.event('node.invoke.request', {
    'id': id,
    'nodeId': 'n',
    'command': command,
    'paramsJSON': params == null ? null : jsonEncode(params),
    'timeoutMs': ?timeoutMs,
    'idempotencyKey': key.isEmpty ? 'key-$id' : key,
  });

  List<JsonMap> results() => gateway.peer.paramsOf('node.invoke.result');

  JsonMap errorOf(JsonMap result) => result.requireObject('error');

  test('declares what the handlers offer', () async {
    await open();
    final params = gateway.peer.connectParams!;
    expect(params['role'], 'node');
    expect(params['caps'], ['camera', 'contacts']);
    expect(params['commands'], ['camera.snap', 'contacts.search']);
  });

  test('answers with the result', () async {
    await open();
    invoke('1', 'contacts.search', params: {'query': 'Ann'});
    await settle();
    final result = results().single;
    expect(result['id'], '1');
    expect(result['nodeId'], 'n');
    expect(result['ok'], isTrue);
    expect(jsonDecode(result.requireStr('payloadJSON')), {
      'contacts': [
        {
          'identifier': '1',
          'displayName': 'Ann',
          'givenName': '',
          'familyName': '',
          'organizationName': '',
          'phoneNumbers': <Object?>[],
          'emails': <Object?>[],
        },
      ],
    });
  });

  test('answers even if the result cannot be written as JSON', () async {
    handlers.on(
      NodeOperations.locationGet,
      (_, _) async => LocationFix(
        latitude: double.nan,
        longitude: 0,
        accuracyMeters: 1,
        time: DateTime.utc(2026),
        isPrecise: true,
        source: 'gps',
      ),
    );
    await open();
    invoke('1', 'location.get');
    await settle();
    expect(errorOf(results().single)['code'], 'UNAVAILABLE');
  });

  test('takes missing parameters for none', () async {
    await open();
    invoke('1', 'contacts.search');
    await settle();
    expect(results().single['ok'], isTrue);
  });

  group('errors', () {
    test('of an unknown command', () async {
      await open();
      invoke('1', 'canvas.present');
      await settle();
      expect(errorOf(results().single), {
        'code': 'INVALID_REQUEST',
        'message': 'unknown command',
      });
    });

    test('of parameters that are no object', () async {
      await open();
      gateway.peer.event('node.invoke.request', {
        'id': '1',
        'nodeId': 'n',
        'command': 'contacts.search',
        'paramsJSON': '[1',
      });
      await settle();
      expect(errorOf(results().single)['code'], 'INVALID_REQUEST');
    });

    test('of a handler carry its code and the permission', () async {
      handlers.on(
        NodeOperations.contactsSearch,
        (_, _) => throw NodeCommandException.permission(
          'CONTACTS',
          'grant Contacts permission',
          capabilities: ['contacts'],
        ),
      );
      await open();
      invoke('1', 'contacts.search');
      await settle();
      expect(errorOf(results().single), {
        'code': 'CONTACTS_PERMISSION_REQUIRED',
        'message': 'grant Contacts permission',
        'details': {
          'capabilities': ['contacts'],
          'state': 'denied',
        },
      });
    });

    test('of a defect say nothing about its cause', () async {
      handlers.on(
        NodeOperations.contactsSearch,
        (_, _) => throw StateError('Ann, 555-0100'),
      );
      await open();
      invoke('1', 'contacts.search');
      await settle();
      expect(errorOf(results().single), {
        'code': 'UNAVAILABLE',
        'message': 'the command failed',
      });
    });

    test('of a result that is too large', () async {
      handlers.on(
        NodeOperations.cameraSnap,
        (_, _) async => CameraPhoto(base64: 'A' * 200000, width: 4, height: 3),
      );
      await open();
      invoke('1', 'camera.snap');
      await settle();
      expect(errorOf(results().single)['code'], 'PAYLOAD_TOO_LARGE');
    });

    test('is given up if not even the error fits', () async {
      await open();
      invoke('i' * 100001, 'camera.snap');
      await settle();
      expect(results(), isEmpty);
      invoke('2', 'camera.snap');
      // The long one before it is decoded elsewhere.
      await until(() => results().isNotEmpty);
      expect(results().single['id'], '2');
    });
  });

  group('exactly once', () {
    test('a request id is answered once', () async {
      await open();
      invoke('1', 'contacts.search');
      invoke('1', 'contacts.search');
      await settle();
      invoke('1', 'contacts.search');
      await settle();
      expect(runs, 1);
      expect(results(), hasLength(1));
    });

    test('the same key runs once and answers every request', () async {
      final gate = Completer<void>();
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        runs++;
        await gate.future;
        return const [];
      });
      await open();
      invoke('1', 'contacts.search', key: 'k');
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      gate.complete();
      await settle();
      invoke('3', 'contacts.search', key: 'k');
      await settle();
      expect(runs, 1);
      expect(results().map((r) => r['id']), ['1', '2', '3']);
      expect(results().map((r) => r['ok']), everyElement(isTrue));
    });

    test('the same key with other parameters is other work', () async {
      await open();
      invoke('1', 'contacts.search', key: 'k', params: {'query': 'a'});
      invoke('2', 'contacts.search', key: 'k', params: {'query': 'b'});
      await settle();
      expect(runs, 2);
    });

    test('large outcomes are not all kept', () async {
      handlers.on(NodeOperations.cameraSnap, (_, _) async {
        runs++;
        return CameraPhoto(base64: 'A' * 3000000, width: 1, height: 1);
      });
      await open();
      for (var i = 0; i < 4; i++) {
        invoke('$i', 'camera.snap', key: 'k$i');
        await settle();
      }
      expect(runs, 4);
      invoke('last', 'camera.snap', key: 'k3');
      await settle();
      expect(runs, 4);
      invoke('first', 'camera.snap', key: 'k0');
      await settle();
      expect(runs, 5);
    });

    test('nor are outcomes of large requests', () async {
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        runs++;
        return const [];
      });
      await open();
      Future<void> search(String id, String key) {
        final params = {'query': 'a' * 5000000};
        final answers = results().length;
        invoke(id, 'contacts.search', key: key, params: params);
        return until(() => results().length > answers);
      }

      await search('1', 'k1');
      await search('2', 'k2');
      await search('3', 'k2');
      expect(runs, 2);
      await search('4', 'k1');
      expect(runs, 3);
    });

    test('work that ends after its time is not done again', () async {
      final gate = Completer<void>();
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        runs++;
        // Like a message on its way, it can no longer be stopped.
        await gate.future;
        return const [];
      });
      await open();
      invoke('1', 'contacts.search', key: 'k', timeoutMs: 1000);
      await bench.time.advance(const Duration(seconds: 1));
      expect(errorOf(results().single)['code'], 'TIMEOUT');
      // Asked again while it still goes on, and once more afterwards.
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      gate.complete();
      await settle();
      invoke('3', 'contacts.search', key: 'k');
      await settle();
      expect(runs, 1);
      expect(results().map((r) => (r['id'], r['ok'])), [
        ('1', false),
        ('2', true),
        ('3', true),
      ]);
    });

    test('work that was stopped is done again', () async {
      final gate = Completer<void>();
      handlers.on(NodeOperations.contactsSearch, (_, invocation) async {
        if (++runs > 1) return const [];
        await gate.future;
        invocation.cancel.throwIfCancelled();
        return const [];
      });
      await open();
      invoke('1', 'contacts.search', key: 'k');
      await settle();
      gateway.peer.event('node.invoke.cancel', {'invokeId': '1'});
      await settle();
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      expect(runs, 1);
      gate.complete();
      await settle();
      expect(runs, 2);
      expect(results().single['ok'], isTrue);
    });

    test('a failure is not kept', () async {
      var isGranted = false;
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        if (!isGranted) throw const NodeCommandException('X', 'not yet');
        return const [];
      });
      await open();
      invoke('1', 'contacts.search', key: 'k');
      await settle();
      isGranted = true;
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      expect(results().map((r) => r['ok']), [false, true]);
    });

    test('an outcome is forgotten after ten minutes', () async {
      await open();
      invoke('1', 'contacts.search', key: 'k');
      await settle();
      gateway.methods['health'] = (_, _) => {'ok': true};
      for (var i = 0; i < 11; i++) {
        gateway.peer.event('tick', const <String, Object?>{});
        await bench.time.advance(const Duration(seconds: 55));
      }
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      expect(runs, 2);
    });

    test('a result is not delivered over a later connection', () async {
      final gate = Completer<void>();
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        runs++;
        await gate.future;
        return const [];
      });
      await open();
      invoke('1', 'contacts.search', key: 'k');
      await settle();
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      expect(gateway.peers, hasLength(2));
      gate.complete();
      await settle();
      expect(results(), isEmpty);
      // The gateway asks again under a new id and gets the kept outcome.
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      expect(runs, 1);
      expect(results().single['id'], '2');
    });
  });

  group('stopping', () {
    late List<NodeInvocation> seen;

    setUp(() {
      seen = [];
      handlers
        ..on(NodeOperations.contactsSearch, (_, invocation) async {
          seen.add(invocation);
          await invocation.cancel.whenCancelled;
          throw CancelledException(invocation.cancel.reason);
        })
        ..on(NodeOperations.cameraSnap, (_, invocation) async {
          seen.add(invocation);
          await invocation.cancel.whenCancelled;
          throw CancelledException(invocation.cancel.reason);
        });
    });

    test('after the time the gateway waits', () async {
      await open();
      invoke('1', 'contacts.search', timeoutMs: 2000);
      await bench.time.advance(const Duration(milliseconds: 1999));
      expect(results(), isEmpty);
      await bench.time.advance(const Duration(milliseconds: 1));
      expect(errorOf(results().single)['code'], 'TIMEOUT');
      expect(seen.single.cancel.isCancelled, isTrue);
    });

    test('never with a timeout of zero', () async {
      await open();
      final before = bench.time.armed;
      invoke('1', 'contacts.search', timeoutMs: 0);
      await settle();
      expect(bench.time.armed, before);
    });

    test('when the gateway cancels, without an answer', () async {
      await open();
      invoke('1', 'contacts.search');
      await settle();
      gateway.peer.event('node.invoke.cancel', {
        'invokeId': '1',
        'nodeId': 'n',
      });
      await settle();
      expect(seen.single.cancel.isCancelled, isTrue);
      expect(results(), isEmpty);
    });

    test('goes on while another request waits for the same work', () async {
      await open();
      invoke('1', 'contacts.search', key: 'k');
      invoke('2', 'contacts.search', key: 'k');
      await settle();
      gateway.peer.event('node.invoke.cancel', {'invokeId': '1'});
      await settle();
      expect(seen.single.cancel.isCancelled, isFalse);
      gateway.peer.event('node.invoke.cancel', {'invokeId': '2'});
      await settle();
      expect(seen.single.cancel.isCancelled, isTrue);
    });

    test('of commands that need the screen when it is left', () async {
      await open();
      invoke('1', 'camera.snap');
      invoke('2', 'contacts.search');
      await settle();
      node.isForeground = false;
      await settle();
      expect(results().single['id'], '1');
      expect(errorOf(results().single)['code'], 'NODE_BACKGROUND_UNAVAILABLE');
      expect(seen.last.cancel.isCancelled, isFalse);
    });

    test('of everything when the node closes', () async {
      await open();
      invoke('1', 'contacts.search');
      await settle();
      await node.close();
      await settle();
      expect(seen.single.cancel.isCancelled, isTrue);
      expect(results(), isEmpty);
    });
  });

  group('in the background', () {
    test('camera commands are refused, others work', () async {
      await open(isForeground: false);
      invoke('1', 'camera.snap');
      invoke('2', 'contacts.search');
      await settle();
      final refused = results().firstWhere((r) => r['id'] == '1');
      expect(errorOf(refused), {
        'code': 'NODE_BACKGROUND_UNAVAILABLE',
        'message': 'command requires foreground',
      });
      expect(results().last['ok'], isTrue);
    });

    test('an iPhone runs what has waited, once', () async {
      var queue = [
        for (final id in ['a', 'b'])
          {'id': id, 'command': 'contacts.search', 'paramsJSON': '{}'},
      ];
      gateway.methods['node.pending.pull'] = (_, _) => {
        'nodeId': 'n',
        'actions': queue,
      };
      var isAckLost = true;
      gateway.methods['node.pending.ack'] = (p, _) {
        if (isAckLost) {
          isAckLost = false;
          throw const Refusal('UNAVAILABLE', 'busy');
        }
        queue = queue
            .where((a) => !p.strings('ids').contains(a['id']))
            .toList();
        return {'nodeId': 'n', 'ackedIds': p['ids'], 'remainingCount': 0};
      };
      await open(platform: NodePlatform.ios, isForeground: false);
      expect(gateway.peer.paramsOf('node.pending.pull'), isEmpty);
      node.isForeground = true;
      await settle();
      expect(runs, 1);
      node
        ..isForeground = false
        ..isForeground = true;
      await settle();
      expect(runs, 2);
      expect(queue, isEmpty);
      expect(results(), isEmpty);
    });

    test('an iPhone keeps what it could not finish in the queue', () async {
      final gate = Completer<void>();
      handlers.on(NodeOperations.contactsSearch, (_, _) async {
        await gate.future;
        return const [];
      });
      gateway.methods['node.pending.pull'] = (_, _) => {
        'nodeId': 'n',
        'actions': [
          {'id': 'a', 'command': 'contacts.search', 'paramsJSON': '{}'},
        ],
      };
      gateway.methods['node.pending.ack'] = (_, _) => {'nodeId': 'n'};
      await open(platform: NodePlatform.ios);
      await node.close();
      gate.complete();
      await settle();
      expect(gateway.peer.paramsOf('node.pending.ack'), isEmpty);
    });

    test('Android has no queue', () async {
      await open(isForeground: false);
      node.isForeground = true;
      await settle();
      expect(gateway.peer.paramsOf('node.pending.pull'), isEmpty);
    });
  });

  test('a changed declaration connects again, the same one does not', () async {
    await open();
    node.updateDeclaration();
    await settle();
    expect(gateway.peers, hasLength(1));
    node.updateDeclaration(permissions: {'camera': true});
    await bench.time.advance(const Duration(seconds: 1));
    expect(gateway.peers, hasLength(2));
    expect(gateway.peer.connectParams!['permissions'], {'camera': true});
  });

  test('says that the phone goes to sleep', () async {
    final answers = [true, false];
    gateway.methods['node.event'] = (p, _) => {
      'ok': true,
      'event': p['event'],
      'handled': answers.removeAt(0),
    };
    await open();
    expect(await node.goesToSleep(), isTrue);
    expect(await node.goesToSleep(), isFalse);
    final said = gateway.peer.paramsOf('node.event').first;
    expect(said['event'], 'node.presence.alive');
    expect(jsonDecode(said.requireStr('payloadJSON')), {
      'trigger': 'background',
    });
  });

  test(
    'a gateway that does not answer keeps the phone awake for two seconds',
    () async {
      gateway.methods['node.event'] = (_, _) => noAnswer;
      await open();
      final told = node.goesToSleep();
      await settle();
      await bench.time.advance(const Duration(seconds: 2));
      expect(await told, isFalse);
    },
  );
}
