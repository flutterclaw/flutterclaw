import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The choices of an approval in the order Hermes lists them.
const List<ApprovalChoice> _choiceOrder = [
  ApprovalChoice.once,
  ApprovalChoice.deny,
  ApprovalChoice.session,
  ApprovalChoice.always,
];

/// The payload of `approval.request`, and the row of an approval in `prompts`.
/// [now] adds the time that is left.
JsonMap approvalRow(ApprovalPrompt prompt, {DateTime? now}) => {
  'kind': 'approval',
  'prompt_id': prompt.id,
  'execution_generation': prompt.generation,
  'command': prompt.action,
  'description': prompt.explanation,
  'choices': _choicesOf(prompt),
  if (prompt.scopeLabel case final label?)
    'why': '"Session" and "always" would cover: $label',
  ..._stamps(prompt, now),
};

/// The row of an approval in the answer to `approval.pending`.
JsonMap pendingApprovalRow(ApprovalPrompt prompt) => {
  'request_id': prompt.id,
  'command': prompt.action,
  'description': prompt.explanation,
  'choices': _choicesOf(prompt),
  'allow_permanent': prompt.choices.contains(ApprovalChoice.always),
};

List<String> _choicesOf(ApprovalPrompt prompt) => [
  for (final choice in _choiceOrder)
    if (prompt.choices.contains(choice)) choice.name,
];

/// The payload of `clarify.request`, which asks one question. [promptId] names
/// [question] within [prompt].
JsonMap clarifyRow(
  ClarifyPrompt prompt,
  ClarifyQuestion question, {
  required String promptId,
  DateTime? now,
}) => {
  'kind': 'clarify',
  'prompt_id': promptId,
  'execution_generation': prompt.generation,
  'question': question.text,
  'choices': question.choices,
  'multi_select': question.allowsSeveral,
  ..._stamps(prompt, now),
};

/// The parameters of the server request `clarify`, which asks all questions at
/// once. [locked] holds the answers given so far.
JsonMap clarifyRequestParams(
  ClarifyPrompt prompt, {
  Map<String, String> locked = const {},
}) => {
  'session_id': prompt.sessionId,
  'questions': [
    for (final question in prompt.questions)
      {
        'qid': question.id,
        'question': question.text,
        'choices': question.choices.isEmpty ? null : question.choices,
        'multi_select': question.allowsSeveral,
      },
  ],
  if (locked.isNotEmpty) 'answers': locked,
};

/// The payload of `approval.settled` and `clarify.settled`.
JsonMap settledRow(String promptId, int generation) => {
  'prompt_id': promptId,
  'execution_generation': generation,
};

JsonMap _stamps(OpenPrompt prompt, DateTime? now) {
  final deadline = prompt.deadline;
  return {
    if (deadline != null)
      'timeout_s': deadline.difference(prompt.createdAt).inSeconds,
    'created_at': prompt.createdAt.epochSeconds,
    if (deadline != null) ...{
      'deadline_at': deadline.epochSeconds,
      if (now != null)
        'remaining_s': max(0, deadline.difference(now).inMilliseconds / 1000),
    },
  };
}
