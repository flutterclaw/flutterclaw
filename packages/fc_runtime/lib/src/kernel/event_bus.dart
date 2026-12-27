import 'dart:async';

import 'package:logging/logging.dart';

import '../api/event.dart';

final Logger _log = Logger('fc.kernel.events');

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
        final build = _pending.removeAt(0);
        final RuntimeEvent event;
        try {
          event = build(_cursor + 1);
        } on Object catch (error, stack) {
          // Events of others wait behind it, and whoever emits right now is
          // often not the one it came from.
          _log.severe('An event could not be made', error, stack);
          continue;
        }
        _cursor++;
        _controller.add(event);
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

  /// Ends [stream]. Completes when every listener has seen that, which one that
  /// is paused may never do.
  Future<void> close() => _controller.close();
}
