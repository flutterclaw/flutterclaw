/// What Hermes asks, as the cards of the app. The open chat and the list of
/// requests use the same functions, so that one request looks the same in both.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' as hermes;

import '../../api/ask_bounds.dart';
import '../../api/asks.dart';
import '../../api/chat.dart';
import '../../api/timeline.dart';
import 'proposed_edit.dart';

/// The card for [prompt] of the chat [chat]. Its id is the prompt id.
Ask askOf(hermes.HermesPrompt prompt, ChatRef chat) => switch (prompt) {
  final hermes.ApprovalPrompt approval => approvalAskOf(approval, chat),
  final hermes.ClarifyPrompt clarify => questionAskOf(clarify, chat),
};

ApprovalAsk approvalAskOf(hermes.ApprovalPrompt prompt, ChatRef chat) {
  final raw = prompt.raw;
  final edit = prompt.diff == null ? proposedEditOf(raw) : null;
  final diff = prompt.diff ?? edit?.diff;
  final path = prompt.diffPath ?? prompt.path ?? edit?.path;
  final description = prompt.description;
  // Some questions have a name of their own. It is the machine that says it, so
  // it does not become the title of the card.
  final explanation = [
    ?raw.text('title'),
    if (description != prompt.command && description.isNotEmpty) description,
  ].join('\n');
  // The gateway of this app says what "always" covers in a field of its own,
  // and repeats it in `why` for the clients of Hermes.
  final covers = raw.text('covers');
  return ApprovalAsk(
    id: prompt.promptId,
    chat: chat,
    askedAt: prompt.createdAt,
    expiresAt: prompt.deadline,
    subject: _subjectOf(prompt, path, isChange: diff != null),
    toolName: prompt.toolName,
    toolAction: raw.text('tool_action'),
    action: boundedText(
      prompt.command.isNotEmpty
          ? prompt.command
          : (prompt.label ?? prompt.host ?? path ?? description),
    ),
    content: switch (raw.str('tool_content')) {
      final content? => boundedText(content),
      null => null,
    },
    explanation: explanation.isEmpty ? null : boundedText(explanation),
    recipients: boundedNames(prompt.effectRecipients),
    path: boundedName(path),
    diff: boundedChange(diff),
    site: boundedName(prompt.host),
    // `local` is the machine itself, which the card need not say.
    runsOn: prompt.runsOn == 'local' ? null : boundedName(prompt.runsOn),
    reason: covers == null ? prompt.why ?? prompt.risk : null,
    canBeUndone: _canBeUndone(prompt),
    choices: [for (final choice in prompt.choices) _choiceOf(choice)],
    alwaysCovers: covers ?? raw.text('pattern'),
    items: [
      for (final job in prompt.jobs)
        ApprovalItem(name: job.name, summary: job.summary),
    ],
    goesOnInApp: raw.flag('goes_on_in_app'),
  );
}

bool? _canBeUndone(hermes.ApprovalPrompt prompt) =>
    switch (prompt.raw['can_be_undone'] ??
    prompt.raw.object('effect')?['reversible']) {
      final bool said => said,
      _ => prompt.effectAction == 'delete' ? false : null,
    };

QuestionAsk questionAskOf(hermes.ClarifyPrompt prompt, ChatRef chat) =>
    QuestionAsk(
      id: prompt.promptId,
      chat: chat,
      askedAt: prompt.createdAt,
      expiresAt: prompt.deadline,
      questions: [
        for (final question in prompt.questions)
          Question(
            id: question.id,
            text: question.question,
            choices: [
              for (final choice in question.choices)
                QuestionChoice(
                  value: choice.value,
                  isRecommended: choice.isRecommended,
                ),
            ],
            allowsSeveral: question.multiSelect,
          ),
      ],
      given: {
        for (final question in prompt.questions)
          if (prompt.answers[question.id] case final answer?
              when answer.isNotEmpty)
            question.id: question.multiSelect
                ? hermes.ClarifyQuestion.splitAnswer(answer)
                : [answer],
      },
    );

