import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

const _patience = Duration(minutes: 1);
const _maxAttempts = 4;

/// Sends a part of a message of which others have arrived. Returns null when it
/// went out, or why not. [attempt] returns the same for one request.
///
/// Nobody can send the message again without repeating what arrived. So the
/// rest waits here, for a limited time, when the service certainly did not take
/// it, which happens when a long answer goes faster than a chat allows.
Future<SendOutcome?> sendLaterPart(
  Future<SendOutcome?> Function() attempt, {
  required CancelToken cancel,
}) async {
  for (var count = 1; ; count++) {
    final failure = await attempt();
    final wait = switch (failure) {
      SendDeferred(:final retryAfter) =>
        retryAfter ?? Duration(seconds: count * 2),
      _ => null,
    };
    if (wait == null || wait > _patience || count == _maxAttempts) {
      return failure;
    }
    try {
      await cancel.delay(wait);
    } on CancelledException {
      return failure;
    }
  }
}
