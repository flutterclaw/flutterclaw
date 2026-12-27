import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_native/fc_native.dart'
    show
        NativeAbsence,
        NativeCover,
        NativeException,
        NativeLock,
        NativeLockKind,
        NativeUnlock;
import 'package:flutter/foundation.dart' show immutable;
import 'package:logging/logging.dart';

import '../state/preferences.dart';

export 'package:fc_native/fc_native.dart' show NativeLockKind, NativeUnlock;

final Logger _log = Logger('app.lock');

enum Door {
  open,

  /// The app is away, or is just coming back and nobody has looked for how long.
  /// Nothing is shown, and nobody is asked.
  ajar,

  /// Opens for the owner of the phone.
  closed,
}

/// Why the door is still closed after somebody was asked.
enum LockTrouble {
  refused,

  /// The phone has no screen lock any more, so nobody can be recognized.
  noLock,

  /// The phone could not ask.
  failed,
}

@immutable
final class DoorState {
  const DoorState(
    this.door, {
    this.trouble,
    this.isAsking = false,
    this.wantsToAsk = false,
  });

  final Door door;
  final LockTrouble? trouble;

  /// The question of the system is on the screen.
  final bool isAsking;

  /// The user has just arrived and need not press a button first.
  final bool wantsToAsk;

  @override
  bool operator ==(Object other) =>
      other is DoorState &&
      other.door == door &&
      other.trouble == trouble &&
      other.isAsking == isAsking &&
      other.wantsToAsk == wantsToAsk;

  @override
  int get hashCode => Object.hash(door, trouble, isAsking, wantsToAsk);
}

/// The door of the app, for somebody who gets the unlocked phone in the hand. It
/// is a door in the interface and no encryption: nothing depends on a secret, and
/// the agents go on behind it.
///
/// Knows neither the window nor its life. Whoever does calls [begin], [left] and
/// [returned], shows [state], and asks when it [DoorState.wantsToAsk].
final class AppLock {
  /// [setUpScreenLock] opens the page of the system for it. Null on iOS, which has
  /// no way there.
  AppLock(this._phone, this._preferences, {this.setUpScreenLock}) {
    // Everything was deleted, and there is nothing to protect.
    _preferences.isLocked.changes.listen((isOn) {
      if (!isOn) _become(const DoorState(Door.open));
    });
  }

  /// A visit to the camera, a picker or the browser that the app has opened may
  /// last this long, whatever the user has chosen. Enough for a sign-in with a
  /// code from a mail.
  static const Duration errand = Duration(minutes: 5);

  /// On some phones the question of the system is an app of its own. Whoever comes
  /// back from there this soon after the answer was nowhere else.
  static const Duration _wayBack = Duration(seconds: 10);

  final NativeLock _phone;
  final Preferences _preferences;
  final Future<void> Function()? setUpScreenLock;

  late final LiveValue<DoorState> _state = LiveValue(
    DoorState(isOn ? Door.closed : Door.open),
  );
  Live<DoorState> get state => _state;

  bool get isOn => _preferences.isLocked.value;
  bool get isOpen => _state.value.door == Door.open;

  bool _isAway = false;
  bool _isAsking = false;

  /// Counts comings and goings, so that a late answer is not taken for a new one.
  int _visit = 0;

  /// How long the app had been away when the system got its answer, and whether
  /// that was a yes.
  ({Duration time, bool isOwner})? _answered;

  /// Completes when the content can be seen.
  Future<void> get opened async {
    if (!isOpen) {
      await _state.changes.firstWhere((state) => state.door == Door.open);
    }
  }

  /// The first look at the app since its process began.
  void begin() {
    if (isOn) _close();
  }

  /// The app is not on the screen any more.
  void left() {
    _visit++;
    _isAway = true;
    _answered = null;
    if (isOn && isOpen) _become(const DoorState(Door.ajar));
  }

  /// The app is on the screen again. Completes when it is decided what that shows.
  Future<void> returned() async {
    _visit++;
    _isAway = false;
    // The answer decides.
    if (!_isAsking) await _decide();
  }

  Future<void> _decide() async {
    if (!isOn || isOpen) return;
    final visit = _visit;
    final absence = await _absence();
    if (visit != _visit || _isAsking) return;
    final answered = _answered;
    _answered = null;
    final comesFromQuestion =
        answered != null &&
        absence != null &&
        absence.time - answered.time < _wayBack;
    switch (_state.value.door) {
      case Door.open:
        break;
      case Door.ajar:
        final isShort = absence != null && _isShort(absence);
        comesFromQuestion && answered.isOwner || isShort
            ? _become(const DoorState(Door.open))
            : _close();
      case Door.closed:
        // Somebody who has just said no is not asked again.
        if (!comesFromQuestion) _close(_state.value.trouble);
    }
  }

