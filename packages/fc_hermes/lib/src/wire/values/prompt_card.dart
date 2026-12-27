import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// What the user can answer to an approval.
enum ApprovalChoice {
  once('once'),
  session('session'),
  always('always'),
  deny('deny');

  const ApprovalChoice(this.wireName);

  static ApprovalChoice? parse(String? name) =>
      wireEnum(values, name, (c) => c.wireName);

  final String wireName;
}

/// Something the agent waits for the user to answer.
///
/// Hermes delivers these in two ways: as events that are answered with a
/// method, and as requests on the socket that are answered with a response.
/// [requestId] tells them apart, so that the UI does not have to.
sealed class HermesPrompt {
  const HermesPrompt({
    required this.sessionId,
    required this.promptId,
    this.requestId,
    this.executionGeneration,
    this.createdAt,
    this.deadline,
  });

  /// Decodes the payload of an `approval.request` or `clarify.request` event,
  /// or an entry of a snapshot's prompt list. Null if it is neither or cannot
  /// be read, so that one strange prompt does not make a session unusable.
  static HermesPrompt? fromEventPayload(
    JsonMap json, {
    required String sessionId,
  }) {
    try {
      return switch (json.str('kind')) {
        'approval' => ApprovalPrompt.fromJson(json, sessionId: sessionId),
        'clarify' => ClarifyPrompt.fromJson(json, sessionId: sessionId),
        _ => null,
      };
    } on JsonShapeError {
      return null;
    }
  }

  final String sessionId;

  /// Identifies the prompt when it is answered and when it is settled.
  final String promptId;

  /// The id of the request on the socket, or null if the prompt came as an
  /// event.
  final String? requestId;
  final int? executionGeneration;
  final DateTime? createdAt;

  /// When the server answers by itself, with a refusal.
  final DateTime? deadline;
}

/// The agent asks for permission.
final class ApprovalPrompt extends HermesPrompt {
  const ApprovalPrompt({
    required super.sessionId,
    required super.promptId,
    super.requestId,
    super.executionGeneration,
    super.createdAt,
    super.deadline,
    this.command = '',
    this.description = '',
    this.choices = ApprovalChoice.values,
    this.kind,
    this.toolName,
    this.path,
    this.host,
    this.label,
    this.risk,
    this.why,
    this.runsOn,
    this.jobs = const [],
    this.effectAction,
    this.effectRecipients = const [],
    this.diffPath,
    this.diff,
    this.raw = const {},
  });

  factory ApprovalPrompt.fromJson(
    JsonMap json, {
    required String sessionId,
    String? requestId,
  }) {
    final effect = json.object('effect');
    final fileDiff = json.object('file_diff');
    return ApprovalPrompt(
      sessionId: sessionId,
      promptId:
          json.text('prompt_id') ??
          json.text('request_id') ??
          requestId ??
          (throw JsonShapeError('prompt_id', 'a string')),
      requestId: requestId,
      executionGeneration: json.integer('execution_generation'),
      createdAt: json.epoch('created_at'),
      deadline: json.epoch('deadline_at'),
      command: json.str('command') ?? '',
      description: json.str('description') ?? '',
      choices: _choices(json),
      // In an event `kind` says that it is an approval, not of what.
      kind: switch (json.text('kind')) {
        'approval' => null,
        final kind => kind,
      },
      toolName: json.text('tool_name'),
      path: json.text('path'),
      host: json.text('host'),
      label: json.text('label'),
      risk: json.text('risk'),
      why: json.text('why'),
      runsOn: json.text('runs_on'),
      jobs: [
        for (final job in json.objects('jobs'))
          if (job.integer('index') case final int index)
            ApprovalJob(
              index: index,
              name: job.str('name') ?? '',
              summary: job.str('summary') ?? '',
            ),
      ],
      effectAction: effect?.text('action'),
      effectRecipients: effect?.strings('recipients') ?? const [],
      diffPath: fileDiff?.text('path'),
      diff: fileDiff?.text('diff'),
      raw: json,
    );
  }

  final String command;
  final String description;

  /// The answers the server accepts, in the order it wants them shown.
  final List<ApprovalChoice> choices;

  /// `command`, `access`, `network`, `schedule`, …
  final String? kind;
  final String? toolName;
  final String? path;
  final String? host;
  final String? label;
  final String? risk;

