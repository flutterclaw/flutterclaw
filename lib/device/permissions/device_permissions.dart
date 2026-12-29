import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';
import 'permission_source.dart';

final _log = Logger('phone.permissions');

/// The latest known state of every permission.
///
/// An ability without a source has no permission of the system and is always
/// granted. One with a source is [PermissionState.notAsked] until it was read.
final class DevicePermissions {
  DevicePermissions({
    required this._sources,
    required this._isOnScreen,
    required this._onChange,
    this._answerLimit = const Duration(minutes: 2),
    this._checkLimit = const Duration(seconds: 10),
  });

  final Map<PhoneAbility, PermissionSource> _sources;
  final bool Function() _isOnScreen;
  final void Function() _onChange;

  /// Some plugins never answer when Android takes a question back. Without a
  /// limit no other permission could be asked for afterwards.
  final Duration _answerLimit;
  final Duration _checkLimit;

  final _known = <PhoneAbility, PermissionState>{};
  final _knownSwitches = <PhoneAbility, SwitchState?>{};

  /// Refusals that this run heard of. Some systems answer a later check as if
  /// nobody had been asked.
  final _refused = <PhoneAbility>{};

  /// Counts requests, so that a check that started before one does not put back
  /// what was true then.
  final _generation = <PhoneAbility, int>{};

  /// The system shows one question at a time, and most plugins fail a second.
  final _asking = Mutex();

  Future<void>? _refreshing;
  bool _again = false;

  PermissionState of(PhoneAbility ability) => _sources.containsKey(ability)
      ? _known[ability] ?? PermissionState.notAsked
      : PermissionState.granted;

  SwitchState? switchOf(PhoneAbility ability) => _knownSwitches[ability];

  /// Reads every permission again. Calls that arrive while it runs make it run
  /// once more, and end with it.
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) {
      _again = true;
      return running;
    }
    return _refreshing = _readAll();
  }

  Future<void> _readAll() async {
    try {
      do {
        _again = false;
        await Future.wait([
          for (final ability in _sources.keys) _read(ability),
        ]);
      } while (_again);
    } finally {
      _refreshing = null;
    }
  }

  Future<void> _read(PhoneAbility ability) async {
    final generation = _generation[ability] ?? 0;
    try {
      var state = await _sources[ability]!.check().timeout(_checkLimit);
      if (generation != (_generation[ability] ?? 0)) return;
      if (state == PermissionState.notAsked && _refused.contains(ability)) {
        state = PermissionState.denied;
      }
      if (state == PermissionState.granted ||
          state == PermissionState.limited) {
        _refused.remove(ability);
      }
      _set(ability, state);
    } on Object catch (error) {
      _log.warning('check ${ability.name}: ${kindOf(error)}');
    }
  }

  /// Asks the system if the app is on screen and there may be a question left.
  Future<PermissionState> request(PhoneAbility ability) async {
    final source = _sources[ability];
    if (source == null) return PermissionState.granted;
    return _asking.run(() async {
      if (of(ability) == PermissionState.granted || !_isOnScreen()) {
        return of(ability);
      }
      _generation[ability] = (_generation[ability] ?? 0) + 1;
      var isAnswered = true;
      try {
        final state = await source.request().timeout(_answerLimit);
        // A switch is read as it is, however often the user was there before.
        if (state == PermissionState.denied && source.switchState == null) {
          _refused.add(ability);
        } else {
          _refused.remove(ability);
        }
        _set(ability, state);
      } on PhoneUnavailable {
        rethrow;
      } on PhoneFailed {
        rethrow;
      } on Object catch (error) {
        _log.warning('request ${ability.name}: ${kindOf(error)}');
        isAnswered = false;
      } finally {
        _generation[ability] = _generation[ability]! + 1;
      }
      // The user may have decided although the plugin did not say so.
      if (!isAnswered) await _read(ability);
      return of(ability);
    });
  }

  void _set(PhoneAbility ability, PermissionState state) {
    final before = (of(ability), _knownSwitches[ability]);
    _known[ability] = state;
    _knownSwitches[ability] = _sources[ability]!.switchState;
    if ((state, _knownSwitches[ability]) != before) _onChange();
  }
}
