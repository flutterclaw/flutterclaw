import 'dart:async';

/// Runs asynchronous critical sections one at a time, in call order.
final class Mutex {
  Future<void> _tail = Future.value();
  int _waiting = 0;

  /// Whether a section is running or queued.
  bool get isBusy => _waiting > 0;

  Future<T> run<T>(FutureOr<T> Function() section) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    _waiting++;
    await previous;
    try {
      return await section();
    } finally {
      _waiting--;
      done.complete();
    }
  }
}

/// Limits how many asynchronous sections run at once, first come first served.
final class Semaphore {
  Semaphore(this._permits) : assert(_permits > 0, 'At least one permit');

  int _permits;
  int _held = 0;
  final List<Completer<void>> _queue = [];

  int get held => _held;

  /// Changes the limit. Lowering it never interrupts running sections.
  set permits(int value) {
    _permits = value < 1 ? 1 : value;
    _pump();
  }

  Future<T> run<T>(FutureOr<T> Function() section) async {
    if (_held >= _permits || _queue.isNotEmpty) {
      final turn = Completer<void>();
      _queue.add(turn);
      _pump();
      await turn.future;
    } else {
      _held++;
    }
    try {
      return await section();
    } finally {
      _held--;
      _pump();
    }
  }

  void _pump() {
    while (_held < _permits && _queue.isNotEmpty) {
      _held++;
      _queue.removeAt(0).complete();
    }
  }
}
