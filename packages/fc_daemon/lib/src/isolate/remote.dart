import 'dart:async';
import 'dart:isolate';

/// The other isolate is gone, so the outcome of the call is unknown.
final class RemoteGone implements Exception {
  const RemoteGone();

  @override
  String toString() => 'The other isolate has ended';
}

/// Stands for an error that cannot travel between isolates.
final class RemoteError implements Exception {
  const RemoteError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// An object of type [T] that lives in another isolate.
///
/// The code to run travels to the object, not the other way round: a function
/// is sent over, called there with the object, and its result is copied back.
///
/// The function brings along every variable around it that it or a neighboring
/// function uses, and all of them must be plain values. So write each call as a
/// short method of its own that uses nothing but its parameters. A call that
/// drags in something tied to this isolate, such as a widget, fails with an
/// [ArgumentError].
final class Remote<T extends Object> {
  Remote(this._server) {
    _replies.handler = _onReply;
  }

  final SendPort _server;
  final RawReceivePort _replies = RawReceivePort(null, 'fc.remote');
  final Map<int, StreamController<Object?>> _open = {};
  int _nextId = 0;
  bool _closed = false;

  /// Runs [task] next to the object and returns its result.
  Future<R> run<R>(FutureOr<R> Function(T target) task) async {
    final events = watch<R>(_single(task));
    // The type argument may be nullable, so `first` alone cannot tell a null
    // result from a missing one.
    await for (final result in events) {
      return result;
    }
    throw const RemoteGone();
  }

  /// Subscribes to a stream made next to the object. Pausing and cancelling the
  /// subscription do the same to the original.
  Stream<R> watch<R>(Stream<R> Function(T target) source) {
    final id = _nextId++;
    late final StreamController<Object?> controller;
    controller = StreamController<Object?>(
      onListen: () {
        if (_closed) {
          controller
            ..addError(const RemoteGone())
            ..close().ignore();
          return;
        }
        _open[id] = controller;
        try {
          _server.send(_Start<T>(id, source, _replies.sendPort));
        } on ArgumentError catch (error, stack) {
          _open.remove(id);
          controller
            ..addError(error, stack)
            ..close().ignore();
        }
      },
      onPause: () => _control(id, _Command.pause),
      onResume: () => _control(id, _Command.resume),
      onCancel: () {
        if (_open.remove(id) != null) _control(id, _Command.cancel);
      },
    );
    return controller.stream.cast<R>();
  }

  /// Ends everything that is still open with [RemoteGone]. For when the other
  /// isolate has ended, or is about to.
  void close() {
    if (_closed) return;
    _closed = true;
    _replies.close();
    for (final controller in [..._open.values]) {
      controller
        ..addError(const RemoteGone())
        ..close().ignore();
    }
    _open.clear();
  }

  static Stream<R> Function(T) _single<T, R>(FutureOr<R> Function(T) task) =>
      (target) => Stream.fromFuture(Future.sync(() => task(target)));

  void _control(int id, _Command command) {
    if (!_closed) _server.send(_Control(id, command, _replies.sendPort));
  }

  void _onReply(Object? message) {
    switch (message) {
      case _Event(:final id, :final value):
        _open[id]?.add(value);
      case _Failure(:final id, :final error, :final stack):
        _open[id]?.addError(error, StackTrace.fromString(stack));
      case _Done(:final id):
        _open.remove(id)?.close().ignore();
    }
  }
}

/// Lets other isolates use [target] through a [Remote].
final class RemoteServer<T extends Object> {
  RemoteServer(this.target) {
    _requests.handler = _onRequest;
  }

  final T target;
  final RawReceivePort _requests = RawReceivePort(null, 'fc.remote.server');
  final Map<(SendPort, int), StreamSubscription<Object?>> _running = {};

  /// For the constructor of [Remote], in the other isolate.
  SendPort get port => _requests.sendPort;

  Future<void> close() async {
    _requests.close();
    final running = [..._running.values];
    _running.clear();
    for (final subscription in running) {
      await subscription.cancel();
    }
  }

  void _onRequest(Object? message) {
    switch (message) {
      case final _Start<T> start:
        _start(start);
      case _Control(:final id, :final command, :final replies):
        final key = (replies, id);
        switch (command) {
          case _Command.pause:
            _running[key]?.pause();
          case _Command.resume:
            _running[key]?.resume();
          case _Command.cancel:
            // An error while cleaning up has nobody left to hear it.
            _running.remove(key)?.cancel().ignore();
        }
    }
  }

  void _start(_Start<T> start) {
    final _Start(:id, :source, :replies) = start;
    final key = (replies, id);
    Stream<Object?> events;
    try {
      events = source(target);
    } on Object catch (error, stack) {
      events = Stream.error(error, stack);
    }
    _running[key] = events.listen(
      (value) => _send(replies, id, _Event(id, value)),
      onError: (Object error, StackTrace stack) =>
          _send(replies, id, _Failure(id, error, '$stack')),
      onDone: () {
        _running.remove(key);
        replies.send(_Done(id));
      },
    );
  }

  static void _send(SendPort replies, int id, Object message) {
    try {
      replies.send(message);
    } on ArgumentError {
      // Something in it is tied to this isolate, such as a socket.
      final text = message is _Failure
          ? '${message.error}'
          : 'A result of the type ${(message as _Event).value.runtimeType} '
                'cannot leave its isolate';
      replies.send(_Failure(id, RemoteError(text), ''));
    }
  }
}

final class _Start<T extends Object> {
  const _Start(this.id, this.source, this.replies);

  final int id;
  final Stream<Object?> Function(T target) source;
  final SendPort replies;
}

enum _Command { pause, resume, cancel }

final class _Control {
  const _Control(this.id, this.command, this.replies);

  final int id;
  final _Command command;
  final SendPort replies;
}

final class _Event {
  const _Event(this.id, this.value);

  final int id;
  final Object? value;
}

final class _Failure {
  const _Failure(this.id, this.error, this.stack);

  final int id;
  final Object error;
  final String stack;
}

final class _Done {
  const _Done(this.id);

  final int id;
}
