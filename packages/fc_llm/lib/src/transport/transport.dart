import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/event.dart';
import 'route_call.dart';

/// One event of a streaming response: its name, if the format has names, and
/// its undecoded JSON.
typedef WireEvent = ({String? name, String data});

/// Speaks one wire format.
abstract interface class LlmTransport {
  /// Name used in `ReplayState.format`.
  String get format;

  /// Builds the request without credentials. Reads media files.
  Future<WireRequest> encode(RouteCall call);

  /// Splits a successful response into events.
  Stream<WireEvent> events(WireResponse response);

  /// A decoder for one response. Decoders are not reusable.
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit);
}

/// Follows one streaming response.
abstract interface class StreamDecoder {
  /// Handles one event. Throws an [LlmException] if it reports a failure.
  void add(WireEvent event);

  /// Whether the provider said that the answer is complete.
  bool get isComplete;

  /// Whether nothing worth waiting for can follow. Several formats send the
  /// usage after the end of the answer.
  bool get isFinal;

  /// Whether the model only repeats itself. The answer then ends here, although
  /// it is not complete.
  bool get isLoop;

  /// The finished answer. Called once, after the last event.
  LlmCompleted complete();
}

/// The exception for an error object that arrived inside a stream.
LlmException streamError(ProviderError error, RouteCall call) =>
    describeProviderError(
      error,
      now: call.clock.now(),
      secrets: call.secrets,
      model: call.modelId,
    );
