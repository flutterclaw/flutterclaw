import 'dart:async';

import 'package:fc_core/fc_core.dart' show ManualClock;
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart' show FakeLock;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_lock.dart';
import 'package:flutterclaw/app/state/preferences.dart';

const _why = 'It is you';

/// A phone with somebody in front of it. [clock] runs like that of the phone since
/// it was started; what the user sets in the settings is not here at all.
final class _Phone {
  _Phone({bool isOn = true, LockAfter after = LockAfter.atOnce})
    : preferences = Preferences.inMemory({
        if (isOn) 'app_lock': true,
        'app_lock_after': after.name,
      }) {
    owner.way = NativeLockKind.touch;
  }

  final Preferences preferences;
  final owner = FakeLock();
  final clock = ManualClock(DateTime.utc(2026));
  late final lock = AppLock(owner, preferences, clock: clock);
  late DateTime _leftAt;

  Door get door => lock.state.value.door;
  bool get wantsToAsk => lock.state.value.wantsToAsk;
  LockTrouble? get trouble => lock.state.value.trouble;

  Future<void> open() async {
    lock.begin();
    await lock.unlock(_why);
    expect(door, Door.open);
  }

  void leave({bool isErrand = false}) {
    _leftAt = clock.now();
    owner
      ..isErrand = isErrand
      ..away = Duration.zero;
    lock.left();
  }

  void pass(Duration time) {
    clock.advance(time);
    owner.away = clock.now().difference(_leftAt);
  }

  Future<void> comeBack({
    Duration after = Duration.zero,
    bool isErrand = false,
  }) {
    leave(isErrand: isErrand);
    pass(after);
    return lock.returned();
  }
}

