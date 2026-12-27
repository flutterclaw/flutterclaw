import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// Something an agent wants to know before it goes on: one to three questions
/// that are answered together.
@immutable
final class QuestionRequest {
  const QuestionRequest({
    required this.id,
    required this.questions,
    this.message,
    this.agentId,
    this.sessionKey,
    this.runId,
    this.createdAt,
    this.expiresAt,
    this.isPending = true,
  });

  static QuestionRequest? tryParse(JsonMap json) {
    final id = json.text('id');
    if (id == null) return null;
    return QuestionRequest(
      id: id,
      message: json.text('message'),
      questions: [
        for (final q in json.objects('questions')) ?AgentQuestion.tryParse(q),
      ],
      agentId: json.text('agentId'),
      sessionKey: json.text('sessionKey'),
      runId: json.text('runId'),
      createdAt: readMs(json, 'createdAtMs'),
      expiresAt: readMs(json, 'expiresAtMs'),
      isPending: (json.text('status') ?? 'pending') == 'pending',
    );
  }

  final String id;
  final List<AgentQuestion> questions;
  final String? message;
  final String? agentId;
  final String? sessionKey;
  final String? runId;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final bool isPending;
}

/// One question.
@immutable
final class AgentQuestion {
  const AgentQuestion({
    required this.id,
    required this.text,
    this.header = '',
    this.options = const [],
    this.allowsSeveral = false,
    this.allowsOther = false,
    this.allowsNothing = false,
    this.isSecret = false,
    this.url,
  });

  static AgentQuestion? tryParse(JsonMap json) {
    final id = json.text('questionId');
    if (id == null) return null;
    return AgentQuestion(
      id: id,
      header: json.str('header') ?? '',
      text: json.str('question') ?? '',
      options: [
        for (final o in json.objects('options'))
          if (o.text('label') case final label?)
            QuestionOption(
              label: label,
              value: o.text('value') ?? label,
              description: o.text('description'),
            ),
      ],
      allowsSeveral: json.flag('multiSelect'),
      allowsOther: json.flag('isOther'),
      allowsNothing: json.flag('allowEmpty'),
      isSecret: json.flag('isSecret'),
      url: json.text('url'),
    );
  }

  final String id;
  final String text;

  /// At most twelve characters.
  final String header;

  /// Empty for a question that wants free text.
  final List<QuestionOption> options;
  final bool allowsSeveral;

  /// Whether an answer of one's own is allowed next to [options].
  final bool allowsOther;
  final bool allowsNothing;

  /// Whether the answer must be hidden while typing and never be logged.
  final bool isSecret;

  /// A page to open for the answer.
  final String? url;
}

@immutable
final class QuestionOption {
  const QuestionOption({
    required this.label,
    required this.value,
    this.description,
  });

  final String label;

  /// What to send as the answer.
  final String value;
  final String? description;
}
