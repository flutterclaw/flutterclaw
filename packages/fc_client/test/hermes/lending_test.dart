import 'dart:async';
import 'dart:convert';

import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/hermes/lending.dart';
import 'package:fc_client/src/ports/loans.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/fake_ports.dart';
import 'support/rig.dart';

const String root = '/api/plugins/hermes-mobile-app-connector/devices/';

/// Answers when the test says so.
final class _Capabilities implements DeviceCapabilities {
  final Completer<DeviceData> answer = Completer();

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) => cancel.race(answer.future);
}

final class _Journal implements DeviceJournal {
  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

final class _Loan implements HermesLoan {
  _Loan(this.sharing);

  @override
  Map<String, DeviceSharing> sharing;

  @override
  final _Capabilities capabilities = _Capabilities();

  @override
  final DeviceJournal journal = _Journal();

  @override
  DeviceBridge? get shell => null;
}

final class _Loans implements Loans {
  _Loan? loan;
  // The test closes it.
  // ignore: close_sinks
  final StreamController<String> changed = StreamController.broadcast();

  @override
  HermesLoan? toHermes(String machineId) => loan;

  @override
  Stream<String> get changes => changed.stream;

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  /// One request of an agent waits on the server.
  final waiting = <Object>[];
  final activity = <bool>[];
  final warnings = <Trouble?>[];
  var hasPlugin = true;
  late FakeHermes server;
  late _Loans loans;
  late FakeKeys keys;
  late Lending lending;

  setUp(() async {
    waiting.clear();
    activity.clear();
    warnings.clear();
    hasPlugin = true;
    server = FakeHermes()
      ..fallback = (call) {
        if (call.path.endsWith('-connector/setup') && hasPlugin) {
          return HttpReply.json({'protocol_version': 1});
        }
        if (!call.path.startsWith(root)) return null;
        if (!call.path.endsWith('/pending')) return HttpReply.json({});
        final requests = [...waiting];
        waiting.clear();
        return HttpReply.json({'requests': requests});
      };
    final connection = HermesConnection(
      dial: server.dial,
      identity: const HermesClientIdentity(version: '2.0.0'),
      needsNetwork: false,
    );
    loans = _Loans()
      ..loan = _Loan({
        'default': const DeviceSharing(
          deviceName: 'Phone',
          grants: {DeviceGrant.readLocation},
        ),
      });
    keys = FakeKeys();
    lending = Lending(
      loans: loans,
      machineId: 'm1',
      api: HermesApi(BufferedTransport(server)),
      connection: connection,
      shell: LentShell(),
      keys: keys,
      clock: const SystemClock(),
      onActivity: () => activity.add(lending.isWorking),
      onWarning: warnings.add,
    );
    addTearDown(loans.changed.close);
    addTearDown(() async {
      await lending.close();
      await connection.close();
    });
    connection.start();
    await connection.whenConnected();
  });

  List<Object?> registered() => [
    for (final call in server.requests)
      if (call.method == 'PUT' && call.path.startsWith(root))
        (tryDecodeJsonObject(utf8.decode(call.body))!['grants']! as List)
            .join(),
  ];

  test('registers what is shared and takes it back', () async {
    await lending.apply();
    expect(registered(), ['location.read']);
    expect(keys.entries, contains('hermes.device'));

    loans.loan = null;
    loans.changed.add('m1');
    await settle();

    expect(registered(), ['location.read', '']);
  });

  test('says which plugin is missing, until it is there', () async {
    hasPlugin = false;
    await lending.apply();
    expect(warnings.last?.missing, 'hermes-mobile-app-connector');

    hasPlugin = true;
    await lending.apply();
    expect(warnings.last, isNull);
  });

  test('misses no plugin when no data is lent', () async {
    hasPlugin = false;
    await lending.apply();
    loans.loan = _Loan({'default': const DeviceSharing(deviceName: 'Phone')});
    await lending.apply();
    expect(warnings.last, isNull);

    hasPlugin = false;
    await lending.apply();
    loans.loan = null;
    await lending.apply();
    expect(warnings.last, isNull);
  });

  Map<String, Object> request() => {
    'id': 'r1',
    'lease': 'l1',
    'operation': 'location.current',
    'arguments': <String, Object?>{},
  };

  test('a request of an agent counts as work until it is done', () async {
    waiting.add(request());
    await lending.apply();
    await until(() => lending.isWorking);

    loans.loan!.capabilities.answer.complete(const DoneData());
    await until(() => !lending.isWorking);

    expect(activity, [true, false]);
  });

  test('taking back does not wait for a request that runs', () async {
    waiting.add(request());
    await lending.apply();
    await until(() => lending.isWorking);

    loans.loan = null;
    loans.changed.add('m1');

    await until(() => registered().length == 2);
    expect(registered(), ['location.read', '']);
    expect(lending.isWorking, isFalse);
  });
}
