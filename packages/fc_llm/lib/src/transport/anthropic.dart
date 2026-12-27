import '../http/llm_http.dart';
import '../model/event.dart';
import 'anthropic_decoder.dart';
import 'anthropic_encoder.dart';
import 'openai_chat.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'transport.dart';

/// Anthropic's Messages API.
final class AnthropicTransport implements LlmTransport {
  const AnthropicTransport();

  static const String formatName = 'anthropic_messages';

  /// Current version of the API. It refuses sampling parameters on every
  /// model.
  static const String currentVersion = '2026-10-21';

  /// What servers that imitate the API understand.
  static const String commonVersion = '2023-06-01';

  @override
  String get format => formatName;

  @override
  Future<WireRequest> encode(RouteCall call) async => WireRequest.postJson(
    anthropicUri(call.provider.baseUrl, 'messages'),
    await AnthropicEncoder(call).body(),
    headers: {
      'accept': 'text/event-stream',
      'anthropic-version': anthropicVersion(call),
    },
  );

  @override
  Stream<WireEvent> events(WireResponse response) => sseEvents(response);

  @override
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit) =>
      AnthropicDecoder(call, emit);
}

String anthropicVersion(RouteCall call) => call.profile.id == 'anthropic'
    ? AnthropicTransport.currentVersion
    : AnthropicTransport.commonVersion;

/// Accepts base URLs with and without `/v1`, because both are in use.
Uri anthropicUri(
  Uri base,
  String endpoint, {
  Map<String, String> query = const {},
}) {
  final last = base.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  return apiUri(base, [if (last != 'v1') 'v1', endpoint], query: query);
}
