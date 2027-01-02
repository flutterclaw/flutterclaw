import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/host.dart';
import '../kernel/kernel.dart';
import 'parts.dart';

final Logger _log = Logger('fc.engine.lease');

/// Holds the permission of the system to keep working, and gets it back after
/// the system took it away.
final class LeaseKeeper {
  LeaseKeeper(this._kernel, {this.kind = WorkKind.turn});

  final Kernel _kernel;
  final WorkKind kind;

  /// Called when the permission is lost, and when it is back.
  void Function({required bool isSuspended})? onChange;

  WorkLease? _lease;
  final Set<CancelToken> _guarded = {};
  bool _wasLost = false;

  /// Permissions in a row that ran out before anything was achieved with them.
  int _wasted = 0;

  bool get isHeld => _lease != null;

  /// Tells that the latest permission was put to use.
  void madeProgress() => _wasted = 0;

  /// Returns once the permission is there, which can take until the user opens
  /// the app. Throws a [CancelledException] when [cancel] fires first.
  Future<void> take(CancelToken cancel) async {
    var isWorthTrying = _wasted < 2 || _kernel.host.status.isForeground;
    while (_lease == null) {
      cancel.throwIfCancelled();
      if (isWorthTrying && await _acquire(cancel)) break;
      await _nextChance(cancel);
      isWorthTrying = true;
    }
    if (_wasLost) {
      _wasLost = false;
      onChange?.call(isSuspended: false);
    }
  }

  Future<bool> _acquire(CancelToken cancel) async {
    final request = _kernel.host.leases.acquire(kind);
    final WorkLease lease;
    try {
      lease = await cancel.race(request);
    } on CancelledException {
      // It may still be granted. Nobody would give it back then.
      unawaited(
        request.then(
          (late) => late.release(),
          onError: (Object _) {}, // It was refused, as good.
        ),
      );
      rethrow;
    } on Object catch (error) {
      _log.info('The system refused a work lease: ${error.runtimeType}');
      return false;
    }
    _lease = lease;
    unawaited(lease.expired.then((_) => _expired(lease)));
    return true;
  }

  void _expired(WorkLease lease) {
    if (!identical(_lease, lease)) return;
    _lease = null;
    _wasLost = true;
    _wasted++;
    unawaited(_giveBack(lease));
    onChange?.call(isSuspended: true);
    for (final token in [..._guarded]) {
      token.cancel('suspended');
    }
  }

  Future<void> _nextChance(CancelToken cancel) async {
    if (_kernel.host.status.isForeground) {
      return cancel.delay(_kernel.turns.timings.leaseRetry);
    }
    final chance = Completer<void>();
    void take() {
      if (!chance.isCompleted) chance.complete();
    }

    final status = _kernel.host.statusChanges.listen((status) {
      if (status.isForeground) take();
    });
    final wakes = _kernel.host.wakes.wakes.listen((_) => take());
    try {
      await cancel.race(chance.future);
    } finally {
      unawaited(status.cancel());
      unawaited(wakes.cancel());
    }
  }

  /// A token for work that must stop when the permission ends or [parent] is
  /// cancelled. Give it back with [unguard].
  CancelToken guard(CancelToken parent) {
    final token = parent.child();
    _guarded.add(token);
    if (_lease == null) token.cancel('suspended');
    return token;
  }

  void unguard(CancelToken token) {
    _guarded.remove(token);
    token.dispose();
  }

  /// Gives the permission back. Nobody waits for the system to take it: a call
  /// into the platform that hangs must not keep a session busy.
  void release() {
    final lease = _lease;
    _lease = null;
    if (lease != null) unawaited(_giveBack(lease));
  }

  static Future<void> _giveBack(WorkLease lease) async {
    try {
      await lease.release();
    } on Object catch (error, stack) {
      _log.warning('A work lease could not be released', error, stack);
    }
  }
}

/// Remembers whether a running turn only waits. The mark decides whether the end
/// of the process now counts as a crash. The work has to stop or go on either
/// way, so this never throws.
void markSuspended(
  Kernel kernel,
  String admissionId, {
  required bool isSuspended,
}) {
  try {
    kernel.store.admissions.setSuspended(admissionId, suspended: isSuspended);
  } on Object catch (error, stack) {
    _log.severe('A turn could not be marked as suspended', error, stack);
  }
}
