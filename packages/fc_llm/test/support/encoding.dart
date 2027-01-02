import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/http/llm_http.dart';
import 'package:fc_llm/src/provider/profile.dart';
import 'package:fc_llm/src/router/attempt.dart';
import 'package:fc_llm/src/transport/route_call.dart';
import 'package:test/test.dart';

import 'harness.dart';

/// Writes [content] to a file that lasts until the test ends.
BlobRef blob(String name, String content) {
  final directory = Directory.systemTemp.createTempSync('fc_llm_');
  addTearDown(() => directory.deleteSync(recursive: true));
  final file = File('${directory.path}/$name')..writeAsStringSync(content);
  return BlobRef(path: file.path, sha256: 'abcdef0123', bytes: content.length);
}

ProviderInfo _info(String id) =>
    knownProviderInfos.firstWhere((info) => info.id == id);

RouteCall callTo(
  String id,
  String model,
  LlmRequest request, {
  ModelInfo? knownAs,
  int replayFrom = 0,
  bool leaveReasoningAlone = false,
  Credential? credential,
  Uri? server,
}) {
  final known = _info(id);
  final provider = ProviderConfig(
    id: id,
    name: known.name,
    baseUrl: server ?? known.baseUrl,
    wire: known.wire,
    isCustom: server != null,
  );
  final harness = Harness(providers: [provider]);
  addTearDown(harness.close);
  return RouteCall(
    request: request,
    provider: provider,
    profile: profileOf(provider),
    model: knownAs ?? harness.router.catalog.info(ModelRef(id, model)),
    replayFrom: replayFrom,
    leaveReasoningAlone: leaveReasoningAlone,
    credential: credential,
  );
}

Future<WireRequest> encode(RouteCall call) =>
    transportFor(call.provider.wire).encode(call);

Future<JsonMap> body(RouteCall call) async =>
    tryDecodeJsonObject(utf8.decode((await encode(call)).body!))!;

const ReplayState _noState = ReplayState(
  format: '',
  host: '',
  model: '',
  items: [],
);

/// A question, a tool call with provider state, its result, and a new
/// question.
List<LlmMessage> conversation({ReplayState replay = _noState}) => [
  LlmMessage.user('Read it'),
  LlmMessage(LlmRole.assistant, const [
    TextPart('Sure.'),
    ToolCallPart(
      id: 'call|1',
      name: 'read_file',
      argumentsJson: '{"path":"a"}',
    ),
  ], replay: replay),
  const LlmMessage(LlmRole.tool, [
    ToolResultPart(
      callId: 'call|1',
      toolName: 'read_file',
      parts: [TextPart('content')],
    ),
  ]),
  LlmMessage.user('And now?'),
];

const SystemPrompt splitSystem = SystemPrompt(stable: 'S', context: 'C');
