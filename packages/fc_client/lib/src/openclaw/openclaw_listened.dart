import 'dart:async';

import '../api/live.dart';

/// A value that is kept up to date only while somebody listens to it.
final class ListenedValue<T> implements Live<T> {
  ListenedValue(
    this._value, {
    required this._onListen,
    required this._onCancel,
  });

  T _value;
  final void Function() _onListen;
  final void Function() _onCancel;
  late final StreamController<T> _changes = StreamController.broadcast(
    onListen: _onListen,
    onCancel: _onCancel,
  );

  bool get hasListener => _changes.hasListener;

  @override
  T get value => _value;

  set value(T next) {
    if (_value == next) return;
    _value = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  @override
  Stream<T> get changes => _changes.stream;

  void close() => unawaited(_changes.close());
}
