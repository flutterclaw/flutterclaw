import 'package:fc_core/fc_core.dart';

/// A request that the server holds until something happens.
///
/// Its timeout is a timer, which stands still while the phone sleeps: a request
/// that died in a pocket would be waited for long after it could be answered.
final class HeldRequest {
  HeldRequest(this._clock);

  final Clock _clock;
  Duration _overdueAt = Duration.zero;
  CancelToken? _running;

  /// Runs [body], which should take no longer than [limit]. Null when [check]
  /// found that it had.
  Future<T?> run<T>(
    Duration limit,
    Future<T> Function(CancelToken cancel) body, {
    required CancelToken cancel,
  }) async {
    final running = _running = cancel.child();
    _overdueAt = _clock.elapsed() + limit;
    try {
      return await body(running);
    } on CancelledException {
      if (cancel.isCancelled || !running.isCancelled) rethrow;
      return null;
    } finally {
      if (identical(_running, running)) _running = null;
      running.dispose();
    }
  }

  /// Gives up a request that is overdue, and says whether there was one. The
  /// phone may have been asleep.
  bool check() {
    final running = _running;
    if (running == null || _clock.elapsed() <= _overdueAt) return false;
    running.cancel('overdue');
    return true;
  }
}
