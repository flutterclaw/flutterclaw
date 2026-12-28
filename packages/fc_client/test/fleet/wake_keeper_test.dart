import 'dart:math';

import 'package:fc_client/src/fleet/wake_keeper.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'fakes.dart';

void main() {
  late ManualClock clock;
  late FakeTimers timers;
  late Set<String> sending;
  late WakeKeeper keeper;

  setUp(() {
    clock = ManualClock();
    timers = FakeTimers(clock);
    sending = {};
    keeper = WakeKeeper(
      isSendingTo: sending.contains,
      clock: clock,
      startTimer: timers.start,
    );
  });
  tearDown(() => keeper.close());

  FakeMachine machine(String id, {bool neverRests = false}) {
    final machine = FakeMachine(
      MachineRecord(
        id: id,
        kind: MachineKind.hermes,
        address: '',
        addedAt: clock.now(),
      ),
      MachineContext(
        keys: FakeKeyStore(),
        memory: const _Nothing(),
        outbox: const _Nothing(),
        deviceName: '',
        appVersion: '',
        isAndroid: true,
        busyChanged: () => keeper.need(id, wakes: false),
      ),
    );
    keeper.add(machine, neverRests: neverRests);
    return machine;
  }

  test('nothing is connected before the app is on the screen', () {
    final a = machine('a');
    timers.pass(const Duration(hours: 1));
    expect(a.calls, ['back']);
    expect(timers.active, 0);
  });

  test('all are connected on the screen, without a timer', () {
    final a = machine('a');
    keeper.isForeground = true;
    final b = machine('b');
    expect(a.calls, ['back', 'front', 'wake']);
    expect(b.calls, ['front', 'wake']);
    expect(timers.active, 0);
    timers.pass(const Duration(hours: 5));
    expect(a.isAwake && b.isAwake, isTrue);
  });

  test('in the background each rests after half a minute, once', () {
    final a = machine('a');
    keeper
      ..isForeground = true
      ..isForeground = false;
    timers.pass(const Duration(seconds: 29));
    expect(a.isAwake, isTrue);
    timers.pass(const Duration(seconds: 2));
    expect(a.isAwake, isFalse);
    expect(timers.active, 0);
    timers.pass(const Duration(hours: 8));
    expect(a.calls, ['back', 'front', 'wake', 'back', 'rest']);
  });

  test('a short look elsewhere does not disconnect', () {
    final a = machine('a');
    keeper.isForeground = true;
    for (var i = 0; i < 20; i++) {
      keeper.isForeground = false;
      timers.pass(const Duration(seconds: 20));
      keeper.isForeground = true;
      timers.pass(const Duration(seconds: 20));
    }
    expect(a.calls.where((call) => call == 'wake'), hasLength(1));
    expect(a.calls, isNot(contains('rest')));
  });

  test('without memory those with nothing to do rest at once', () {
    final idle = machine('a');
    final busy = machine('b')..isBusy = true;
    final phone = machine('c', neverRests: true);
    keeper
      ..isForeground = true
      ..restNow();
    expect(idle.isAwake, isTrue, reason: 'the user looks at it');
    keeper
      ..isForeground = false
      ..restNow();
    expect((idle.isAwake, busy.isAwake, phone.isAwake), (false, true, true));
  });

  test('a turn that runs keeps its machine, and only that one', () {
    final a = machine('a')..isBusy = true;
    final b = machine('b');
    keeper
      ..isForeground = true
      ..isForeground = false;
    timers.pass(const Duration(hours: 2));
    expect(a.isAwake, isTrue);
    expect(b.isAwake, isFalse);
    expect(timers.active, 1);
    a.isBusy = false;
    timers.pass(const Duration(seconds: 29));
    expect(a.isAwake, isTrue);
    timers.pass(const Duration(seconds: 2));
    expect(a.isAwake, isFalse);
    expect(timers.active, 0);
  });

  test('a machine that forgets to say that it is done rests all the same', () {
    final a = _Forgetful();
    keeper
      ..add(a)
      ..isForeground = true
      ..isForeground = false;
    timers.pass(const Duration(minutes: 1));
    a.busy = false;
    timers.pass(const Duration(minutes: 6));
    expect(a.isAwake, isFalse);
  });

  test('a message wakes its machine in the background', () {
    final a = machine('a');
    final b = machine('b');
    sending.add('a');
    keeper.need('a');
    expect(a.isAwake, isTrue);
    expect(b.isAwake, isFalse);
    timers.pass(const Duration(minutes: 1));
    expect(a.isAwake, isTrue);
    sending.clear();
    keeper.need('a', wakes: false);
    timers.pass(const Duration(seconds: 31));
    expect(a.isAwake, isFalse);
    // The end of something does not wake what rests.
    keeper.need('a', wakes: false);
    expect(a.isAwake, isFalse);
    timers.pass(const Duration(minutes: 1));
    expect(timers.active, 0);
  });

  test('the machine on this phone never rests', () {
    final phone = machine('phone', neverRests: true);
    expect(phone.isAwake, isTrue);
    keeper
      ..isForeground = true
      ..isForeground = false;
    timers.pass(const Duration(hours: 1));
    expect(phone.isAwake, isTrue);
    expect(timers.active, 0);
  });

  test('news of the network reach all, and those that come later', () {
    final a = machine('a');
    keeper.networkChanged(isOnline: false);
    final b = machine('b');
    keeper.networkChanged(isOnline: true);
    expect(a.calls, ['back', 'offline', 'online']);
    expect(b.calls, ['back', 'offline', 'online']);
  });

  test('during a sign-in only news come, no connection', () {
    final a = FakeMachine(
      MachineRecord(
        id: 'a',
        kind: MachineKind.hermes,
        address: '',
        addedAt: clock.now(),
      ),
    );
    keeper
      ..inform(a)
      ..isForeground = true
      ..networkChanged(isOnline: true)
      ..isForeground = false;
    timers.pass(const Duration(hours: 1));
    keeper.isForeground = true;
    expect(a.calls, ['back', 'front', 'online', 'back', 'front']);
    keeper.add(a);
    expect(a.calls.last, 'wake');
    expect(a.calls, hasLength(6));
  });

  test('a machine that is gone needs no timer', () {
    final a = machine('a');
    keeper
      ..isForeground = true
      ..isForeground = false
      ..remove('a');
    expect(timers.active, 0);
    keeper.need('a');
    expect(a.calls.last, 'back');
  });

  test('two days of any use: connected when needed, and silent at rest', () {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed);
      final phone = machine('phone$seed', neverRests: true);
      final others = [for (var i = 0; i < 4; i++) machine('$seed.$i')];
      var isForeground = false;
      final end = clock.elapsed() + const Duration(days: 2);
      while (clock.elapsed() < end) {
        final one = others[random.nextInt(others.length)];
        switch (random.nextInt(7)) {
          case 0 || 1:
            keeper.isForeground = isForeground = random.nextBool();
          case 2:
            keeper.networkChanged(isOnline: random.nextBool());
          case 3:
            sending.add(one.id);
            keeper.need(one.id);
            expect(one.isAwake, isTrue);
          case 4:
            if (sending.remove(one.id)) keeper.need(one.id, wakes: false);
          case 5:
            // Only a connected machine has a turn.
            if (one.isAwake) one.isBusy = true;
          case 6:
            if (one.isBusy) one.isBusy = false;
        }
        timers.pass(Duration(seconds: random.nextInt(1200)));
        expect(phone.isAwake, isTrue);
        for (final machine in others) {
          final isNeeded =
              isForeground || machine.isBusy || sending.contains(machine.id);
          if (isNeeded) expect(machine.isAwake, isTrue, reason: 'seed $seed');
        }
        expect(timers.active, lessThanOrEqualTo(1));
        if (isForeground) expect(timers.active, 0);
      }
      // Everything ends, and with it every timer.
      keeper.isForeground = false;
      for (final machine in others) {
        sending.remove(machine.id);
        machine.isBusy = false;
      }
      timers.pass(const Duration(minutes: 1));
      expect(others.any((machine) => machine.isAwake), isFalse);
      expect(timers.active, 0);
      for (final machine in [phone, ...others]) {
        final moves = machine.calls.where((c) => c == 'wake' || c == 'rest');
        // Never two of the same after each other.
        var last = 'rest';
        for (final move in moves) {
          expect(move, isNot(last));
          last = move;
        }
        keeper.remove(machine.id);
      }
    }
  });
}

final class _Nothing implements ClientMemory, Outbox {
  const _Nothing();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Forgetful implements ManagedMachine {
  bool busy = true;
  bool isAwake = false;

  @override
  String get id => 'forgetful';

  @override
  bool get isBusy => busy;

  @override
  void wake() => isAwake = true;

  @override
  Future<void> rest() async => isAwake = false;

  @override
  set isForeground(bool value) {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
