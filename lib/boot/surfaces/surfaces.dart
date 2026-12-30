import 'dart:async';

import 'package:fc_client/fc_client.dart' show Fleet, Live, MachineKind;
import 'package:fc_native/fc_native.dart' show NativeException, NativeSystem;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:logging/logging.dart';

import '../../host/work/standby.dart' show Standby;
import 'surface_maker.dart';
import 'watching.dart';

final Logger _log = Logger('app.surfaces');

/// Keeps the home screen, the share sheet and the assistant of the phone up to
/// date. They cost battery, so they hear only of what really changed, and of
/// several changes in a row together.
final class Surfaces {
  Surfaces(
    this._system, {
    required this._fleet,
    required this._maker,
    required this._waiting,
    required this._also,
    required this._setStandby,
    required this._isAndroid,
  });

  /// From a change until it is shown.
  static const Duration pause = Duration(seconds: 3);

  final NativeSystem _system;
  final Fleet _fleet;
  final SurfaceMaker _maker;

  /// What waits for an answer of the user.
  final Live<List<Object>> _waiting;

  /// Settings and names that show there too.
  final List<Live<Object?>> _also;

  /// For what the phone shows while its agents answer in the background.
  final void Function(Standby? standby) _setStandby;
  final bool _isAndroid;

  final List<StreamSubscription<Object?>> _listening = [];
  WatchMachines? _machines;
  bool _isAttentive = false;
  Timer? _pending;
  Shown? _shown;

  void start() {
    _machines = WatchMachines(
      _fleet,
      of: (machine) => [
        machine.agents.all,
        // Whoever listens makes the machine ask for them.
        if (_isAttentive || machine.kind == MachineKind.phone)
          ?machine.routines?.all,
      ],
      onChange: _later,
    );
    for (final live in [_waiting, ..._also]) {
      _listening.add(live.changes.listen((_) => _later()));
    }
    _later();
  }

  /// Whether the user is here. When they leave, the system may stop the app
  /// before the [pause] is over.
  set isAttentive(bool value) {
    if (value == _isAttentive) return;
    _isAttentive = value;
    _machines?.review();
    if (!value && _pending != null) _show();
  }

  void _later() => _pending ??= Timer(pause, _show);

  void _show() {
    _pending?.cancel();
    _pending = null;
    final next = _maker.make(waiting: _waiting.value.length);
    if (next == null) return;
    final last = _shown;
    _shown = next;
    if (next.standby != last?.standby) _setStandby(next.standby);
    if (next.widget != last?.widget) {
      _tell(() => _system.updateWidget(next.widget));
    }
    if (!listEquals(next.shortcuts, last?.shortcuts)) {
      _tell(() => _system.setShortcuts(next.shortcuts));
    }
    if (_isAndroid) return;
    if (!listEquals(next.agents, last?.agents) ||
        !listEquals(next.routines, last?.routines)) {
      _tell(() => _system.setDirectory(next.agents, next.routines));
    }
  }

  static void _tell(Future<void> Function() call) => unawaited(
    call().onError<NativeException>(
      (error, _) => _log.info('Not shown: ${error.code.name}'),
    ),
  );

  Future<void> close() async {
    _pending?.cancel();
    await _machines?.close();
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
