import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

final Logger _log = Logger('fc.channels.lease');

/// Keeps the processor awake while messages are on their way in.
///
/// Without it the phone could fall asleep between a message and the end of the
/// short wait for the next part, and answer minutes later. All work that
/// overlaps shares one lease.
final class WorkGuard {
  WorkGuard(this._leases);

  final WorkLeases _leases;
  int _running = 0;
  Future<WorkLease?>? _lease;

  Future<T> during<T>(Future<T> Function() work) async {
    _running++;
    _lease ??= _acquire();
    try {
      return await work();
    } finally {
      if (--_running == 0) {
        final lease = _lease;
        _lease = null;
        lease?.then((held) => held?.release()).ignore();
      }
    }
  }

  /// Receiving works without a lease too, only slower while the screen is off.
  Future<WorkLease?> _acquire() async {
    try {
      return await _leases.acquire(WorkKind.transfer);
    } on Exception catch (error) {
      _log.info('No lease for incoming messages: ${error.runtimeType}');
      return null;
    }
  }
}
