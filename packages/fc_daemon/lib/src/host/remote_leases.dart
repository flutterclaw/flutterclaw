import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

import '../isolate/remote.dart';
import '../isolate/remote_work.dart';

enum _LeaseState { granted, expired }

/// Keeps the phone awake from another isolate.
final class RemoteLeases implements WorkLeases {
  const RemoteLeases(this._host);

  final Remote<HostServices> _host;

  @override
  Future<WorkLease> acquire(WorkKind kind) {
    final lease = _Lease();
    final granted = Completer<WorkLease>();
    lease._holding = _host
        .watch(_hold(kind))
        .listen(
          (state) {
            switch (state) {
              case _LeaseState.granted:
                granted.complete(lease);
              case _LeaseState.expired:
                lease._expire();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!granted.isCompleted) granted.completeError(error, stack);
            lease._expire();
          },
          onDone: () {
            if (!granted.isCompleted) granted.completeError(const RemoteGone());
            lease._expire();
          },
        );
    return granted.future;
  }

  static Stream<Object> Function(HostServices host) _hold(WorkKind kind) =>
      (host) => cancellable((cancel, emit) async {
        final lease = await host.leases.acquire(kind);
        try {
          emit(_LeaseState.granted);
          await Future.any([lease.expired, cancel.whenCancelled]);
          // The runtime saves its work first, then lets go.
          if (!cancel.isCancelled) emit(_LeaseState.expired);
          await cancel.whenCancelled;
        } finally {
          await lease.release();
        }
      });
}

final class _Lease implements WorkLease {
  late final StreamSubscription<Object> _holding;
  final Completer<void> _expired = Completer();

  void _expire() {
    if (!_expired.isCompleted) _expired.complete();
  }

  @override
  Future<void> get expired => _expired.future;

  @override
  Future<void> release() => _holding.cancel();
}
