import 'package:fc_core/fc_core.dart';

import '../http/llm_http.dart';
import '../model/event.dart';
import 'openai_chat_decoder.dart';
import 'openai_chat_encoder.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'transport.dart';

/// Chat completions: OpenRouter, Nous Portal, DeepSeek, Groq, Mistral, Ollama
/// and most servers people run themselves.
final class OpenAiChatTransport implements LlmTransport {
  const OpenAiChatTransport();

  static const String formatName = 'openai_chat';

  @override
  String get format => formatName;

  @override
  Future<WireRequest> encode(RouteCall call) async {
    final encoder = OpenAiChatEncoder(call);
    return WireRequest.postJson(
      apiUri(call.provider.baseUrl, const ['chat', 'completions']),
      await encoder.body(),
      headers: {'accept': 'text/event-stream', ...encoder.headers},
    );
  }

  @override
  Stream<WireEvent> events(WireResponse response) => sseEvents(response);

  @override
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit) =>
      OpenAiChatDecoder(call, emit);
}

/// Adds [segments] to the path of [base]. Queries of the base are kept.
Uri apiUri(
  Uri base,
  List<String> segments, {
  Map<String, String> query = const {},
}) {
  final all = {...base.queryParameters, ...query};
  return base.replace(
    pathSegments: [
      for (final segment in base.pathSegments)
        if (segment.isNotEmpty) segment,
      ...segments,
    ],
    queryParameters: all.isEmpty ? null : all,
  );
}

/// The affinity key of a session: at most 64 characters, as OpenAI requires.
String? affinityKey(String? sessionId) {
  if (sessionId == null || sessionId.isEmpty) return null;
  return sessionId.length <= 64 ? sessionId : sessionId.substring(0, 64);
}

/// Usage of the OpenAI formats, where the prompt count includes cached tokens.
({int input, int cacheRead, int cacheWrite}) splitPrompt(
  int prompt,
  JsonMap details, {
  int? cached,
}) {
  final read = cached ?? details.integer('cached_tokens') ?? 0;
  final write = details.integer('cache_write_tokens') ?? 0;
  final rest = prompt - read - write;
  return (input: rest < 0 ? 0 : rest, cacheRead: read, cacheWrite: write);
}
