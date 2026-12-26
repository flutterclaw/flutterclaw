import 'dart:async';

/// Batches a burst of updates into one callback per [window].
///
/// The first update of a burst is delivered at once, so streaming feels
/// immediate; the following ones are merged until the window ends. No timer
/// exists while nothing is pending, so an idle coalescer costs no energy.
final class Coalescer<T> {
  Coalescer({
    required this._window,
    required this._onFlush,
    required this._merge,
  });

  final void Function(T value) _onFlush;
  final T Function(T pending, T next) _merge;
  Duration _window;
  Timer? _timer;
  T? _pending;
  bool _hasPending = false;

  bool get hasPending => _hasPending;

  /// The new window applies from the next burst on.
  set window(Duration value) => _window = value;

  void add(T value) {
    if (_timer == null) {
      _timer = Timer(_window, _tick);
      _onFlush(value);
      return;
    }
    if (_hasPending) {
      _pending = _merge(_pending as T, value);
    } else {
      _pending = value;
      _hasPending = true;
    }
  }

  /// Delivers what is pending now. Call it before anything that must stay in
  /// order with the merged updates.
  void flush() {
    _timer?.cancel();
    _timer = null;
    _deliver();
  }

  void _tick() {
    _timer = null;
    if (_hasPending) {
      _timer = Timer(_window, _tick);
      _deliver();
    }
  }

  void _deliver() {
    if (!_hasPending) return;
    final value = _pending as T;
    _pending = null;
    _hasPending = false;
    _onFlush(value);
  }

  /// Drops what is pending and stops the timer.
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _hasPending = false;
  }
}
