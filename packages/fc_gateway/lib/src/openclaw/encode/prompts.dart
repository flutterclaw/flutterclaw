import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/prompt_ledger.dart';
import 'messages.dart';

/// Decisions of this protocol. It has none for "for this conversation".
abstract final class Decision {
  static const String once = 'allow-once';
  static const String always = 'allow-always';
  static const String deny = 'deny';

  static ApprovalChoice? tryParse(String word) => switch (word) {
    once => ApprovalChoice.once,
    always => ApprovalChoice.always,
    deny => ApprovalChoice.deny,
    _ => null,
  };

  static String of(ApprovalChoice? choice) => switch (choice) {
    ApprovalChoice.once || ApprovalChoice.session => once,
    ApprovalChoice.always => always,
    // Nobody answered, which means no.
    ApprovalChoice.deny || null => deny,
  };

  /// What may be decided about [prompt]. No is always possible.
  static List<String> allowedFor(ApprovalPrompt prompt) => [
    if (prompt.choices.contains(ApprovalChoice.once)) once,
    if (prompt.choices.contains(ApprovalChoice.always)) always,
    deny,
  ];
}

/// Where in the conversations a prompt belongs.
typedef PromptPlace = ({String sessionKey, String? runId});

/// `exec.approval.requested`, also for tools that are not commands: every
/// client knows how to show it.
JsonMap approvalRow(
  ApprovalPrompt prompt, {
  required PromptPlace place,
  required Scrub scrub,
  required Phrases say,
}) => {
  'approvalKind': 'exec',
  'id': prompt.id,
  'request': _request(prompt, place, scrub, say),
  'createdAtMs': prompt.createdAt.millisecondsSinceEpoch,
  'expiresAtMs': _expiry(prompt),
};

/// `exec.approval.resolved`.
JsonMap approvalOutcome(
  ApprovalPrompt prompt,
  SettledPrompt settled, {
  required PromptPlace place,
  required Scrub scrub,
  required Phrases say,
}) => {
  'id': prompt.id,
  'decision': Decision.of(settled.choice),
  'resolvedBy': settled.answeredBy,
  'ts': settled.at.millisecondsSinceEpoch,
  'request': _request(prompt, place, scrub, say),
};

/// `plugin.approval.requested`, for clients that show approvals only in this
/// form.
JsonMap pluginApprovalRow(
  ApprovalPrompt prompt, {
  required PromptPlace place,
  required Scrub scrub,
  required Phrases say,
}) => {
  'approvalKind': 'plugin',
  'id': prompt.id,
  'request': _pluginRequest(prompt, place, scrub, say),
  'createdAtMs': prompt.createdAt.millisecondsSinceEpoch,
  'expiresAtMs': _expiry(prompt),
};

/// `plugin.approval.resolved`.
JsonMap pluginApprovalOutcome(
  ApprovalPrompt prompt,
  SettledPrompt settled, {
  required PromptPlace place,
  required Scrub scrub,
  required Phrases say,
}) => {
  'id': prompt.id,
  'decision': Decision.of(settled.choice),
  'resolvedBy': settled.answeredBy,
  'ts': settled.at.millisecondsSinceEpoch,
  'request': _pluginRequest(prompt, place, scrub, say),
};

JsonMap _pluginRequest(
  ApprovalPrompt prompt,
  PromptPlace place,
  Scrub scrub,
  Phrases say,
) {
  final action = scrub(prompt.action);
  return {
    'title': _title(action, orElse: prompt.toolName),
    'description': _warning(prompt, scrub, say) ?? '',
    // The title may be cut, so all of it is here.
    'detail': action,
    'severity': 'warning',
    'toolName': prompt.toolName,
    'toolCallId': prompt.toolCallId,
    'allowedDecisions': Decision.allowedFor(prompt),
    'agentId': prompt.agentId,
    'sessionKey': place.sessionKey,
  };
}

/// The first line of [action], in the length the protocol allows a title.
String _title(String action, {required String orElse}) {
  final line = action.trim().split('\n').first.trim();
  if (line.isEmpty) return orElse;
  if (line.length <= 80) return line;
  return '${String.fromCharCodes(line.runes.take(79))}…';
}

/// The answer of `exec.approval.get`.
JsonMap approvalDetails(ApprovalPrompt prompt, {required Scrub scrub}) => {
  'id': prompt.id,
  'commandText': scrub(prompt.action),
  'commandPreview': null,
  'allowedDecisions': Decision.allowedFor(prompt),
  'host': _hostOf(prompt),
  'nodeId': null,
  'agentId': prompt.agentId,
  'expiresAtMs': _expiry(prompt),
};

