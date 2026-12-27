import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../provider/backend.dart';
import 'seams.dart';

/// Waits for the device to be online, and returns whether it is.
///
/// Someone looking at the screen gets an answer sooner than a job in the
/// background. Throws a [CancelledException] when [cancel] is cancelled.
Future<bool> waitUntilOnline(
  LlmEnvironment environment,
  RouterSeams seams,
  CancelToken cancel,
) async {
  final online = Completer<bool>();
  final changes = environment.changes.listen((_) {
    if (environment.isOnline && !online.isCompleted) online.complete(true);
  });
  final waiting = cancel.child();
  try {
    // The connection may have come back before the subscription existed.
    if (environment.isOnline) return true;
    final patience = environment.isForeground
        ? const Duration(minutes: 2)
        : const Duration(minutes: 10);
    return await Future.any([
      online.future,
      seams.wait(patience, waiting).then((_) => environment.isOnline),
    ]);
  } finally {
    waiting
      ..cancel()
      ..dispose();
    unawaited(changes.cancel());
  }
}
