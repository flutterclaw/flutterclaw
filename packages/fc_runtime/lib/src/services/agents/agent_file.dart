import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import '../../api/agent.dart';

/// Contents of `agent.json`.
///
/// The turn limit and the approval mode are stored only when the user chose
/// them for this agent, so that a change of the global setting reaches all
/// others.
@immutable
final class AgentFile {
  const AgentFile({
    required this.name,
    required this.createdAt,
    this.emoji = '',
    this.hue = 0,
    this.description = '',
    this.model,
    this.fallbacks,
    this.effort,
    this.temperature,
    this.maxOutputTokens,
    this.approvalMode,
    this.disabledToolsets = const {},
    this.maxTurns,
    this.isNew = false,
    this.revision = 1,
    this.unknown = const {},
  });

  factory AgentFile.fromJson(
    JsonMap json, {
    required String fallbackName,
    required DateTime fallbackCreatedAt,
  }) => AgentFile(
    name: json.text('name') ?? fallbackName,
    createdAt: switch (json.number('created_at')) {
      final at? => dateTimeFromEpochSeconds(at),
      null => fallbackCreatedAt,
    },
    emoji: json.str('emoji') ?? '',
    hue: (json.integer('hue') ?? 0).clamp(0, 9),
    description: json.str('description') ?? '',
    model: ModelRef.tryParse(json.str('model') ?? ''),
    fallbacks: fallbacksInFile(json['fallbacks']),
    effort: ReasoningEffort.values.asNameMap()[json.str('effort')],
    temperature: json.number('temperature'),
    maxOutputTokens: json.integer('max_output_tokens'),
    approvalMode: ApprovalMode.values.asNameMap()[json.str('approval_mode')],
    disabledToolsets: json.strings('disabled_toolsets').toSet(),
    maxTurns: json.integer('max_turns'),
    isNew: json.flag('is_new'),
    revision: json.integer('revision') ?? 1,
    unknown: {
      for (final entry in json.entries)
        if (!_known.contains(entry.key)) entry.key: entry.value,
    },
  );

  static const Set<String> _known = {
    'name',
    'created_at',
    'emoji',
    'hue',
    'description',
    'model',
    'fallbacks',
    'effort',
    'temperature',
    'max_output_tokens',
    'approval_mode',
    'disabled_toolsets',
    'max_turns',
    'is_new',
    'revision',
  };

  final String name;
  final DateTime createdAt;
  final String emoji;
  final int hue;
  final String description;
  final ModelRef? model;

  /// Null while the user has not decided, and then not in the file.
  final List<ModelRef>? fallbacks;
  final ReasoningEffort? effort;
  final double? temperature;
  final int? maxOutputTokens;
  final ApprovalMode? approvalMode;
  final Set<String> disabledToolsets;
  final int? maxTurns;

  /// See [AgentProfile.isNew].
  final bool isNew;
  final int revision;

  /// Keys written by a newer version, kept as they are.
  final JsonMap unknown;

  /// The same agent after it has met its user.
  AgentFile get met => AgentFile(
    name: name,
    createdAt: createdAt,
    emoji: emoji,
    hue: hue,
    description: description,
    model: model,
    fallbacks: fallbacks,
    effort: effort,
    temperature: temperature,
    maxOutputTokens: maxOutputTokens,
    approvalMode: approvalMode,
    disabledToolsets: disabledToolsets,
    maxTurns: maxTurns,
    revision: revision,
    unknown: unknown,
  );

  JsonMap toJson() => {
    ...unknown,
    ...withoutNulls({
      'name': name,
      'emoji': emoji,
      'hue': hue,
      'description': description,
      'model': model?.toString(),
      'fallbacks': switch (fallbacks) {
        null => null,
        [] => noFallbacks,
        final models => [for (final model in models) '$model'],
      },
      'effort': effort?.name,
      'temperature': temperature,
      'max_output_tokens': maxOutputTokens,
      'approval_mode': approvalMode?.name,
      'disabled_toolsets': disabledToolsets.toList()..sort(),
      'max_turns': maxTurns,
      'is_new': isNew ? true : null,
      'created_at': createdAt.epochSeconds,
      'revision': revision,
    }),
  };
}
