import 'dart:async';

import 'package:flutter/services.dart';

import 'native_exception.dart';

/// One stream for everybody, connected to the platform only while somebody
/// listens. The native side watches nothing in between and gives its events to
/// the newest listener alone, so there must never be two.
///
/// Silent where the native half is not there.
final class SharedEvents<T> {
  SharedEvents(this._open);

  final Stream<T> Function() _open;
  StreamSubscription<T>? _source;

  late final StreamController<T> _shared = StreamController<T>.broadcast(
    onListen: () => _source = _open().listen(_shared.add, onError: _report),
    onCancel: () {
      unawaited(_source?.cancel());
      _source = null;
    },
  );

  void _report(Object error, StackTrace stack) {
    if (isAbsent(error)) return;
    _shared.addError(
      error is PlatformException ? NativeException.of(error) : error,
      stack,
    );
  }

  Stream<T> get stream => _shared.stream;
}
