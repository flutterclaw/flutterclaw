import 'dart:async';

import 'package:fc_native/fc_native.dart';
import 'package:fc_runtime/fc_runtime.dart' show WorkKind, WorkLease;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/host/host_failure.dart';
import 'package:flutterclaw/host/work/lease_pool.dart';
import 'package:flutterclaw/host/work/reachable.dart';
import 'package:flutterclaw/host/work/wake_bell.dart';

import 'support.dart';

void main() {
  late SlowSystem system;
  setUp(() => system = SlowSystem());

  group('leases', () {
    late LeasePool pool;
    var isFree = false;
    var wasTouched = false;

    setUp(() {
      isFree = false;
      wasTouched = false;
      pool = LeasePool(
        system,
        costsNothing: () => isFree,
        wasJustTouched: () => wasTouched,
        title: () => 'Working',
      );
      system.events.listen((event) {
        if (event is LeaseExpired) pool.expired(event.leaseId);
      });
    });
    tearDown(() => pool.close());

    test('each is counted on its own and given back once', () async {
      final busy = <bool>[];
      pool.onBusyChanged = () => busy.add(pool.isBusy);
      final turn = await pool.acquire(WorkKind.turn);
      final tool = await pool.acquire(WorkKind.toolProcess);
      expect(system.leases, hasLength(2));
      expect(system.leases.values.first.kind, NativeLeaseKind.turn);
      expect(system.leases.values.first.limitSeconds, 600);
      await turn.release();
      await turn.release();
      expect(system.leases, hasLength(1));
      expect(pool.isBusy, isTrue);
      await tool.release();
      expect(system.leases, isEmpty);
      expect(busy, [true, false]);
    });

    test('tells when the system takes one back', () async {
      final lease = await pool.acquire(WorkKind.turn);
      system.expire(system.leases.keys.single);
      await lease.expired;
      expect(pool.isBusy, isFalse);
      await lease.release();
    });

    test('one that ends before it was granted is over', () async {
      final gate = system.gate = Completer<void>();
      final asked = pool.acquire(WorkKind.turn);
      await pumpEventQueue();
      system.emit(LeaseExpired(leaseId: system.requested.single.id));
      await pumpEventQueue();
      gate.complete();
      final lease = await asked;
      await expectLater(lease.expired, completes);
      await pumpEventQueue();
      expect(system.leases, isEmpty);
    });

    test('a release does not overtake the request', () async {
      final gate = system.gate = Completer<void>();
      final asked = pool.hold(const Duration(seconds: 20));
      await pumpEventQueue();
      final closing = pool.close();
      gate.complete();
      await (await asked).release();
      await closing;
      expect(system.leases, isEmpty);
    });

    test('a refusal is an error and leaves nothing', () async {
      system.refusal = const NativeException(NativeErrorCode.failed, 'No');
      await expectLater(
        pool.acquire(WorkKind.turn),
        throwsA(isA<HostFailure>()),
      );
      expect(pool.isBusy, isFalse);
    });

    test('nothing is granted after the end', () async {
      await pool.acquire(WorkKind.turn);
      await pool.close();
      expect(system.leases, isEmpty);
      expect(pool.acquire(WorkKind.turn), throwsA(isA<HostFailure>()));
    });

    testWidgets('long work is renewed, but not for ever', (tester) async {
      final lease = await pool.acquire(WorkKind.transfer);
      var isOver = false;
      unawaited(lease.expired.then((_) => isOver = true));
      isFree = true;
      await tester.pump(LeasePool.renewal * 20);
      expect(system.requested.length, 21);
      isFree = false;
      await tester.pump(LeasePool.renewal * 8);
      expect(isOver, isFalse);
      await tester.pump(LeasePool.renewal);
      expect(isOver, isTrue);
      expect(system.leases, isEmpty);
      // No timer is left, or the test would fail.
    });

    testWidgets('iOS may go on only with what the user started', (
      tester,
    ) async {
      final other = await pool.acquire(WorkKind.turn);
      wasTouched = true;
      final turn = await pool.acquire(WorkKind.turn);
      expect(
        [for (final lease in system.requested) lease.isUserStarted],
        [
          false, true, //
        ],
      );
      expect(system.requested.last.title, 'Working');
      pool.report(done: 1, total: 3, step: 'Reading');
      await tester.pump();
      expect(system.reports.single, (system.requested.last.id, 1, 3));
      await tester.pump(LeasePool.pulse);
      expect(system.reports, hasLength(2));
      await tester.pump(LeasePool.renewal);
      expect(system.requested.last.isUserStarted, isFalse);
      await turn.release();
      system.reports.clear();
      await tester.pump(LeasePool.pulse * 3);
      expect(system.reports, isEmpty);
      await other.release();
    });
  });

  group('wakes', () {
    late LeasePool pool;
    late WakeBell bell;
    final nine = DateTime.utc(2027, 1, 5, 9);

    setUp(() {
      pool = LeasePool(
        system,
        costsNothing: () => false,
        wasJustTouched: () => false,
        title: () => '',
      );
      bell = WakeBell(system, hold: pool.hold);
    });
    tearDown(() async {
      bell.close();
      await pool.close();
    });

    test('the same moment is asked for once, until it came', () async {
      await bell.schedule(nine);
      await bell.schedule(nine.toLocal());
      expect(system.alarms, hasLength(1));
      expect(system.wake, nine);
      bell.ring(NativeWakeReason.alarm);
      await bell.schedule(nine);
      expect(system.alarms, hasLength(2));
      await bell.schedule(null);
      expect(system.wake, isNull);
    });

    test('a look at the connections does not use up the alarm', () async {
      await bell.schedule(nine);
      var wakes = 0;
      bell.wakes.listen((_) => wakes++);
      bell.ring(NativeWakeReason.pulse);
      await pumpEventQueue();
      expect(wakes, 1);
      await bell.schedule(nine);
      expect(system.alarms, hasLength(1));
    });

    test('the last request wins', () async {
      final gate = system.gate = Completer<void>();
      final all = [
        for (var i = 1; i <= 4; i++)
          bell.schedule(nine.add(Duration(hours: i))),
      ];
      await pumpEventQueue();
      gate.complete();
      await Future.wait(all);
      expect(system.alarms, hasLength(2));
      expect(system.wake, nine.add(const Duration(hours: 4)));
    });

    test('a failure is told, and tried again next time', () async {
      system.refusal = const NativeException(NativeErrorCode.failed, 'No');
      await expectLater(bell.schedule(nine), throwsA(isA<HostFailure>()));
      system.refusal = null;
      await bell.schedule(nine);
      expect(system.wake, nine);
    });

    testWidgets('a wake waits for the agent and keeps the phone awake', (
      tester,
    ) async {
      bell
        ..ring(NativeWakeReason.alarm)
        ..ring(NativeWakeReason.network);
      await tester.pump(const Duration(seconds: 10));
      expect(system.leases, hasLength(1));
      expect(pool.isBusy, isFalse);
      var wakes = 0;
      bell.wakes.listen((_) => wakes++);
      await tester.pump();
      expect(wakes, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(system.leases, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
      expect(system.leases, isEmpty);
      bell.ring(NativeWakeReason.alarm);
      await tester.pump();
      expect(wakes, 2);
      await tester.pump(WakeBell.handover);
      expect(system.leases, isEmpty);
    });

    test('nobody hears the bell after the end', () async {
      bell.ring(NativeWakeReason.alarm);
      await pumpEventQueue();
      expect(system.leases, hasLength(1));
      bell.close();
      await pumpEventQueue();
      expect(system.leases, isEmpty);
    });
  });

  group('the service of Android', () {
    late ReachableService service;
    late bool isForeground;
    late bool isCharging;
    late bool isBusy;
    late int stops;
    late int refusals;
    late List<bool> running;
    late String words;

    ReachableService create({bool isAndroid = true}) => ReachableService(
      system,
      isAndroid: isAndroid,
      notice: ({required isWorking, required usesMicrophone}) =>
          NativeServiceNotice(
            title: isWorking ? 'Working' : 'Available',
            text: words,
            stopLabel: isWorking ? 'Stop' : null,
            usesMicrophone: usesMicrophone,
          ),
      isForeground: () => isForeground,
      isCharging: () => isCharging,
      isBusy: () => isBusy,
      stopWork: () => stops++,
      onRunning: ({required isRunning}) => running.add(isRunning),
      hasRefused: Preferences.inMemory().flag('refused', or: false),
      onRefused: () => refusals++,
    );

    setUp(() {
      isForeground = true;
      isCharging = false;
      isBusy = false;
      stops = 0;
      refusals = 0;
      running = [];
      words = '';
      service = create();
      system.events.listen((event) {
        if (event is ServiceStopped) service.stopped(event.by);
      });
    });
    tearDown(() => service.close());

    testWidgets('carries work the user left behind', (tester) async {
      service.mode = Availability.whenOpen;
      isBusy = true;
      service.busyChanged();
      await tester.pump();
      expect(system.service, isNull);
      isForeground = false;
      service.foregroundChanged();
      await tester.pump();
      expect(system.service?.title, 'Working');
      isBusy = false;
      service.busyChanged();
      await tester.pump(const Duration(seconds: 2));
      expect(system.service, isNotNull);
      isBusy = true;
      service.busyChanged();
      await tester.pump(const Duration(seconds: 10));
      expect(system.service, isNotNull);
      isBusy = false;
      service.busyChanged();
      await tester.pump(const Duration(seconds: 10));
      expect(system.service, isNull);
    });

    test('goes when the user comes back', () async {
      service.mode = Availability.whenOpen;
      isBusy = true;
      isForeground = false;
      service.review();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      isForeground = true;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service, isNull);
    });

    test('stays when the user wants to be reachable', () async {
      service.mode = Availability.always;
      await pumpEventQueue();
      expect(system.service?.title, 'Available');
      expect(system.triggers?.onBoot, isTrue);
      service.mode = Availability.whileCharging;
      await pumpEventQueue();
      expect(system.service, isNull);
      expect(system.triggers?.onBoot, isFalse);
      expect(system.triggers?.whileCharging, isTrue);
      isCharging = true;
      service.review();
      await pumpEventQueue();
      expect(system.service, isNotNull);
    });

    test('what the system started waits for the settings', () async {
      system.service = NativeServiceNotice(
        title: 'Booted',
        text: '',
        usesMicrophone: false,
      );
      service.review();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      service.mode = Availability.whenOpen;
      await pumpEventQueue();
      expect(system.service, isNull);
    });

    test('what the system started keeps its words until there are better '
        'ones', () async {
      system.service = NativeServiceNotice(
        title: 'Booted',
        text: 'Next: Morning briefing',
        usesMicrophone: false,
      );
      isForeground = false;
      service
        ..found(isRunning: true)
        ..mode = Availability.always;
      await pumpEventQueue();
      expect(system.service?.title, 'Booted');
      words = 'Next: Evening news';
      service.wordsChanged();
      await pumpEventQueue();
      expect(system.service?.text, 'Next: Evening news');
    });

    test('words that came before it was found are not lost', () async {
      system.service = NativeServiceNotice(
        title: 'Booted',
        text: '',
        usesMicrophone: false,
      );
      service.wordsChanged();
      await pumpEventQueue();
      expect(system.service?.title, 'Booted');
      service.found(isRunning: true);
      await pumpEventQueue();
      expect(system.service?.title, 'Available');
    });

    test('stop means stop, until the user opens the app', () async {
      service.mode = Availability.always;
      isForeground = false;
      await pumpEventQueue();
      system.stopServiceAs(NativeServiceStop.user);
      await pumpEventQueue();
      expect(stops, 1);
      service.review();
      await pumpEventQueue();
      expect(system.service, isNull);
      isForeground = true;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service, isNotNull);
    });

    test('the user starts it again without leaving the app', () async {
      service.mode = Availability.always;
      await pumpEventQueue();
      system.stopServiceAs(NativeServiceStop.user);
      await pumpEventQueue();
      expect(service.isRunning, isFalse);
      service.start();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      expect(running.last, isTrue);
    });

    test('stop is not undone by the next charger', () async {
      service.mode = Availability.whileCharging;
      isForeground = false;
      isCharging = true;
      service.chargingChanged();
      await pumpEventQueue();
      system.stopServiceAs(NativeServiceStop.user);
      await pumpEventQueue();
      service.review();
      await pumpEventQueue();
      expect(system.service, isNull);
      isCharging = false;
      service.chargingChanged();
      await pumpEventQueue();
      isCharging = true;
      service.chargingChanged();
      await pumpEventQueue();
      expect(system.service, isNull);
      isForeground = true;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service, isNotNull);
    });

    test('stop is undone by a setting only in the open app', () async {
      service.mode = Availability.always;
      isForeground = false;
      await pumpEventQueue();
      system.stopServiceAs(NativeServiceStop.user);
      await pumpEventQueue();
      // It follows from what the agents have, which another device can change.
      service
        ..mode = Availability.whenOpen
        ..mode = Availability.always;
      await pumpEventQueue();
      expect(system.service, isNull);
      isForeground = true;
      service.mode = Availability.whenOpen;
      service.mode = Availability.always;
      await pumpEventQueue();
      expect(system.service, isNotNull);
    });

    test('stop still counts in the next process', () async {
      isForeground = false;
      service
        ..found(isRunning: false, wasStoppedByUser: true)
        ..mode = Availability.always
        ..woken();
      await pumpEventQueue();
      expect(system.service, isNull);
      expect(system.triggers?.onBoot, isTrue);
      isForeground = true;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service, isNotNull);
    });

    test('comes back by itself after Android has ended it', () async {
      service.mode = Availability.always;
      isForeground = false;
      await pumpEventQueue();
      system.stopServiceAs(NativeServiceStop.system);
      await pumpEventQueue();
      service.review();
      await pumpEventQueue();
      expect(system.service, isNull);
      service.woken();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      expect(stops, 0);
    });

    test('is asked for at each wake, and the user hears it once', () async {
      system.refusal = const NativeException(NativeErrorCode.background, 'No');
      isForeground = false;
      service.mode = Availability.always;
      for (var i = 0; i < 3; i++) {
        await pumpEventQueue();
        service.woken();
      }
      await pumpEventQueue();
      expect(refusals, 1);
      system.refusal = null;
      service.woken();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      // Another time is news again.
      system
        ..stopServiceAs(NativeServiceStop.system)
        ..refusal = const NativeException(NativeErrorCode.background, 'No');
      await pumpEventQueue();
      service.woken();
      await pumpEventQueue();
      expect(refusals, 2);
    });

    test('is told how to go on when that changes', () async {
      NativeServiceUpkeep next(NativeHold hold) =>
          NativeServiceUpkeep(hold: hold, pulseMinutes: 10);
      service
        ..upkeep = next(NativeHold.whileCharging)
        ..upkeep = next(NativeHold.whileCharging)
        ..upkeep = next(NativeHold.always);
      await pumpEventQueue();
      expect(system.upkeeps.map((upkeep) => upkeep.hold), [
        NativeHold.whileCharging,
        NativeHold.always,
      ]);
    });

    test('is not asked for again and again when Android refuses', () async {
      service.mode = Availability.whenOpen;
      system.refusal = const NativeException(NativeErrorCode.background, 'No');
      isForeground = false;
      isBusy = true;
      service.foregroundChanged();
      await pumpEventQueue();
      system.refusal = null;
      service.busyChanged();
      await pumpEventQueue();
      expect(system.service, isNull);
    });

    test('the user hears when Android refuses what they wished for', () async {
      system.refusal = const NativeException(NativeErrorCode.background, 'No');
      isForeground = false;
      service.mode = Availability.always;
      await pumpEventQueue();
      expect(refusals, 1);
      service.review();
      await pumpEventQueue();
      expect(refusals, 1);
      system.refusal = null;
      isForeground = true;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service, isNotNull);
      expect(running, [true]);
    });

    test('a talk has the microphone until it ends', () async {
      service
        ..mode = Availability.whenOpen
        ..isTalking = true;
      await pumpEventQueue();
      expect(system.service?.usesMicrophone, isTrue);
      isForeground = false;
      service.foregroundChanged();
      await pumpEventQueue();
      expect(system.service?.usesMicrophone, isTrue);
      service.isTalking = false;
      await pumpEventQueue();
      expect(system.service, isNull);
      expect(running, [true, false]);
    });

    test('a talk that begins in the background gets no microphone', () async {
      isForeground = false;
      service
        ..mode = Availability.always
        ..isTalking = true;
      await pumpEventQueue();
      expect(system.service?.usesMicrophone, isFalse);
    });

    test('one that cannot be brought back does not count as running', () async {
      isCharging = true;
      service.mode = Availability.whileCharging;
      await pumpEventQueue();
      isForeground = false;
      isBusy = true;
      service.foregroundChanged();
      system
        ..stopServiceAs(NativeServiceStop.app)
        ..refusal = const NativeException(NativeErrorCode.background, 'No');
      isCharging = false;
      service.chargingChanged();
      await pumpEventQueue();
      expect(running, [true, false]);
    });

    test('one that was running is known', () async {
      service.found(isRunning: true);
      expect(running, [true]);
      system.stopServiceAs(NativeServiceStop.system);
      await pumpEventQueue();
      expect(running, [true, false]);
    });

    test('changes that come together end in the last state', () async {
      service.mode = Availability.whenOpen;
      await pumpEventQueue();
      final gate = system.gate = Completer<void>();
      service.mode = Availability.always;
      await pumpEventQueue();
      service.mode = Availability.whenOpen;
      gate.complete();
      await pumpEventQueue();
      expect(system.service, isNull);
    });

    group('of an iPhone', () {
      setUp(() => service = create(isAndroid: false));

      test('follows the choice of the user', () async {
        service.mode = Availability.whenOpen;
        await pumpEventQueue();
        expect(system.service, isNull);
        service.mode = Availability.always;
        await pumpEventQueue();
        expect(system.service?.title, 'Available');
        service.mode = Availability.whileCharging;
        await pumpEventQueue();
        expect(system.service, isNull);
        expect(system.triggers?.whileCharging, isTrue);
        isCharging = true;
        service.chargingChanged();
        await pumpEventQueue();
        expect(system.service, isNotNull);
      });

      test('goes on while the user leaves and comes back', () async {
        service.mode = Availability.always;
        await pumpEventQueue();
        for (final isThere in [false, true, false]) {
          isForeground = isThere;
          service.foregroundChanged();
          await pumpEventQueue();
          expect(system.service?.title, 'Available');
        }
        expect(running, [true]);
      });

      test('is not there for work and calls', () async {
        service.mode = Availability.whenOpen;
        isBusy = true;
        isForeground = false;
        service
          ..isTalking = true
          ..foregroundChanged();
        await pumpEventQueue();
        expect(system.service, isNull);
      });

      test('goes on after a telephone call', () async {
        service.mode = Availability.always;
        isForeground = false;
        await pumpEventQueue();
        system.stopServiceAs(NativeServiceStop.system);
        await pumpEventQueue();
        expect(running, [true, false]);
        expect(stops, 0, reason: 'It was not the user');
        // The native half has taken the sound again, and says so.
        service.woken();
        await pumpEventQueue();
        expect(system.service, isNotNull);
        expect(running, [true, false, true]);
      });

      test('does not come back when nobody wants it any more', () async {
        service.mode = Availability.whileCharging;
        isCharging = true;
        isForeground = false;
        service.chargingChanged();
        await pumpEventQueue();
        system.stopServiceAs(NativeServiceStop.system);
        await pumpEventQueue();
        final before = system.serviceStops;
        isCharging = false;
        service.chargingChanged();
        await pumpEventQueue();
        // Although it does not run: it would begin by itself after the call.
        expect(system.serviceStops, before + 1);
        service.review();
        await pumpEventQueue();
        expect(system.serviceStops, before + 1);
      });
    });
  });

  test('a lease is a lease', () async {
    final pool = LeasePool(
      system,
      costsNothing: () => true,
      wasJustTouched: () => false,
      title: () => '',
    );
    final WorkLease lease = await pool.acquire(WorkKind.turn);
    await lease.release();
  });
}
