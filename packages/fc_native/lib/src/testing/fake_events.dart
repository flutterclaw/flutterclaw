import 'dart:async';

/// Keeps what happens before somebody listens, like the native side does.
final class FakeEvents<T> {
  final List<T> _early = [];
  late final StreamController<T> _controller = StreamController<T>.broadcast(
    onListen: () {
      _early.forEach(_controller.add);
      _early.clear();
    },
  );

  Stream<T> get stream => _controller.stream;

  void add(T event) {
    if (_controller.hasListener) {
      _controller.add(event);
    } else {
      _early.add(event);
    }
  }
}
