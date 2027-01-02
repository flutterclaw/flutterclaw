import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';

/// Answers with [then] after [thinking] tokens of thoughts, which count in the limit.
/// With less room than that nothing is said, as with a real model.
ScriptedReply thinks(int thinking, ScriptedReply then) => (request) async* {
  final limit = request.maxOutputTokens;
  if (limit == null || limit > thinking) {
    yield* then(request);
    return;
  }
  yield LlmStarted(request.models.first);
  yield LlmCompleted(
    message: LlmMessage.assistant(''),
    finish: LlmFinish.length,
    usage: LlmUsage(input: 1000, output: limit, calls: 1),
    model: request.models.first,
    reasoning: 'hmm',
  );
};
