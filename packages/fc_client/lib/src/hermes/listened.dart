import 'dart:async';

import '../api/live.dart';

/// A [Live] that knows whether anybody listens, so that what nobody looks at
/// is neither loaded nor followed.
final class ListenedValue<T> implements Live<T> {
  ListenedValue(this._value, {this._onListen, this._onIdle}) {
    _changes = StreamController<T>.broadcast(
      onListen: () => _onListen?.call(),
      onCancel: () => _onIdle?.call(),
    );
  }

  final void Function()? _onListen;
  final void Function()? _onIdle;
  late final StreamController<T> _changes;
  T _value;

  @override
  T get value => _value;

  /// Does nothing when [next] equals the current value.
  set value(T next) {
    if (_value == next) return;
    _value = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  bool get hasListener => _changes.hasListener;

  @override
  Stream<T> get changes => _changes.stream;

  void close() => unawaited(_changes.close());
}
