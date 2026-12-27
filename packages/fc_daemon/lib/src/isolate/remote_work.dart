import 'dart:async';

import 'package:fc_core/fc_core.dart';

import 'remote.dart';

/// Runs [work] as a stream that ends with it. Cancelling the subscription
/// cancels the work.
Stream<Object> cancellable(
  Future<void> Function(CancelToken cancel, void Function(Object event) emit)
  work,
) {
  final cancel = CancelToken();
  late final StreamController<Object> controller;

  Future<void> start() async {
    try {
      await work(cancel, (event) {
        if (!controller.isClosed) controller.add(event);
      });
    } on Object catch (error, stack) {
      if (!controller.isClosed) controller.addError(error, stack);
    }
    await controller.close();
  }

  controller = StreamController(
    onListen: () => unawaited(start()),
    onCancel: cancel.cancel,
  );
  return controller.stream;
}

/// Waits for the event of the type [R], which is the last one, and hands those
/// before it to [onProgress].
///
/// When [cancel] fires the caller gets its [CancelledException] at once,
/// however long the other isolate takes to stop.
Future<R> outcomeOf<R extends Object>(
  Stream<Object> events, {
  CancelToken? cancel,
  void Function(Object event)? onProgress,
}) {
  final outcome = Completer<R>();
  late final StreamSubscription<Object> subscription;
  void Function()? detach;

  void finish(void Function() complete) {
    if (outcome.isCompleted) return;
    complete();
    detach?.call();
    unawaited(subscription.cancel());
  }

  subscription = events.listen(
    (event) => event is R
        ? finish(() => outcome.complete(event))
        : onProgress?.call(event),
    onError: (Object error, StackTrace stack) =>
        finish(() => outcome.completeError(error, stack)),
    onDone: () => finish(() => outcome.completeError(const RemoteGone())),
  );
  detach = cancel?.onCancel(
    (reason) => finish(() => outcome.completeError(CancelledException(reason))),
  );
  return outcome.future;
}