void main() {
  test('without the lock nobody is ever asked', () async {
    final phone = _Phone(isOn: false);
    phone.lock.begin();
    expect(phone.door, Door.open);
    await phone.lock.opened;
    await phone.comeBack(after: const Duration(days: 2));
    expect(phone.door, Door.open);
    expect(phone.owner.asked, isEmpty);
  });

  test('the first look at the app asks once', () async {
    final phone = _Phone(after: LockAfter.hour);
    expect(phone.door, Door.closed);
    phone.lock.begin();
    expect(phone.wantsToAsk, isTrue);
    var isOpen = false;
    final opened = phone.lock.opened.then((_) => isOpen = true);
    await pumpEventQueue();
    expect(isOpen, isFalse);
    await phone.lock.unlock(_why);
    expect(phone.door, Door.open);
    expect(phone.owner.asked, [_why]);
    await opened;
  });

  test('a lock that was read late still holds', () async {
    final phone = _Phone(isOn: false);
    expect(phone.lock.isOpen, isTrue);
    // The file could not be read before the phone was unlocked.
    phone.preferences.isLocked.value = true;
    phone.lock.begin();
    expect(phone.door, Door.closed);
  });

  group('after the time the user has chosen', () {
    for (final (after, limit) in [
      (LockAfter.atOnce, Duration.zero),
      (LockAfter.minute, const Duration(minutes: 1)),
      (LockAfter.quarter, const Duration(minutes: 15)),
      (LockAfter.hour, const Duration(hours: 1)),
    ]) {
      test(after.name, () async {
        final phone = _Phone(after: after);
        await phone.open();
        phone.leave();
        expect(phone.door, Door.ajar);
        expect(phone.lock.isOpen, isFalse);
        phone.pass(limit);
        await phone.lock.returned();
        expect(phone.door, Door.closed);
        expect(phone.wantsToAsk, isTrue);
        await phone.lock.unlock(_why);
        if (limit == Duration.zero) return;
        await phone.comeBack(after: limit - const Duration(milliseconds: 1));
        expect(phone.door, Door.open);
        expect(phone.owner.asked, hasLength(2));
      });
    }
  });

  test(
    'a time that nobody knows, or that runs backwards, is a long one',
    () async {
      final phone = _Phone(after: LockAfter.hour);
      await phone.open();
      for (final away in [null, const Duration(hours: -3)]) {
        phone.lock.left();
        phone.owner.away = away;
        await phone.lock.returned();
        expect(phone.door, Door.closed);
        await phone.lock.unlock(_why);
      }
    },
  );

  test(
    'a page that the app opened itself is not leaving, for a while',
    () async {
      final phone = _Phone();
      await phone.open();
      await phone.comeBack(after: const Duration(minutes: 3), isErrand: true);
      expect(phone.door, Door.open);
      await phone.comeBack(after: AppLock.errand, isErrand: true);
      expect(phone.door, Door.closed);
    },
  );

  test('so is the browser for a sign-in, but no other page', () async {
    final phone = _Phone();
    await phone.open();
    final browser = Completer<void>();
    final signIn = phone.lock.signIn(() => browser.future);
    await phone.comeBack(after: const Duration(minutes: 3));
    expect(phone.door, Door.open);
    browser.complete();
    await signIn;
    await phone.comeBack(after: const Duration(minutes: 3));
    expect(phone.door, Door.closed);
  });

  test('an errand does not make a longer time shorter', () async {
    final phone = _Phone(after: LockAfter.hour);
    await phone.open();
    await phone.comeBack(after: const Duration(minutes: 50), isErrand: true);
    expect(phone.door, Door.open);
  });

  test('whoever says no is asked again only after coming back', () async {
    final phone = _Phone()..owner.person = NativeUnlock.cancelled;
    phone.lock.begin();
    await phone.lock.unlock(_why);
    expect(phone.door, Door.closed);
    expect(phone.wantsToAsk, isFalse);
    expect(phone.trouble, isNull);
    await phone.comeBack(after: const Duration(seconds: 1));
    expect(phone.wantsToAsk, isTrue);
  });

  test('a stranger stays outside', () async {
    final phone = _Phone()..owner.person = NativeUnlock.refused;
    phone.lock.begin();
    await phone.lock.unlock(_why);
    expect((phone.door, phone.trouble), (Door.closed, LockTrouble.refused));
    phone.owner.obstacle = const NativeException.unsupported();
    await phone.lock.unlock(_why);
    expect((phone.door, phone.trouble), (Door.closed, LockTrouble.failed));
    await phone.lock.openWithoutLock(_why);
    expect(phone.door, Door.closed);
  });

  test('there is one question at a time', () async {
    final phone = _Phone()..owner.person = null;
    phone.lock.begin();
    final asking = phone.lock.unlock(_why);
    await phone.lock.unlock(_why);
    expect(phone.owner.asked, hasLength(1));
    expect(phone.lock.state.value.isAsking, isTrue);
    phone.owner.answer(NativeUnlock.yes);
    await asking;
    expect(phone.door, Door.open);
  });

  group('when the question of the system is an app of its own', () {
    late _Phone phone;
    late Future<void> asking;

    /// The user was asked for the code there, for two minutes.
    Future<void> answer(NativeUnlock answer) async {
      phone = _Phone()..owner.person = null;
      phone.lock.begin();
      asking = phone.lock.unlock(_why);
      phone
        ..leave()
        ..pass(const Duration(minutes: 2));
      phone.owner.answer(answer);
      await asking;
    }

    test('the right code opens', () async {
      await answer(NativeUnlock.yes);
      expect(phone.door, Door.ajar);
      phone.pass(const Duration(milliseconds: 300));
      await phone.lock.returned();
      expect(phone.door, Door.open);
      // That was true for one return.
      await phone.comeBack(after: const Duration(minutes: 2));
      expect(phone.door, Door.closed);
    });

    test('a no is not followed by the same question', () async {
      await answer(NativeUnlock.cancelled);
      phone.pass(const Duration(milliseconds: 300));
      await phone.lock.returned();
      expect(phone.door, Door.closed);
      expect(phone.wantsToAsk, isFalse);
    });

    test('whoever does not come back at once is asked again', () async {
      await answer(NativeUnlock.yes);
      phone.pass(const Duration(hours: 1));
      await phone.lock.returned();
      expect(phone.door, Door.closed);
    });
  });

  test('only the last return counts', () async {
    final phone = _Phone(after: LockAfter.hour);
    await phone.open();
    phone
      ..leave()
      ..pass(const Duration(minutes: 1));
    final first = phone.lock.returned();
    phone.lock.left();
    await first;
    expect(phone.door, Door.ajar);
  });

  group('without a screen lock on the phone any more', () {
    late _Phone phone;

    setUp(() async {
      phone = _Phone();
      await phone.open();
      phone.owner.way = NativeLockKind.none;
      await phone.comeBack(after: const Duration(hours: 1));
      await phone.lock.unlock(_why);
    });

    test('it neither opens by itself nor stays closed for ever', () async {
      expect((phone.door, phone.trouble), (Door.closed, LockTrouble.noLock));
      await phone.lock.openWithoutLock(_why);
      expect(phone.door, Door.open);
      expect(phone.lock.isOn, isFalse);
    });

    test('a new one is asked for', () async {
      phone.owner.way = NativeLockKind.code;
      await phone.comeBack(after: const Duration(minutes: 1));
      expect(phone.wantsToAsk, isTrue);
      phone.owner.person = NativeUnlock.cancelled;
      await phone.lock.openWithoutLock(_why);
      expect(phone.door, Door.closed);
      expect(phone.lock.isOn, isTrue);
    });
  });

  test('turning it on or off needs the owner', () async {
    final phone = _Phone(isOn: false)..owner.person = NativeUnlock.refused;
    phone.lock.begin();
    await phone.lock.turn(isOn: true, reason: _why);
    expect(phone.lock.isOn, isFalse);
    phone.owner.person = NativeUnlock.yes;
    await phone.lock.turn(isOn: true, reason: _why);
    expect(phone.lock.isOn, isTrue);
    expect(phone.door, Door.open);
    phone.owner.person = NativeUnlock.cancelled;
    await phone.lock.turn(isOn: false, reason: _why);
    expect(phone.lock.isOn, isTrue);
    phone.owner.way = NativeLockKind.none;
    await phone.lock.turn(isOn: false, reason: _why);
    expect(phone.lock.isOn, isFalse);
  });

  group('leaving during the question that turns it off', () {
    late _Phone phone;
    late Future<void> asking;

    setUp(() async {
      phone = _Phone();
      await phone.open();
      phone.owner.person = null;
      asking = phone.lock.turn(isOn: false, reason: _why);
      phone.leave(isErrand: true);
    });

    for (final comesBackFirst in [true, false]) {
      final order = comesBackFirst ? 'after' : 'before';

      Future<void> stopTheQuestion() async {
        if (comesBackFirst) await phone.lock.returned();
        phone.owner.answer(NativeUnlock.cancelled);
        await asking;
        if (!comesBackFirst) await phone.lock.returned();
      }

      test('for long, with a no $order coming back', () async {
        phone.pass(const Duration(hours: 3));
        await stopTheQuestion();
        expect(phone.lock.isOn, isTrue);
        expect(phone.door, Door.closed);
      });

      test('for a moment, with a no $order coming back', () async {
        phone.pass(const Duration(seconds: 20));
        await stopTheQuestion();
        expect(phone.door, Door.open);
      });
    }

    test('nothing is shown before the answer', () async {
      phone.pass(const Duration(hours: 3));
      await phone.lock.returned();
      expect(phone.door, Door.ajar);
      phone.owner.answer(NativeUnlock.yes);
      await asking;
      expect(phone.door, Door.open);
    });
  });

  group('something that lasts', () {
    test('needs the owner, unless they were there just now', () async {
      final phone = _Phone();
      await phone.open();
      phone.clock.advance(const Duration(seconds: 59));
      expect(await phone.lock.confirm(_why), NativeUnlock.yes);
      expect(phone.owner.asked, hasLength(1));
      phone.clock.advance(const Duration(seconds: 1));
      phone.owner.person = NativeUnlock.refused;
      expect(await phone.lock.confirm(_why), NativeUnlock.refused);
      phone.owner.person = NativeUnlock.yes;
      expect(await phone.lock.confirm(_why), NativeUnlock.yes);
      expect(await phone.lock.confirm(_why), NativeUnlock.yes);
      expect(phone.owner.asked, hasLength(3));
    });

    test('needs them again after leaving, whatever the clock says', () async {
      final phone = _Phone(after: LockAfter.hour);
      await phone.open();
      await phone.comeBack(after: const Duration(seconds: 2));
      expect(phone.door, Door.open);
      phone.owner.person = NativeUnlock.cancelled;
      expect(await phone.lock.confirm(_why), NativeUnlock.cancelled);
      expect(phone.door, Door.open);
    });

    test(
      'needs them again after a minute, though the time was set back',
      () async {
        final phone = _Phone();
        await phone.open();
        phone.clock
          ..advance(const Duration(minutes: 20))
          ..jumpTo(phone.clock.now().subtract(const Duration(minutes: 20)));
        phone.owner.person = NativeUnlock.refused;
        expect(await phone.lock.confirm(_why), NativeUnlock.refused);
      },
    );

    test('needs nobody without the lock', () async {
      final phone = _Phone(isOn: false);
      expect(await phone.lock.confirm(_why), NativeUnlock.yes);
      expect(phone.owner.asked, isEmpty);
    });

    test('goes on when the question was a page of its own', () async {
      final phone = _Phone();
      await phone.open();
      phone.clock.advance(const Duration(minutes: 2));
      phone.owner.person = null;
      final answer = phone.lock.confirm(_why);
      phone
        ..leave()
        ..pass(const Duration(seconds: 20));
      phone.owner.answer(NativeUnlock.yes);
      expect(await answer, NativeUnlock.yes);
      await phone.lock.returned();
      expect(phone.door, Door.open);
    });
  });

  test('it cannot be turned on without a screen lock', () async {
    final phone = _Phone(isOn: false)..owner.way = NativeLockKind.none;
    phone.lock.begin();
    expect(
      await phone.lock.turn(isOn: true, reason: _why),
      NativeUnlock.noLock,
    );
    expect(phone.lock.isOn, isFalse);
  });

  test('deleting everything opens it', () async {
    final phone = _Phone();
    await phone.open();
    phone.leave();
    phone.preferences.reset();
    await pumpEventQueue();
    expect(phone.door, Door.open);
  });
}
