import 'dart:async';

/// A value that changes over time.
abstract interface class Live<T> {
  T get value;

  /// Emits every new value. The current one is not repeated to new listeners.
  Stream<T> get changes;
}

/// The writable side of a [Live].
final class LiveValue<T> implements Live<T> {
  LiveValue(this._value);

  T _value;
  final StreamController<T> _changes = StreamController.broadcast();

  @override
  T get value => _value;

  /// Does nothing when [next] equals the current value.
  set value(T next) {
    if (_value == next) return;
    _value = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  @override
  Stream<T> get changes => _changes.stream;

  void close() => unawaited(_changes.close());
}
