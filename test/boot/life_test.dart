import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/boot/life/app_life.dart';
import 'package:flutterclaw/boot/life/life_policy.dart';
import 'package:flutterclaw/boot/life/network_watch.dart';
import 'package:flutterclaw/host/host_failure.dart';

final class _Lease implements WorkLease {
  final Completer<void> _expired = Completer();
  bool isReleased = false;

  void expire() => _expired.complete();

  @override
  Future<void> get expired => _expired.future;

  @override
  Future<void> release() async => isReleased = true;
}

void main() {
  test('the table', () {
    const all = LifeOrders(isAttentive: true, isServing: true);
    const working = LifeOrders(isAttentive: false, isServing: true);
    const nothing = LifeOrders(isAttentive: false, isServing: false);
    final table = {
      const LifeFacts(isVisible: true): all,
      const LifeFacts(isVisible: true, isServed: true): all,
      const LifeFacts(isVisible: true, isBusy: true): all,
      // Out of sight, and nothing keeps the system from freezing the app.
      const LifeFacts(): nothing,
      // The service of Android, or the silent sound of an iPhone.
      const LifeFacts(isServed: true): working,
      // Work with a lease.
      const LifeFacts(isBusy: true): working,
      const LifeFacts(isBusy: true, isServed: true): working,
      // A conversation with the screen off.
      const LifeFacts(isInTalk: true): all,
      const LifeFacts(isInTalk: true, isServed: true): all,
      const LifeFacts(isInTalk: true, isBusy: true): all,
    };
    for (final MapEntry(key: facts, value: orders) in table.entries) {
      expect(
        ordersFor(facts),
        orders,
        reason:
            'visible ${facts.isVisible}, served ${facts.isServed}, '
            'busy ${facts.isBusy}, talk ${facts.isInTalk}',
      );
    }
  });

  group('the app', () {
    late LiveValue<bool> isVisible;
    late LiveValue<bool> isServed;
    late LiveValue<bool> isBusy;
    late LiveValue<bool> isInTalk;
    late List<String> told;
    late List<_Lease> leases;
    Completer<void>? suspending;
    var canHold = true;

    AppLife open({bool visible = true}) {
      isVisible = LiveValue(visible);
      isServed = LiveValue(false);
      isBusy = LiveValue(false);
      isInTalk = LiveValue(false);
      told = [];
      leases = [];
      canHold = true;
      suspending = null;
      final life = AppLife(
        isVisible: isVisible,
        isServed: isServed,
        isBusy: isBusy,
        isInTalk: isInTalk,
        attend: ({required isAttentive}) =>
            told.add(isAttentive ? 'attend' : 'rest'),
        suspend: () async {
          told.add('suspend');
          await suspending?.future;
        },
        resume: () async => told.add('resume'),
        hold: (atMost) async {
          if (!canHold) {
            throw const HostFailure(NativeErrorCode.background, 'No');
          }
          leases.add(_Lease());
          return leases.last;
        },
      )..start();
      addTearDown(life.close);
      return life;
    }

    testWidgets('says goodbye behind a lease', (tester) async {
      open();
      expect(told, ['attend']);
      isVisible.value = false;
      await tester.pump(const Duration(seconds: 1));
      expect(told, ['attend', 'rest']);
      expect(leases.single.isReleased, isFalse);
      suspending = Completer();
      await tester.pump(AppLife.grace);
      expect(told, ['attend', 'rest', 'suspend']);
      expect(leases.single.isReleased, isFalse);
      suspending!.complete();
      await tester.pump();
      expect(leases.single.isReleased, isTrue);
      isVisible.value = true;
      await tester.pump();
      expect(told, ['attend', 'rest', 'suspend', 'attend', 'resume']);
    });

    testWidgets('a short look at another app changes nothing', (tester) async {
      open();
      isVisible.value = false;
      await tester.pump(const Duration(seconds: 2));
      isVisible.value = true;
      await tester.pump(const Duration(seconds: 10));
      expect(told, ['attend', 'rest', 'attend']);
      expect(leases.single.isReleased, isTrue);
    });

    testWidgets('work is finished first', (tester) async {
      open();
      isBusy.value = true;
      isVisible.value = false;
      await tester.pump(const Duration(minutes: 3));
      expect(told, ['attend', 'rest']);
      isBusy.value = false;
      await tester.pump(AppLife.grace);
      await tester.pump();
      expect(told.last, 'suspend');
      // Something wakes the agents in the background.
      isBusy.value = true;
      await tester.pump();
      expect(told.last, 'resume');
    });

    testWidgets('a telephone call on an iPhone interrupts it', (tester) async {
      open();
      isServed.value = true;
      isVisible.value = false;
      await tester.pump(const Duration(hours: 3));
      expect(told, ['attend', 'rest']);
      // Siri: it is over before anybody is told.
      isServed.value = false;
      await tester.pump(const Duration(seconds: 3));
      isServed.value = true;
      await tester.pump(AppLife.grace);
      expect(told, ['attend', 'rest']);
      // The telephone: iOS freezes the app soon.
      isServed.value = false;
      await tester.pump(AppLife.grace);
      await tester.pump();
      expect(told, ['attend', 'rest', 'suspend']);
      isServed.value = true;
      await tester.pump();
      expect(told, ['attend', 'rest', 'suspend', 'resume']);
    });

    testWidgets('does not wait when the system does not', (tester) async {
      open();
      isVisible.value = false;
      await tester.pump(const Duration(seconds: 1));
      leases.single.expire();
      await tester.pump();
      expect(told.last, 'suspend');
      isVisible.value = true;
      await tester.pump();
      canHold = false;
      isVisible.value = false;
      await tester.pump();
      expect(told.last, 'suspend');
    });

    testWidgets('agents that start out of sight are told too', (tester) async {
      final life = open(visible: false);
      await tester.pump(AppLife.grace);
      await tester.pump();
      expect(told, ['rest', 'suspend']);
      life.agentsStarted();
      await tester.pump(AppLife.grace);
      await tester.pump();
      expect(told, ['rest', 'suspend', 'suspend']);
    });
  });

  test('another network is told once', () async {
    final status = LiveValue<NativeStatus?>(null);
    final told = <String>[];
    final watch = NetworkWatch(
      status,
      onOnline: ({required isOnline}) => told.add(isOnline ? 'on' : 'off'),
      onNetwork: () => told.add('network'),
    )..start();
    NativeStatus next({
      int battery = 80,
      bool isOnline = true,
      bool isProven = true,
      List<String> addresses = const ['192.168.1.20'],
      NativeTransport transport = NativeTransport.wifi,
    }) => FakeSystem().state
      ..batteryPercent = battery
      ..isOnline = isOnline
      ..isProven = isProven
      ..transport = transport
      ..localAddresses = addresses;
    Future<void> say(NativeStatus value) async {
      status.value = value;
      await pumpEventQueue();
    }

    await say(next());
    expect(told, ['on']);
    await say(next(battery: 79));
    await say(next(battery: 78));
    expect(told, ['on']);
    await say(
      next(
        isOnline: false,
        addresses: const [],
        transport: NativeTransport.none,
      ),
    );
    expect(told, ['on', 'off', 'network']);
    await say(next(addresses: const ['10.0.0.7']));
    await say(next(addresses: const ['10.0.0.7'], battery: 77));
    expect(told, ['on', 'off', 'network', 'on', 'network']);
    // The router lost its line. The Wi-Fi stays, and everything is tried less
    // and less often until the line is back.
    told.clear();
    await say(next(addresses: const ['10.0.0.7'], isProven: false));
    expect(told, isEmpty);
    await say(next(addresses: const ['10.0.0.7']));
    expect(told, ['on', 'network']);
    await watch.close();
  });
}
