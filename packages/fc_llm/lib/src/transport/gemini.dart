import '../http/llm_http.dart';
import '../model/event.dart';
import 'gemini_decoder.dart';
import 'gemini_encoder.dart';
import 'openai_chat.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'transport.dart';

/// Google's `streamGenerateContent`.
final class GeminiTransport implements LlmTransport {
  const GeminiTransport();

  static const String formatName = 'gemini';

  @override
  String get format => formatName;

  @override
  Future<WireRequest> encode(RouteCall call) async => WireRequest.postJson(
    // `alt=sse` is the only query parameter. Google also accepts the key
    // there, but URLs end up in logs.
    apiUri(
      call.provider.baseUrl,
      ['models', '${geminiModelId(call.modelId)}:streamGenerateContent'],
      query: const {'alt': 'sse'},
    ),
    await GeminiEncoder(call).body(),
    headers: const {'accept': 'text/event-stream'},
  );

  @override
  Stream<WireEvent> events(WireResponse response) => sseEvents(response);

  @override
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit) =>
      GeminiDecoder(call, emit);
}

/// The model list calls them `models/<id>`.
String geminiModelId(String id) =>
    id.startsWith('models/') ? id.substring('models/'.length) : id;

/// Major version of a Gemini model; a high number for names without one,
/// which Google uses for its newest models.
double geminiVersion(String modelId) {
  final match = RegExp(r'gemini-(\d+(?:\.\d+)?)').firstMatch(modelId);
  return match == null ? 99 : double.parse(match[1]!);
}
