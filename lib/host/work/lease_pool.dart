import 'dart:async';

import 'package:fc_core/fc_core.dart' show randomHex;
import 'package:fc_native/fc_native.dart'
    show
        NativeErrorCode,
        NativeException,
        NativeLease,
        NativeLeaseKind,
        NativeSystem;
import 'package:fc_runtime/fc_runtime.dart'
    show WorkKind, WorkLease, WorkLeases;
import 'package:logging/logging.dart';

import '../host_failure.dart';

final Logger _log = Logger('host.leases');

/// Time to work while the app is not on the screen.
///
/// The native side ends every lease after [limit], whatever happens to this
/// isolate, so nothing that breaks here can keep the phone awake for longer.
/// Work that takes longer is renewed from here, up to a limit of its own.
final class LeasePool implements WorkLeases {
  LeasePool(
    this._system, {
    required this._costsNothing,
    required this._wasJustTouched,
    required this._title,
  });

  static const Duration limit = Duration(minutes: 10);

  /// Leaves room for a renewal that is late, because timers do not run while
  /// the processor sleeps for a moment.
  static const Duration renewal = Duration(minutes: 4);

  /// iOS ends work it was promised progress of when nothing moves.
  static const Duration pulse = Duration(seconds: 15);

  static int _renewalsOf(WorkKind kind) => switch (kind) {
    WorkKind.turn || WorkKind.toolProcess => 15,
    WorkKind.transfer => 8,
  };

  final NativeSystem _system;

  /// True while the screen is on anyway or the phone charges.
  final bool Function() _costsNothing;

  /// Whether the user has touched the app so recently that new work is what
  /// they asked for. Always false on Android, which does not care.
  final bool Function() _wasJustTouched;
  final String Function() _title;

  /// Leases of a process that died must not be taken for ours.
  final String _run = randomHex(4);
  final Map<String, PhoneLease> _held = {};
  Timer? _renewing;
  Timer? _pulsing;
  int _count = 0;
  bool _isClosed = false;

  /// Called when the first lease for work was taken, and when the last one
  /// ended.
  void Function()? onBusyChanged;

  bool _wasBusy = false;

  /// An agent works, or a transfer runs.
  bool get isBusy => _held.values.any((lease) => !lease._isBrief);

  @override
  Future<PhoneLease> acquire(WorkKind kind) => _take(
    kind,
    isUserStarted: kind == WorkKind.turn && _wasJustTouched(),
    limit: limit,
  );

  /// For what the user has asked for with a tap just now, so that iOS lets it go
  /// on after they have left the app.
  Future<PhoneLease> start(WorkKind kind) =>
      _take(kind, isUserStarted: _wasJustTouched(), limit: limit);

  /// Bridges a gap: something woke the app, and the part that has to do with it
  /// takes a lease of its own in a moment. Never renewed.
  Future<PhoneLease> hold(Duration atMost) => _take(
    WorkKind.transfer,
    isUserStarted: false,
    limit: atMost,
    isBrief: true,
  );

  Future<PhoneLease> _take(
    WorkKind kind, {
    required bool isUserStarted,
    required Duration limit,
    bool isBrief = false,
  }) async {
    if (_isClosed) {
      throw const HostFailure(NativeErrorCode.cancelled, 'The app is closing');
    }
    final lease = PhoneLease._(
      this,
      '$_run-${kind.name}-${++_count}',
      kind,
      isUserStarted: isUserStarted,
      isBrief: isBrief,
    );
    // Before the answer: it can end before we hear that it began.
    _held[lease._id] = lease;
    _review();
    try {
      await lease._send(() => _system.acquireLease(_order(lease, limit)));
    } on NativeException catch (error, stack) {
      _drop(lease);
      Error.throwWithStackTrace(HostFailure.of(error), stack);
    }
    return lease;
  }

  NativeLease _order(PhoneLease lease, Duration limit, {bool isNew = true}) =>
      NativeLease(
        id: lease._id,
        kind: switch (lease.kind) {
          WorkKind.turn => NativeLeaseKind.turn,
          WorkKind.toolProcess => NativeLeaseKind.toolProcess,
          WorkKind.transfer => NativeLeaseKind.transfer,
        },
        limitSeconds: limit.inSeconds,
        title: _title(),
        subtitle: '',
        // Only the first request may ask iOS for more time.
        isUserStarted: lease._isUserStarted && isNew,
      );

