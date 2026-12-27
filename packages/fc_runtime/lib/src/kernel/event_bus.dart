import 'dart:async';

import '../api/event.dart';

/// Delivers runtime events synchronously and in order.
///
/// Emit only after the state the event talks about is on disk, and outside any
/// database transaction: listeners read the store.
final class EventBus {
  final StreamController<RuntimeEvent> _controller =
      StreamController<RuntimeEvent>.broadcast(sync: true);
  final List<RuntimeEvent Function(int cursor)> _pending = [];
  int _cursor = 0;
  bool _isDelivering = false;

  Stream<RuntimeEvent> get stream => _controller.stream;

  /// Cursor of the latest event.
  int get cursor => _cursor;

  /// Delivers the event [build] makes from its cursor.
  ///
  /// An event emitted by a listener is delivered after the current one has
  /// reached every listener, so all of them see the same order.
  void emit(RuntimeEvent Function(int cursor) build) {
    if (_controller.isClosed) return;
    _pending.add(build);
    if (_isDelivering) return;
    _isDelivering = true;
    try {
      while (_pending.isNotEmpty) {
        _controller.add(_pending.removeAt(0)(++_cursor));
      }
    } finally {
      _isDelivering = false;
    }
  }

  /// Completes when the turn of [admissionId] has ended. Call it before the
  /// turn can end, or check the admission first.
  Future<TurnCompleted> turnOf(String admissionId) => stream
      .where((event) => event is TurnCompleted)
      .cast<TurnCompleted>()
      .firstWhere((event) => event.admissionId == admissionId);

  Future<void> close() => _controller.close();
}
