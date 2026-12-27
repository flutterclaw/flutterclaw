import 'dart:async';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart';

/// The work in an isolate ended without a result.
final class IsolateWorkFailed implements Exception {
  const IsolateWorkFailed(this.reason);

  final String reason;

  @override
  String toString() => 'The work failed: $reason';
}

/// Runs [work] on [input] in an isolate of its own and kills it when [cancel]
/// fires or [timeLimit] has passed.
///
/// For work on text a stranger may have shaped to take for ever: neither a
/// pattern that backtracks nor a parser that goes in circles can be stopped in
/// any other way, and both would hold up the whole app.
///
/// [work] is a top-level or static function, and [input] and the result can be
/// sent between isolates. Throws a [TimeoutException] or an
/// [IsolateWorkFailed].
Future<R> runKillable<A, R extends Object>(
  R Function(A input) work,
  A input, {
  required CancelToken cancel,
  required Duration timeLimit,
}) async {
  cancel.throwIfCancelled();
  final port = ReceivePort();
  final outcome = Completer<R>();
  // Nobody listens any more after a cancellation.
  outcome.future.ignore();
  final subscription = port.listen((message) {
    if (outcome.isCompleted) return;
    switch (message) {
      case final _Done<R> done:
        outcome.complete(done.value);
      case [final Object error, _]:
        outcome.completeError(IsolateWorkFailed('$error'));
      default:
        outcome.completeError(const IsolateWorkFailed('it ended early'));
    }
  });
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _enter<A, R>,
      (work: work, input: input, port: port.sendPort),
      onExit: port.sendPort,
      onError: port.sendPort,
      debugName: 'killable work',
    );
    return await cancel.race(outcome.future.timeout(timeLimit));
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    await subscription.cancel();
    port.close();
  }
}

/// Tells a result apart from the messages the isolate sends about itself.
final class _Done<R> {
  const _Done(this.value);

  final R value;
}

void _enter<A, R>(({R Function(A) work, A input, SendPort port}) job) =>
    Isolate.exit(job.port, _Done<R>(job.work(job.input)));
