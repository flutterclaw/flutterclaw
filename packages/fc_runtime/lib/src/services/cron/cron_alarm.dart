import 'dart:async';

import 'package:logging/logging.dart';

import '../../kernel/kernel.dart';

final Logger _log = Logger('fc.cron');

/// The only timer of the cron service, together with the only request to the
/// OS: the timer does not run while the process sleeps.
final class CronAlarm {
  CronAlarm(this._kernel, this._onDue);

  final Kernel _kernel;
  final void Function() _onDue;
  Timer? _timer;
  DateTime? _at;

  /// What the OS was asked for.
  DateTime? _wakeAt;

  /// Calls back at [at], replacing what was set before. Null turns it off.
  ///
  /// The OS is asked for the same moment, or for [wakeBy] if that comes first:
  /// a look that only a process that sleeps or has ended needs.
  void set(DateTime? at, {DateTime? wakeBy}) {
    if (at != _at || at != null && !(_timer?.isActive ?? false)) {
      _stop();
      _at = at;
      if (at != null) {
        final wait = at.difference(_kernel.now);
        _timer = Timer(wait.isNegative ? Duration.zero : wait, _onDue);
      }
    }
    final wakeAt = wakeBy != null && (at == null || wakeBy.isBefore(at))
        ? wakeBy
        : at;
    if (wakeAt == _wakeAt) return;
    _wakeAt = wakeAt;
    unawaited(_askHost(wakeAt));
  }

  Future<void> _askHost(DateTime? at) async {
    try {
      await _kernel.host.wakes.schedule(at, exact: false);
    } on Exception catch (error) {
      _log.warning('Could not ask to be woken: ${error.runtimeType}');
    }
  }

  /// Stops the timer. The OS still wakes the app.
  void cancel() {
    _stop();
    _wakeAt = null;
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _at = null;
  }
}
