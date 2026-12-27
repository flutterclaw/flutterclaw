import '../http/llm_http.dart';
import '../model/event.dart';
import '../provider/profile.dart';
import 'openai_chat.dart';
import 'openai_responses_decoder.dart';
import 'openai_responses_encoder.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'transport.dart';

/// OpenAI's Responses API: OpenAI, the ChatGPT plan and xAI.
///
/// Nothing is stored at the provider. The encrypted reasoning travels with the
/// history instead.
final class OpenAiResponsesTransport implements LlmTransport {
  const OpenAiResponsesTransport();

  static const String formatName = 'openai_responses';

  @override
  String get format => formatName;

  @override
  Future<WireRequest> encode(RouteCall call) async => WireRequest.postJson(
    apiUri(call.provider.baseUrl, const ['responses']),
    await OpenAiResponsesEncoder(call).body(),
    headers: {
      'accept': 'text/event-stream',
      if (call.profile.affinity == CacheAffinity.grokHeader)
        'x-grok-conv-id': ?affinityKey(call.request.sessionId),
    },
  );

  @override
  Stream<WireEvent> events(WireResponse response) => sseEvents(response);

  @override
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit) =>
      OpenAiResponsesDecoder(call, emit);
}
