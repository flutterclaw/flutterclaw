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

  /// Calls back at [at], replacing what was set before. Null turns it off.
  void set(DateTime? at) {
    final hasMoved = at != _at;
    if (!hasMoved && (at == null || (_timer?.isActive ?? false))) return;
    cancel();
    _at = at;
    if (at != null) {
      final wait = at.difference(_kernel.now);
      _timer = Timer(wait.isNegative ? Duration.zero : wait, _onDue);
    }
    if (hasMoved) unawaited(_askHost(at));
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
    _timer?.cancel();
    _timer = null;
    _at = null;
  }
}