  bool _isShort(NativeAbsence absence) {
    final chosen = _preferences.lockAfter.value.time;
    final limit = absence.isErrand && chosen < errand ? errand : chosen;
    return !absence.time.isNegative && absence.time < limit;
  }

  /// Asks who is there. [reason] is shown by the system.
  Future<void> unlock(String reason) async {
    if (_isAsking || _state.value.door != Door.closed) return;
    _become(
      DoorState(Door.closed, trouble: _state.value.trouble, isAsking: true),
    );
    final answer = await _ask(reason);
    _become(switch (answer) {
      NativeUnlock.yes => DoorState(_isAway ? Door.ajar : Door.open),
      NativeUnlock.cancelled => const DoorState(Door.closed),
      NativeUnlock.refused => const DoorState(
        Door.closed,
        trouble: LockTrouble.refused,
      ),
      NativeUnlock.noLock => const DoorState(
        Door.closed,
        trouble: LockTrouble.noLock,
      ),
      null => const DoorState(Door.closed, trouble: LockTrouble.failed),
    });
  }

  /// The user has read that the phone has no screen lock any more, and opens the
  /// app without one. Whoever took the lock away knew its code, which would have
  /// opened this door as well. Asks if there is a lock after all.
  Future<void> openWithoutLock(String reason) async {
    if (_state.value.trouble != LockTrouble.noLock) return;
    if (await kind() != NativeLockKind.none) return unlock(reason);
    _preferences.isLocked.value = false;
    _become(const DoorState(Door.open));
  }

  /// Turns the lock on or off, for which the user has to prove who they are. Null
  /// when the phone could not ask.
  Future<NativeUnlock?> turn({
    required bool isOn,
    required String reason,
  }) async {
    if (_isAsking || !isOpen) return NativeUnlock.cancelled;
    final answer = await _ask(reason);
    // Without a screen lock there is nothing left to turn off.
    if (answer == NativeUnlock.yes || answer == NativeUnlock.noLock && !isOn) {
      _preferences.isLocked.value = isOn;
    }
    if (_isAway) {
      if (this.isOn) _become(const DoorState(Door.ajar));
    } else if (_state.value.door == Door.ajar) {
      this.isOn ? await _decide() : _become(const DoorState(Door.open));
    }
    return answer;
  }

  Future<NativeUnlock?> _ask(String reason) async {
    _isAsking = true;
    NativeUnlock? answer;
    try {
      answer = await _phone.unlock(title: 'FlutterClaw', reason: reason);
    } on NativeException catch (error) {
      _log.warning('Nobody was asked: ${error.code.name}');
    }
    if (_isAway) {
      final absence = await _absence();
      if (_isAway && absence != null) {
        _answered = (time: absence.time, isOwner: answer == NativeUnlock.yes);
      }
    }
    _isAsking = false;
    return answer;
  }

  /// How the phone recognizes its owner.
  Future<NativeLockKind> kind() async {
    try {
      return await _phone.kind();
    } on NativeException catch (error) {
      _log.warning('The kind of lock is not known: ${error.code.name}');
      return NativeLockKind.other;
    }
  }

  Future<NativeAbsence?> _absence() async {
    try {
      return await _phone.absence();
    } on NativeException catch (error) {
      // Counts as a long one.
      _log.warning('Away for how long? ${error.code.name}');
      return null;
    }
  }

  void _close([LockTrouble? trouble]) =>
      _become(DoorState(Door.closed, trouble: trouble, wantsToAsk: true));

  void _become(DoorState next) {
    if (next.door != _state.value.door) {
      _log.info('The door is ${next.door.name}');
    }
    _state.value = next;
  }

  /// What the system shows in place of the window while the app is away. Null ends
  /// it.
  Future<void> cover(NativeCover? cover) =>
      _wish('Not covered', () => _phone.setCover(cover));

  /// What is drawn now may be seen.
  Future<void> reveal() => _wish('Still covered', _phone.reveal);

  static Future<void> _wish(
    String failure,
    Future<void> Function() call,
  ) async {
    try {
      await call();
    } on NativeException catch (error) {
      _log.warning('$failure: ${error.code.name}');
    }
  }
}

extension on NativeAbsence {
  Duration get time => Duration(milliseconds: millis);
}
