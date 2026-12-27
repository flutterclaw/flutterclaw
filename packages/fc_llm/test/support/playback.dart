import 'package:fc_llm/fc_llm.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'fixtures.dart';
import 'harness.dart';

/// Provider and model for each wire. The profile comes from the id, since the
/// host says nothing.
const Map<WireFormat, ModelRef> routes = {
  WireFormat.openAiChat: ModelRef('openrouter', 'z-ai/glm-5.3'),
  WireFormat.anthropicMessages: ModelRef('anthropic', 'claude-sonnet-5-6'),
  WireFormat.openAiResponses: ModelRef('openai', 'gpt-6.2-sol'),
  WireFormat.gemini: ModelRef('gemini', 'gemini-3.8-flash'),
  WireFormat.bedrock: ModelRef('bedrock', 'global.anthropic.claude-sonnet-5-6'),
};

/// Delivers exactly the chunks it is given, which a socket does not promise.
http.Client playing(List<List<int>> Function() chunks, WireFormat wire) =>
    MockClient.streaming(
      (_, _) async => http.StreamedResponse(
        Stream.fromIterable(chunks()),
        200,
        headers: {'content-type': contentTypeOf(wire)},
      ),
    );

Future<Outcome> play(
  WireFormat wire,
  List<List<int>> chunks, {
  List<LlmMessage>? history,
}) async {
  final ref = routes[wire]!;
  final harness = Harness(
    providers: [
      providerAt(
        Uri.parse('https://llm.test/v1'),
        id: ref.provider,
        wire: wire,
      ),
    ],
    client: playing(() => chunks, wire),
  );
  addTearDown(harness.close);
  return harness.run(ask([ref], tools: const [readFile], messages: history));
}
