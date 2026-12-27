import 'dart:async';

import 'package:fc_native/fc_native.dart'
    show
        NativeException,
        NativeSandbox,
        SandboxChanged,
        SandboxEvent,
        SandboxInstallProgress,
        SandboxOutput,
        SandboxPhase,
        SandboxStatus;
import 'package:logging/logging.dart';

final Logger _log = Logger('host.sandbox');

/// What is known about the Linux system of the phone, for those who run
/// commands in it and those who install it.
final class SandboxWatch {
  SandboxWatch(this.sandbox) {
    _events = sandbox.events.listen(
      _take,
      onError: (Object error) => _log.warning('No news of Linux: $error'),
    );
    unawaited(refresh());
  }

  final NativeSandbox sandbox;
  late final StreamSubscription<SandboxEvent> _events;
  final StreamController<SandboxEvent> _news = StreamController.broadcast(
    sync: true,
  );
  final Map<String, void Function(List<int> bytes)> _readers = {};
  Future<void>? _refreshing;
  bool _isStale = false;

  /// Null until the phone has answered for the first time, which can take a
  /// while: it counts what lies on the disk.
  SandboxStatus? status;
  bool _isUsable = false;

  /// Whether commands can run. A system that is replaced by a newer one can be
  /// used until the new one is ready.
  bool get isUsable => _isUsable;

  /// Changes and progress, after [status] has followed.
  Stream<SandboxEvent> get news => _news.stream;

  /// Sends what the command [id] prints to [reader].
  void read(String id, void Function(List<int> bytes) reader) =>
      _readers[id] = reader;

  void stopReading(String id) => _readers.remove(id);

  /// Completes with the state from after this call.
  Future<void> refresh() {
    _isStale = true;
    return _refreshing ??= _refresh();
  }

  Future<void> _refresh() async {
    while (_isStale) {
      _isStale = false;
      try {
        final status = await sandbox.status();
        if (!_isStale && !_news.isClosed) _take(SandboxChanged(status: status));
      } on NativeException catch (error) {
        _log.warning('The state of Linux is not known: $error');
      }
    }
    _refreshing = null;
  }

  void _take(SandboxEvent event) {
    switch (event) {
      case SandboxOutput(:final id, :final bytes):
        _readers[id]?.call(bytes);
      case SandboxChanged(:final status):
        this.status = status;
        _isUsable = switch (status.phase) {
          SandboxPhase.ready || SandboxPhase.outdated => true,
          SandboxPhase.installing => _isUsable,
          SandboxPhase.missing ||
          SandboxPhase.broken ||
          SandboxPhase.unsupported => false,
        };
        _news.add(event);
      case SandboxInstallProgress():
        _news.add(event);
    }
  }

  Future<void> close() async {
    _readers.clear();
    await _events.cancel();
    await _news.close();
  }
}