  /// The system took a lease back.
  void expired(String id) {
    if (_held[id] case final lease?) _expire(lease);
  }

  /// Ends all work, because the user or the system stopped it.
  void expireAll() => _held.values.toList().forEach(_expire);

  /// Shows what the work does now where iOS shows it, and keeps iOS from
  /// thinking that it hangs. A [total] of 0 is unknown.
  void report({int done = 0, int total = 0, String step = ''}) {
    for (final lease in _held.values) {
      _report(lease, done: done, total: total, step: step);
    }
  }

  Future<void> close() async {
    _isClosed = true;
    await [for (final lease in _held.values.toList()) lease.release()].wait;
  }

  void _expire(PhoneLease lease) {
    _drop(lease);
    lease._end();
    // The native side forgets it too, in case it was us who gave up.
    unawaited(lease._send(() => _system.releaseLease(lease._id)).ignored);
  }

  void _drop(PhoneLease lease) {
    if (_held.remove(lease._id) != null) _review();
  }

  void _review() {
    final isBusy = this.isBusy;
    _renewing = _timer(_renewing, renewal, _renew, isOn: isBusy);
    _pulsing = _timer(
      _pulsing,
      pulse,
      report,
      isOn: _held.values.any((lease) => lease._isUserStarted),
    );
    if (isBusy == _wasBusy) return;
    _wasBusy = isBusy;
    onBusyChanged?.call();
  }

  static Timer? _timer(
    Timer? timer,
    Duration period,
    void Function() tick, {
    required bool isOn,
  }) {
    if (isOn) return timer ?? Timer.periodic(period, (_) => tick());
    timer?.cancel();
    return null;
  }

  void _renew() {
    final isFree = _costsNothing();
    for (final lease in _held.values.toList()) {
      if (lease._isBrief) continue;
      lease._renewals = isFree ? 0 : lease._renewals + 1;
      if (lease._renewals > _renewalsOf(lease.kind)) {
        _log.warning('A lease for a ${lease.kind.name} lasts too long');
        _expire(lease);
        continue;
      }
      unawaited(
        lease
            ._send(
              () => _system.acquireLease(_order(lease, limit, isNew: false)),
            )
            .onError<NativeException>((error, _) {
              _log.warning('A lease could not be renewed: $error');
              if (_held.containsKey(lease._id)) _expire(lease);
            }),
      );
    }
  }

  void _report(
    PhoneLease lease, {
    int done = 0,
    int total = 0,
    String step = '',
  }) {
    if (!lease._isUserStarted) return;
    unawaited(
      _tell(
        () => _system.reportProgress(
          lease._id,
          done: done,
          total: total,
          subtitle: step,
        ),
      ),
    );
  }

  static Future<void> _tell(Future<void> Function() call) => call().ignored;
}

/// See [WorkLease].
final class PhoneLease implements WorkLease {
  PhoneLease._(
    this._pool,
    this._id,
    this.kind, {
    required this._isUserStarted,
    required this._isBrief,
  });

  final LeasePool _pool;
  final String _id;
  final WorkKind kind;
  final bool _isUserStarted;
  final bool _isBrief;
  final Completer<void> _expired = Completer();
  Future<void> _last = Future.value();
  int _renewals = 0;
  Future<void>? _releasing;

  @override
  Future<void> get expired => _expired.future;

  void _end() {
    if (!_expired.isCompleted) _expired.complete();
  }

  /// How far the work is, where iOS shows it.
  void report(double done) =>
      _pool._report(this, done: (done * 100).round(), total: 100);

  /// Never fails: the native side ends the lease by itself later.
  @override
  Future<void> release() => _releasing ??= () {
    _pool._drop(this);
    return _send(() => _pool._system.releaseLease(_id)).ignored;
  }();

  /// One call after the other, so that a release cannot overtake the request.
  Future<void> _send(Future<void> Function() call) {
    final next = _last.then((_) => call());
    _last = next.then((_) {}, onError: (_) {});
    return next;
  }
}

extension on Future<void> {
  /// For wishes: what the phone thinks of them changes nothing.
  Future<void> get ignored => onError<NativeException>(
    (error, _) => _log.info('A lease could not be changed: $error'),
  );
}