  /// Why the server asks, in words for the user.
  final String? why;

  /// Where the command would run, for example `local` or `user_device`.
  final String? runsOn;

  /// Several jobs under one approval: the user can include some of them.
  final List<ApprovalJob> jobs;

  /// `send`, `draft` or `delete`, for actions with an effect outside.
  final String? effectAction;
  final List<String> effectRecipients;
  final String? diffPath;
  final String? diff;
  final JsonMap raw;

  static List<ApprovalChoice> _choices(JsonMap json) {
    final listed = [
      for (final name in json.strings('choices')) ?ApprovalChoice.parse(name),
    ];
    if (listed.isNotEmpty) return listed;
    return [
      ApprovalChoice.once,
      if (json.flag('allow_session', orElse: true)) ApprovalChoice.session,
      if (json.flag('allow_permanent')) ApprovalChoice.always,
      ApprovalChoice.deny,
    ];
  }
}

/// One of several jobs under an approval.
final class ApprovalJob {
  const ApprovalJob({
    required this.index,
    required this.name,
    required this.summary,
  });

  final int index;
  final String name;
  final String summary;
}

/// The agent asks one or more questions.
final class ClarifyPrompt extends HermesPrompt {
  const ClarifyPrompt({
    required super.sessionId,
    required super.promptId,
    required this.questions,
    super.requestId,
    super.executionGeneration,
    super.createdAt,
    super.deadline,
    this.answers = const {},
  });

  factory ClarifyPrompt.fromJson(
    JsonMap json, {
    required String sessionId,
    String? requestId,
  }) {
    final listed = json.objects('questions');
    return ClarifyPrompt(
      sessionId: sessionId,
      promptId:
          json.text('prompt_id') ??
          requestId ??
          (throw JsonShapeError('prompt_id', 'a string')),
      requestId: requestId,
      executionGeneration: json.integer('execution_generation'),
      createdAt: json.epoch('created_at'),
      deadline: json.epoch('deadline_at'),
      questions: listed.isEmpty
          ? [ClarifyQuestion.fromJson(json, id: 'q0')]
          : [for (final q in listed) ClarifyQuestion.fromJson(q)],
      answers: json.stringMap('answers'),
    );
  }

  final List<ClarifyQuestion> questions;

  /// Answers already locked in, here or on another client, by question id.
  /// Those of a [ClarifyQuestion.multiSelect] question are read with
  /// [ClarifyQuestion.splitAnswer].
  final Map<String, String> answers;
}

/// One question of a [ClarifyPrompt].
final class ClarifyQuestion {
  const ClarifyQuestion({
    required this.id,
    required this.question,
    this.choices = const [],
    this.multiSelect = false,
  });

  factory ClarifyQuestion.fromJson(JsonMap json, {String? id}) =>
      ClarifyQuestion(
        id: id ?? json.requireStr('qid'),
        question: json.requireStr('question'),
        choices: [
          for (final choice in json.strings('choices'))
            ClarifyChoice.parse(choice),
        ],
        multiSelect: json.flag('multi_select'),
      );

  final String id;
  final String question;

  /// Empty for a question answered in free text.
  final List<ClarifyChoice> choices;
  final bool multiSelect;

  /// The answer to a [multiSelect] question, also if only one value was
  /// chosen. The server takes any other text as one answer in free text.
  static String joinAnswers(Iterable<String> values) =>
      jsonEncode(values.toList());

  /// The values in an answer that [joinAnswers] or another client made.
  static List<String> splitAnswer(String answer) {
    try {
      if (jsonDecode(answer) case final List<Object?> values) {
        return values.whereType<String>().toList();
      }
    } on FormatException {
      // Free text.
    }
    return [answer];
  }
}

/// One answer the agent offers.
final class ClarifyChoice {
  const ClarifyChoice(this.value, {this.isRecommended = false});

  /// The agent marks its favourite by appending ` (Recommended)`. The mark is
  /// for display and must not be sent back.
  factory ClarifyChoice.parse(String label) => label.endsWith(_mark)
      ? ClarifyChoice(
          label.substring(0, label.length - _mark.length),
          isRecommended: true,
        )
      : ClarifyChoice(label);

  static const String _mark = ' (Recommended)';

  final String value;
  final bool isRecommended;
}
