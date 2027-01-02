import 'dart:async';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart' show CancelToken;

/// Does [work] in an isolate of its own and passes on what it tells. [cancel]
/// ends it at once, wherever it is; the stream then ends when it is gone, and so
/// does cancelling the subscription, which comes after [cancel].
///
/// [work] must be a function that captures only plain values.
Stream<T> inBackground<T>(
  Future<void> Function(void Function(T event) tell) work, {
  required String name,
  required CancelToken cancel,
}) {
  late final StreamController<T> events;
  late final void Function() forget;
  final port = RawReceivePort(null, 'app.$name');
  Isolate? isolate;
  var isOver = false;
  var hasAnswer = false;
  final gone = Completer<void>();

  void end() {
    if (isOver) return;
    isOver = true;
    forget();
    port.close();
    gone.complete();
    unawaited(events.close());
  }

  forget = cancel.onCancel((_) => isolate?.kill(priority: Isolate.immediate));
  port.handler = (Object? message) {
    switch (message) {
      case _Told<T>(:final event):
        if (!cancel.isCancelled) events.add(event);
      case _Ended(:final error, :final stack):
        hasAnswer = true;
        if (error != null) {
          events.addError(error, StackTrace.fromString(stack));
        }
      // The isolate is gone.
      case _:
        if (!hasAnswer && !cancel.isCancelled) {
          events.addError(StateError('The work has ended early'));
        }
        end();
    }
  };
  events = StreamController<T>(
    onListen: () async {
      try {
        if (cancel.isCancelled) return end();
        final started = isolate = await Isolate.spawn(
          _run<T>,
          (work, port.sendPort),
          debugName: name,
          onExit: port.sendPort,
        );
        if (cancel.isCancelled) started.kill(priority: Isolate.immediate);
      } on Object catch (error, stack) {
        events.addError(error, stack);
        end();
      }
    },
    // A call into SQLite ends before the isolate does, and uses its files.
    onCancel: () => gone.future,
  );
  return events.stream;
}

Future<void> _run<T>(
  (Future<void> Function(void Function(T event) tell), SendPort) start,
) async {
  final (work, port) = start;
  try {
    await work((event) => port.send(_Told<T>(event)));
    port.send(const _Ended(null, ''));
  } on Object catch (error, stack) {
    try {
      port.send(_Ended(error, '$stack'));
    } on ArgumentError {
      port.send(_Ended(StateError('${error.runtimeType}'), '$stack'));
    }
  }
  // Something may still be open, such as a port of a library.
  Isolate.exit();
}

final class _Told<T> {
  const _Told(this.event);

  final T event;
}

final class _Ended {
  const _Ended(this.error, this.stack);

  final Object? error;
  final String stack;
}
