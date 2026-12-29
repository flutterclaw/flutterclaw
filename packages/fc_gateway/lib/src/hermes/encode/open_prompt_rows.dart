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
JsonMap approvalRow(ApprovalPrompt prompt, Phrases say, {DateTime? now}) => {
  'kind': 'approval',
  'prompt_id': prompt.id,
  'execution_generation': prompt.generation,
  'command': prompt.action,
  'description': prompt.explanation,
  'choices': _choicesOf(prompt),
  ..._facts(prompt, say),
  ..._stamps(prompt, now),
};

/// The row of an approval in the answer to `approval.pending`.
JsonMap pendingApprovalRow(ApprovalPrompt prompt, Phrases say) => {
  'request_id': prompt.id,
  'command': prompt.action,
  'description': prompt.explanation,
  'choices': _choicesOf(prompt),
  'allow_permanent': prompt.choices.contains(ApprovalChoice.always),
  ..._facts(prompt, say),
};

/// What is known about the action by itself. `command` says all of it again,
/// for the clients that show nothing else.
///
/// `tool_action`, `tool_content`, `can_be_undone`, `covers` and `goes_on_in_app`
/// are not known to Hermes. There is no `kind` besides a command: the others mean a sandbox that
/// asks for a folder or a site, and only on their cards is a `risk` shown.
JsonMap _facts(ApprovalPrompt prompt, Phrases say) {
  final facts = prompt.facts;
  return {
    'tool_name': prompt.toolName,
    'tool_action': ?facts.operation,
    'tool_content': ?facts.content,
    'path': ?facts.path,
    'host': ?facts.site,
    'runs_on': ?facts.runsOn,
    'can_be_undone': ?facts.canBeUndone,
    if (prompt.goesOnInApp) 'goes_on_in_app': true,
    'effect': ?_effectOf(prompt),
    if (facts.diff case final diff?)
      'file_diff': {
        'path': facts.path ?? '',
        'diff': diff,
        'partial': _wasCut.hasMatch(diff),
      },
    if (prompt.scopeLabel case final label?
        when prompt.choices.contains(ApprovalChoice.session)) ...{
      'why': say('“Session” and “Always” also allow: {label}', {
        'label': label,
      }),
      'covers': label,
    },
  };
}

/// How the runtime ends a change that was too long to show whole, in any
/// language. Every line of a change itself begins with another character.
final RegExp _wasCut = RegExp(r'(\n… [^\n]*|… \([^\n]*\))$');

/// Only for what is sent or prepared for somebody. Hermes knows a deletion as
/// one in an account of a service, which would be the wrong words for an event
/// in the calendar of the phone.
JsonMap? _effectOf(ApprovalPrompt prompt) {
  final facts = prompt.facts;
  final action = switch ((prompt.toolName, facts.operation)) {
    ('send_message', null || 'send') || ('notifications', 'reply') => 'send',
    ('compose', 'text' || 'email') => 'draft',
    _ => null,
  };
  if (action == null || facts.recipients.isEmpty) return null;
  return {
    'action': action,
    'recipients': facts.recipients,
    'account': null,
    'reversible': facts.canBeUndone,
    'unreadable': const <String>[],
  };
}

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
/// once. [locked] holds the answers given so far. The id of the request is only
/// the one of a call, so `prompt_id`, which is ours, says what it is about.
JsonMap clarifyRequestParams(
  ClarifyPrompt prompt, {
  Map<String, String> locked = const {},
}) => {
  'session_id': prompt.sessionId,
  'prompt_id': prompt.id,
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

/// The payload of `approval.settled` and `clarify.settled`. Hermes only says that
/// it is over. How it ended is ours: [reason] as in `request.cancel`, the
/// [choice] and the client that made it.
JsonMap settledRow(
  String promptId,
  int generation, {
  required String reason,
  ApprovalChoice? choice,
  String? by,
}) => {
  'prompt_id': promptId,
  'execution_generation': generation,
  'reason': reason,
  'choice': ?choice?.name,
  'answered_by': ?by,
};

/// Why a request is over, in the words of `request.cancel`.
String settledReason(PromptSettledBy by) => switch (by) {
  PromptSettledBy.answer || PromptSettledBy.policy => 'resolved',
  PromptSettledBy.timeout => 'timeout',
  PromptSettledBy.stop => 'interrupted',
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