/// A request for a password or a key, which has no card of its own in Hermes.
QuestionAsk secretAskOf(hermes.ServerRequest request, ChatRef chat) {
  final params = request.params;
  return QuestionAsk(
    id: request.id,
    chat: chat,
    questions: [
      Question(
        id: secretQuestionId,
        text:
            params.text('prompt') ??
            params.text('command') ??
            params.text('env_var') ??
            '',
        isSecret: true,
      ),
    ],
  );
}

/// The id of the one question of [secretAskOf].
const String secretQuestionId = 'value';

hermes.ApprovalChoice hermesChoiceOf(ApprovalChoice choice) => switch (choice) {
  ApprovalChoice.once => hermes.ApprovalChoice.once,
  ApprovalChoice.chat => hermes.ApprovalChoice.session,
  ApprovalChoice.always => hermes.ApprovalChoice.always,
  ApprovalChoice.deny => hermes.ApprovalChoice.deny,
};

/// The answers as Hermes wants them, one text per question. Null dismisses.
Map<String, String>? clarifyAnswersOf(
  hermes.ClarifyPrompt prompt,
  Map<String, List<String>>? answers,
) {
  if (answers == null) return null;
  return {
    for (final question in prompt.questions)
      if (answers[question.id] case final values? when values.isNotEmpty)
        question.id: question.multiSelect
            ? hermes.ClarifyQuestion.joinAnswers(values)
            : values.first,
  };
}

/// How a request ended for which the machine gave [reason]: with the [choice]
/// of the client [by], or without an answer.
AskState endingOf(
  String reason, {
  required DateTime at,
  hermes.ApprovalChoice? choice,
  String? by,
}) => switch (reason) {
  'resolved' => AskAnswered(
    choice: choice == null ? null : _choiceOf(choice),
    by: by ?? '',
    at: at,
  ),
  'timeout' || 'timed_out' || 'expired' || 'deadline' => const AskOver(),
  _ => const AskOver(wasWithdrawn: true),
};

ApprovalChoice _choiceOf(hermes.ApprovalChoice choice) => switch (choice) {
  hermes.ApprovalChoice.once => ApprovalChoice.once,
  hermes.ApprovalChoice.session => ApprovalChoice.chat,
  hermes.ApprovalChoice.always => ApprovalChoice.always,
  hermes.ApprovalChoice.deny => ApprovalChoice.deny,
};

/// The tools of a phone that runs its agents itself.
const Set<String> _phoneTools = {
  'activity', 'alarm', 'calendar', 'camera', 'clipboard', 'compose', //
  'contacts', 'files_from_user', 'health', 'location', 'media',
  'notifications', 'notify', 'open', 'pdf', 'reminders', 'run_shortcut',
  'screen', 'share', 'signal',
};

/// Those whose request is a command or code.
const Set<String> _commandTools = {
  'terminal', 'process', 'execute_code', 'exec', 'bash', 'shell', //
};

ApprovalSubject _subjectOf(
  hermes.ApprovalPrompt prompt,
  String? path, {
  required bool isChange,
}) {
  final tool = prompt.toolName ?? '';
  // The event form calls it `approval_kind`, the request form `kind`.
  final kind = prompt.kind ?? prompt.raw.text('approval_kind');
  if (const {'spend', 'purchase', 'payment'}.contains(kind)) {
    return ApprovalSubject.purchase;
  }
  if (const {'send', 'draft'}.contains(prompt.effectAction)) {
    return ApprovalSubject.message;
  }
  if (tool.startsWith('device_') ||
      tool.startsWith('phone_') ||
      _phoneTools.contains(tool)) {
    return ApprovalSubject.phone;
  }
  if (isChange || prompt.effectAction == 'delete' && path != null) {
    return ApprovalSubject.file;
  }
  return switch (kind) {
    'network' => ApprovalSubject.webRequest,
    'schedule' || 'schedule_edit' || 'config' => ApprovalSubject.settings,
    'file' || 'write' || 'access' => ApprovalSubject.file,
    null || 'command'
        when prompt.command.isNotEmpty &&
            (tool.isEmpty || _commandTools.contains(tool)) =>
      ApprovalSubject.command,
    _ =>
      prompt.host != null
          ? ApprovalSubject.webRequest
          : path != null
          ? ApprovalSubject.file
          : ApprovalSubject.other,
  };
}
