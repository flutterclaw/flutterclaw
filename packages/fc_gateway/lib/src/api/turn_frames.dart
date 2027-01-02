import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'answer_files.dart';
import 'api_call.dart';
import 'path_scrubber.dart';
import 'turn_result.dart';

/// Payloads that the streams of the API have in common.

/// The canonical `approval.request` of Hermes. It names the prompt twice,
/// because older clients send it back as `request_id`.
JsonMap approvalRequest(
  ApprovalPrompt prompt, {
  required String runId,
  required DateTime now,
  required PathScrubber scrub,
}) => {
  'event': 'approval.request',
  'run_id': runId,
  'timestamp': unixSeconds(now),
  ...pendingApproval(prompt, scrub: scrub),
};

/// An approval as `pending_controls` of a run lists it.
JsonMap pendingApproval(ApprovalPrompt prompt, {required PathScrubber scrub}) =>
    {
      'kind': 'approval',
      'prompt_id': prompt.id,
      'request_id': prompt.id,
      'execution_generation': prompt.generation,
      'command': scrub.text(prompt.action),
      'description': scrub.text(prompt.explanation),
      'choices': [for (final choice in prompt.choices) choice.name],
      'why': scrub.text(prompt.explanation),
      'created_at': unixSeconds(prompt.createdAt),
      'deadline_at': unixSeconds(prompt.deadline),
    };

/// A question the agent asks, the first of them when there are several.
JsonMap pendingClarify(ClarifyPrompt prompt, {required PathScrubber scrub}) {
  final question = prompt.questions.firstOrNull;
  return {
    'kind': 'clarify',
    'prompt_id': prompt.id,
    'request_id': prompt.id,
    'execution_generation': prompt.generation,
    'question': scrub.text(question?.text ?? ''),
    'choices': [
      for (final choice in question?.choices ?? const <String>[])
        scrub.text(choice),
    ],
    'multi_select': question?.allowsSeveral ?? false,
    'created_at': unixSeconds(prompt.createdAt),
    'deadline_at': unixSeconds(prompt.deadline),
  };
}

/// `{input_tokens, output_tokens, total_tokens}` of the runs and sessions.
JsonMap usageBlock(LlmUsage usage) => {
  'input_tokens': usage.contextTokens,
  'output_tokens': usage.output,
  'total_tokens': usage.total,
  if (usage.cacheRead > 0) 'cache_read_tokens': usage.cacheRead,
  if (usage.cacheWrite > 0) 'cache_write_tokens': usage.cacheWrite,
};

/// The names an answer gives its model. The model is that of the agent whatever
/// a request asks for, so one that names another reads what really answered.
final class ModelLabel {
  ModelLabel(this._agent, {String? asked})
    : _isOther = asked != null && asked != _agent;

  final String _agent;
  final bool _isOther;

  /// While the turn runs.
  String get planned => _agent;

  /// Once it is over.
  String after(TurnResult result) =>
      _isOther ? result.model?.model ?? _agent : _agent;
}

/// What answered: provider and model, as far as they are known.
JsonMap runtimeBlock(ModelRef? model) => {
  'provider': model?.provider ?? '',
  'model': model?.model ?? '',
  'route_source': 'global',
};

/// The three flags Hermes reports about the end of a turn.
JsonMap outcomeFlags(TurnResult result) => {
  'completed': result.outcome == TurnOutcome.completed,
  'partial': result.outcome != TurnOutcome.completed && result.text.isNotEmpty,
  'interrupted':
      result.outcome == TurnOutcome.interrupted ||
      result.outcome == TurnOutcome.cancelled,
};

/// Why a turn has no full answer, in words that give nothing away: the text of
/// a provider's error can quote what was sent to it.
String turnErrorText(TurnResult result) => switch (result.outcome) {
  TurnOutcome.completed => '',
  TurnOutcome.failed =>
    'The model could not answer (${result.failure ?? 'unknown error'})',
  TurnOutcome.interrupted => 'The turn was interrupted',
  TurnOutcome.cancelled => 'The turn was cancelled before it began',
};

/// The reply as it goes to a client: paths of the phone removed, and no words
/// when the agent chose to stay silent. Below it is what [files] says about the
/// files of the reply.
String replyText(
  TurnResult result,
  PathScrubber scrub, {
  required String files,
}) => withFiles(scrub.text(result.text), files);
