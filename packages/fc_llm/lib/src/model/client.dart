import 'event.dart';
import 'request.dart';

/// Runs model calls.
abstract interface class LlmClient {
  /// Starts [request] when the stream is listened to.
  ///
  /// The stream ends after one `LlmCompleted`, or with an `LlmException` as its
  /// only error. Cancelling the subscription aborts the call like cancelling
  /// [LlmRequest.cancel] does.
  Stream<LlmEvent> generate(LlmRequest request);

  void close();
}
