import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_hermes/src/device_access/request_runner.dart';
import 'package:test/test.dart';

import '../support/fake_plugin.dart';
import '../support/fake_time.dart';
import '../support/rig.dart';

const _everything = DeviceSharing(
  deviceName: 'Phone',
  grants: {DeviceGrant.readLocation, DeviceGrant.manageAlarms},
);

final class _Phone implements DeviceCapabilities {
  final List<String> asked = [];
  final List<String> executed = [];

  /// The card of the user, before anything begins.
  Future<void>? question;
  Future<DeviceData> Function(DeviceOperation operation, CancelToken cancel)
  answer = (_, _) async => const DoneData();

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) async {
    asked.add(operation.name);
    await question;
    await begin();
    executed.add(operation.name);
    return answer(operation, cancel);
  }
}

final class _FullDisk implements DeviceJournal {
  @override
  Future<JournalEntry?> find(String requestId) async => null;

  @override
  Future<void> write(String requestId, JournalEntry entry) async =>
      throw Exception('Disk full');
}

void main() {
  late FakePlugin plugin;
  late _Phone phone;
  late MemoryDeviceJournal journal;
  late DeviceAccessClient client;
  late FakeTime time;

  DeviceAccessClient start({
    Map<String, DeviceSharing> sharing = const {},
    DeviceJournal? store,
  }) => DeviceAccessClient(
    api: DeviceRequestsApi(
      ApiClient(plugin),
      deviceId: 'phone',
      deviceToken: 'token',
    ),
    capabilities: phone,
    journal: store ?? journal,
    sharing: sharing,
    clock: time.clock,
  );

  setUp(() {
    time = FakeTime();
    plugin = FakePlugin();
    phone = _Phone();
    journal = MemoryDeviceJournal();
    client = start();
  });
  tearDown(() => client.close());

  JsonMap result(String id) => plugin.results[id]!.single.object('result')!;

  Future<int> claim() async {
    late int count;
    await time.run(() async {
      final claimed = client.claimNow();
      await time.elapse(const Duration(minutes: 1));
      count = await claimed;
    });
    return count;
  }

  test('answers what the agent asked with its lease', () async {
    await client.share('default', _everything);
    expect(plugin.registrations['default']!['grants'], [
      'location.read',
      'alarms.manage',
    ]);
    plugin.request('r1', 'location.current');
    expect(await claim(), 1);
    expect(plugin.results['r1']!.single['lease'], 'lease-r1-0');
    expect(result('r1'), {
      'status': 'succeeded',
      'data': {'status': 'done'},
      'observed_at': '2027-01-04T09:00:00Z',
    });
  });

  test('takes more than one batch', () async {
    await client.share('default', _everything);
    for (var i = 0; i < 6; i++) {
      plugin.request('r$i', 'location.current');
    }
    expect(await claim(), 6);
    expect(plugin.results, hasLength(6));
  });

  test('what is not shared, unknown or wrong gets an answer too', () async {
    await client.share('default', _everything);
    plugin
      ..request('r1', 'contacts.search', {'query': 'a'})
      ..request('r2', 'camera.shoot')
      ..request('r3', 'timers.start', {'duration_seconds': 'long'});
    await claim();
    expect(result('r1')['status'], 'unavailable');
    expect(result('r2')['status'], 'unavailable');
    expect(result('r3')['status'], 'failed');
    expect(phone.executed, isEmpty);
  });

  test('a change that comes twice is made once', () async {
    await client.share('default', _everything);
    for (var i = 0; i < 2; i++) {
      plugin.request('r1', 'alarms.cancel', {'id': 'a'});
      await claim();
    }
    expect(phone.executed, ['alarms.cancel']);
    expect(plugin.results['r1'], hasLength(2));
    final [first, second] = plugin.results['r1']!;
    expect(second['result'], first['result']);
  });

  test('a change cut off by a crash is reported, not repeated', () async {
    await client.share('default', _everything);
    await journal.write('r1', const JournalEntry.begun());
    plugin.request('r1', 'alarms.cancel', {'id': 'a'});
    await claim();
    expect(phone.executed, isEmpty);
    expect(result('r1')['status'], 'failed');
    expect(result('r1')['error'], contains('may or may not'));
  });

  test('a change that nobody had allowed yet is asked again', () async {
    await client.share('default', _everything);
    final card = Completer<void>();
    phone.question = card.future;
    plugin.request('r1', 'alarms.cancel', {'id': 'a'});
    unawaited(client.claimNow());
    await time.elapse(const Duration(seconds: 5));
    expect(phone.asked, ['alarms.cancel']);
    // The app ends here, and starts again.
    phone = _Phone();
    client = start();
    await client.share('default', _everything);
    plugin.request('r1', 'alarms.cancel', {'id': 'a'});
    await claim();
    expect(phone.executed, ['alarms.cancel']);
    expect(result('r1')['status'], 'succeeded');
    card.complete();
  });

  test('without a journal nothing is changed', () async {
    client = start(store: _FullDisk());
    await client.share('default', _everything);
    plugin
      ..request('r1', 'alarms.cancel', {'id': 'a'})
      ..request('r2', 'location.current');
    await claim();
    expect(phone.executed, ['location.current']);
    expect(result('r1')['error'], contains('Nothing was done'));
    expect(result('r2')['status'], 'succeeded');
  });

  test('errors of the phone never reach the agent word for word', () async {
    await client.share('default', _everything);
    plugin
      ..request('r1', 'location.current')
      ..request('r2', 'alarms.list');
    phone.answer = (operation, _) => operation is ReadLocation
        ? throw const CapabilityUnavailable('Location is off')
        : throw Exception('secret of the user');
    await claim();
    expect(result('r1')['status'], 'unavailable');
    expect(result('r1')['error'], 'Location is off');
    expect(result('r2')['status'], 'failed');
    expect(result('r2')['error'], isNot(contains('secret')));
  });

  test('delivery survives a bad network', () async {
    await client.share('default', _everything);
    plugin
      ..request('r1', 'alarms.cancel', {'id': 'a'})
      ..deliveryFailures.addAll([
        const HermesFailure(HermesFailureKind.unreachable),
        503,
      ]);
    await claim();
    expect(plugin.results['r1'], hasLength(1));
    expect(phone.executed, hasLength(1));
  });

  test('a refused delivery is not repeated', () async {
    await client.share('default', _everything);
    plugin
      ..request('r1', 'location.current')
      ..deliveryFailures.add(409);
    await claim();
    expect(plugin.results, isEmpty);
  });

  test('an answer the server would refuse for its size is replaced', () async {
    await client.share('default', _everything);
    plugin.request('r1', 'alarms.list');
    // 25,000 characters, but six bytes each for the server.
    phone.answer = (_, _) async => CreatedData('\u{4E00}' * 25000);
    await claim();
    expect(result('r1')['status'], 'failed');
    expect(result('r1')['error'], contains('too large'));
  });

  test('measures like the server', () {
    expect(
      RequestRunner.serverSizeOf({'a': '\u00e9'}),
      '{"a":"xxxxxx"}'.length,
    );
  });

  test('a server that forgot the phone is told again', () async {
    await client.share('default', _everything);
    plugin.registrations.clear();
    plugin.request('r1', 'location.current');
    await claim();
    expect(plugin.registrations, contains('default'));
    expect(plugin.results, contains('r1'));
  });

  test('withdrawing stops what runs, and every later question', () async {
    await client.share('default', _everything);
    late CancelToken seen;
    phone.answer = (_, cancel) {
      seen = cancel;
      return Completer<DeviceData>().future;
    };
    plugin.request('r1', 'location.current');
    final claimed = client.claimNow();
    await pumpEventQueue();
    await client.withdraw('default');
    await claimed;
    expect(seen.isCancelled, isTrue);
    expect(plugin.results, isEmpty);
    expect(plugin.registrations['default']!['grants'], isEmpty);
    final claims = plugin.claims;
    expect(await client.claimNow(), 0);
    expect(plugin.claims, claims);
  });

  test('sharing less stops only what is no longer shared', () async {
    await client.share('default', _everything);
    final tokens = <String, CancelToken>{};
    phone.answer = (operation, cancel) {
      tokens[operation.name] = cancel;
      return Completer<DeviceData>().future;
    };
    plugin
      ..request('r1', 'location.current')
      ..request('r2', 'alarms.list');
    unawaited(client.claimNow());
    await pumpEventQueue();
    await client.share(
      'default',
      const DeviceSharing(
        deviceName: 'Phone',
        grants: {DeviceGrant.manageAlarms},
      ),
    );
    expect(tokens['location.current']!.isCancelled, isTrue);
    expect(tokens['alarms.list']!.isCancelled, isFalse);
  });

  test('an expired request is given up', () async {
    await client.share('default', _everything);
    late CancelToken seen;
    phone.answer = (_, cancel) {
      seen = cancel;
      return Completer<DeviceData>().future;
    };
    plugin.request('r1', 'location.current', const {});
    late Future<int> claimed;
    await time.run(() async {
      claimed = client.claimNow();
      // The server waits for the end of the lease, not only of the request.
      await time.elapse(const Duration(seconds: 34));
      expect(seen.isCancelled, isFalse);
      await time.elapse(const Duration(seconds: 1));
    });
    await claimed;
    expect(seen.isCancelled, isTrue);
    expect(plugin.results, isEmpty);
  });

  test('a phone without a usable name can be shared', () async {
    for (final (name, sent) in [
      (' ', 'Phone'),
      ('\u{1F600}' * 200, '\u{1F600}' * 128),
    ]) {
      await client.share(
        'default',
        DeviceSharing(
          deviceName: name,
          grants: const {DeviceGrant.readLocation},
        ),
      );
      expect(plugin.registrations['default']!['name'], sent);
    }
  });

  group('while the server is being told', () {
    late Completer<void> gate;

    /// Makes the server slow for [profile] from now on.
    void block() => plugin.gates['default'] = (gate = Completer()).future;

    const onlyAlarms = DeviceSharing(
      deviceName: 'Phone',
      grants: {DeviceGrant.manageAlarms},
    );

    test('less is already in force', () async {
      await client.share('default', _everything);
      plugin.registrationFailure = const HermesFailure(
        HermesFailureKind.unreachable,
      );
      await expectLater(
        client.share('default', onlyAlarms),
        throwsA(isA<HermesFailure>()),
      );
      expect(client.sharing['default']!.grants, {DeviceGrant.manageAlarms});
      plugin.request('r1', 'location.current');
      await claim();
      expect(phone.executed, isEmpty);
      expect(result('r1')['status'], 'unavailable');
    });

    test('a withdrawal is not undone by an earlier change', () async {
      await client.share('default', _everything);
      block();
      final changed = client.share('default', onlyAlarms);
      await pumpEventQueue();
      final withdrawn = client.withdraw('default');
      gate.complete();
      await Future.wait([changed, withdrawn]);
      expect(client.sharing, isEmpty);
      expect(plugin.registrations['default']!['grants'], isEmpty);
    });

    test('a request that arrives after the withdrawal gets nothing', () async {
      await client.share('default', _everything);
      plugin.request('r1', 'location.current');
      block();
      final claimed = client.claimNow();
      await pumpEventQueue();
      final withdrawn = client.withdraw('default');
      gate.complete();
      await Future.wait([claimed, withdrawn]);
      expect(phone.executed, isEmpty);
      expect(result('r1')['status'], 'unavailable');
    });
  });

  test('what was read is not delivered after a withdrawal', () async {
    await client.share('default', _everything);
    plugin
      ..request('r1', 'location.current')
      ..deliveryFailures.add(
        const HermesFailure(HermesFailureKind.unreachable),
      );
    await time.run(() async {
      final claimed = client.claimNow();
      await time.settle();
      expect(phone.executed, hasLength(1));
      await client.withdraw('default');
      await time.elapse(const Duration(minutes: 1));
      await claimed;
    });
    expect(plugin.results, isEmpty);
  });

  test('an agent the server knows nothing about does not stop the '
      'others', () async {
    await client.share('gone', _everything);
    await client.share('default', _everything);
    for (final refusal in [
      HttpReply.json({'detail': 'No such profile'}, status: 404),
      HttpReply.json({'detail': 'No such API endpoint: /x'}, status: 404),
    ]) {
      plugin
        ..results.clear()
        ..claimFailures['gone'] = refusal
        ..request('r1', 'location.current');
      await time.run(() async {
        final claimed = client.claimNow().then<Object?>(
          (_) => null,
          onError: (Object error) => error,
        );
        await time.settle();
        expect(await claimed, isA<Exception>());
      });
      expect(result('r1')['status'], 'succeeded');
    }
  });

  test('a value JSON cannot express is reported as an error', () async {
    await client.share('default', _everything);
    phone.answer = (_, _) async => LocationData(
      latitude: double.nan,
      longitude: 0,
      accuracyMetres: 1,
      measuredAt: DateTime.utc(2027),
    );
    plugin.request('r1', 'location.current');
    await claim();
    expect(result('r1')['status'], 'failed');
  });

  test('asks the server only while a tool of the phone runs', () async {
    client = start(sharing: const {'default': _everything});
    await client.share('default', _everything);
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      client.watch(rig.connection);
      await rig.time.settle();
      expect(plugin.claims, 1, reason: 'Once for what waited');
      rig.server.publish(session, 'tool.start', {
        'tool_id': 't0',
        'name': 'terminal',
      });
      await rig.time.elapse(const Duration(minutes: 5));
      expect(plugin.claims, 1);

      rig.server.publish(session, 'tool.start', {
        'tool_id': 't1',
        'name': 'mobile_location',
      });
      await rig.time.elapse(const Duration(milliseconds: 60));
      plugin.request('r1', 'location.current');
      await rig.time.elapse(const Duration(milliseconds: 100));
      expect(plugin.results, contains('r1'));
      rig.server.publish(session, 'tool.complete', {
        'tool_id': 't1',
        'name': 'mobile_location',
      });
      await rig.time.settle();
      final claims = plugin.claims;
      await rig.time.elapse(const Duration(minutes: 5));
      expect(plugin.claims, claims);
      expect(rig.time.pending, 0);

      // Without an end the search stops by itself.
      rig.server.publish(session, 'tool.start', {
        'tool_id': 't2',
        'name': 'mobile_location',
      });
      await rig.time.elapse(const Duration(minutes: 5));
      expect(plugin.claims, lessThan(claims + 12));
      expect(rig.time.pending, 0);
      await client.close();
    });
  });
}
