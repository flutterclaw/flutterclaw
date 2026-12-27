import 'dart:async';

/// A broadcast stream that keeps what happened before anybody listened, and
/// gives it to the first listener. The phone can wake the app, or open it, long
/// before the part that cares has started.
final class KeptEvents<T extends Object> {
  KeptEvents({this.capacity = 100});

  /// The oldest go first when there are more.
  final int capacity;
  final List<T> _early = [];
  Completer<void>? _listened;

  late final StreamController<T> _events = StreamController.broadcast(
    onListen: () {
      _early.forEach(_events.add);
      _early.clear();
      _listened?.complete();
      _listened = null;
    },
  );

  Stream<T> get stream => _events.stream;

  bool get hasListener => _events.hasListener;

  /// Completes when somebody listens, or when nobody will.
  Future<void> get listened =>
      hasListener ? Future.value() : (_listened ??= Completer()).future;

  void add(T event) {
    if (_events.isClosed) return;
    if (hasListener) return _events.add(event);
    if (_early.length == capacity) _early.removeAt(0);
    _early.add(event);
  }

  void close() {
    _early.clear();
    _listened?.complete();
    _listened = null;
    unawaited(_events.close());
  }
}