/// The form of `approval.get` and `approval.resolve`, which covers every kind
/// of approval and also those that are over.
JsonMap approvalSnapshot(
  ApprovalPrompt prompt, {
  required Scrub scrub,
  required Phrases say,
  SettledPrompt? settled,
}) => {
  'id': prompt.id,
  'urlPath': '/approve/${Uri.encodeComponent(prompt.id)}',
  'createdAtMs': prompt.createdAt.millisecondsSinceEpoch,
  'expiresAtMs': _expiry(prompt),
  'presentation': {
    'kind': 'exec',
    'commandText': scrub(prompt.action),
    'warningText': _warning(prompt, scrub, say),
    'host': _hostOf(prompt),
    'agentId': prompt.agentId,
    'allowedDecisions': Decision.allowedFor(prompt),
  },
  if (settled == null)
    'status': 'pending'
  else ...{
    'resolvedAtMs': settled.at.millisecondsSinceEpoch,
    ...switch ((settled.by, settled.choice)) {
      (PromptSettledBy.timeout, _) => const {
        'status': 'expired',
        'reason': 'timeout',
      },
      (PromptSettledBy.stop, _) => const {
        'status': 'cancelled',
        'reason': 'run-aborted',
      },
      (_, null || ApprovalChoice.deny) => const {
        'status': 'denied',
        'decision': Decision.deny,
        'reason': 'user',
      },
      (_, final choice) => {
        'status': 'allowed',
        'decision': Decision.of(choice),
        'reason': 'user',
      },
    },
  },
};

JsonMap _request(
  ApprovalPrompt prompt,
  PromptPlace place,
  Scrub scrub,
  Phrases say,
) {
  final allowed = Decision.allowedFor(prompt);
  return {
    'command': scrub(prompt.action),
    'cwd': null,
    'host': _hostOf(prompt),
    'toolName': prompt.toolName,
    'ask': 'always',
    'warningText': _warning(prompt, scrub, say),
    'allowedDecisions': allowed,
    if (!allowed.contains(Decision.always))
      'unavailableDecisions': const [Decision.always],
    'agentId': prompt.agentId,
    'sessionKey': place.sessionKey,
    'sessionId': prompt.sessionId,
    'runId': place.runId,
    'toolCallId': prompt.toolCallId,
  };
}

/// Why it is asked, and what "always" would cover, which this protocol has no
/// field for.
String? _warning(ApprovalPrompt prompt, Scrub scrub, Phrases say) {
  final covered = prompt.choices.contains(ApprovalChoice.always)
      ? prompt.scopeLabel
      : null;
  final said = [
    if (prompt.explanation.isNotEmpty) prompt.explanation,
    if (covered != null)
      say('“Always” also allows: {label}', {'label': covered}),
  ];
  return said.isEmpty ? null : scrub(said.join('\n'));
}

/// `gateway` is the phone.
String _hostOf(ApprovalPrompt prompt) =>
    prompt.facts.runsOn == ShellExecutor.placeName ? 'sandbox' : 'gateway';

/// Clients need a time. One that waits for good is shown for a week.
int _expiry(OpenPrompt prompt) =>
    (prompt.deadline ?? prompt.createdAt.add(const Duration(days: 7)))
        .millisecondsSinceEpoch;

/// The record of a question: `question.requested`, and in lists.
///
/// Clients accept only simple words as ids, so the questions of a prompt are
/// numbered.
JsonMap questionRow(
  ClarifyPrompt prompt, {
  required PromptPlace place,
  required Phrases say,
  SettledPrompt? settled,
}) => {
  'id': prompt.id,
  'questions': [
    for (final (index, question) in prompt.questions.indexed)
      {
        'questionId': _questionId(index),
        // The Control UI writes it before the answer. Twelve characters are all
        // that the protocol has room for.
        'header': _start(say('Answer'), 12),
        'question': question.text,
        'options': [
          for (final choice in question.choices) {'label': choice},
        ],
        if (question.allowsSeveral) 'multiSelect': true,
        // An answer in own words is always possible.
        'isOther': true,
      },
  ],
  'agentId': prompt.agentId,
  if (place.sessionKey.isNotEmpty) 'sessionKey': place.sessionKey,
  'runId': ?place.runId,
  'createdAtMs': prompt.createdAt.millisecondsSinceEpoch,
  'expiresAtMs': _expiry(prompt),
  if (settled == null) 'status': 'pending' else ..._questionEnd(settled),
};

/// `question.resolved`.
JsonMap questionOutcome(SettledPrompt settled) => {
  'id': settled.prompt.id,
  ..._questionEnd(settled),
};

String _start(String text, int max) =>
    text.length <= max ? text : text.substring(0, max);

JsonMap _questionEnd(SettledPrompt settled) => {
  'status': settled.isCancelled
      ? 'cancelled'
      : switch (settled.by) {
          PromptSettledBy.answer => 'answered',
          PromptSettledBy.timeout => 'expired',
          PromptSettledBy.stop || PromptSettledBy.policy => 'cancelled',
        },
  if (settled.by == PromptSettledBy.answer && !settled.isCancelled)
    // One given elsewhere is only in the chat.
    'answers': {'answers': settled.answers ?? const <String, Object?>{}},
  'resolvedBy': ?settled.answeredBy,
};

String _questionId(int index) => 'q${index + 1}';

/// Answers by our own question ids, from [given] by those of [questionRow].
/// Null when an answer is missing or one is for no question.
Map<String, String>? readAnswers(
  ClarifyPrompt prompt,
  Map<String, List<String>> given,
) {
  if (given.length != prompt.questions.length) return null;
  final answers = <String, String>{};
  for (final (index, question) in prompt.questions.indexed) {
    final values = given[_questionId(index)];
    if (values == null || values.isEmpty) return null;
    if (values.length > 1 && !question.allowsSeveral) return null;
    answers[question.id] = values.join(', ');
  }
  return answers;
}
