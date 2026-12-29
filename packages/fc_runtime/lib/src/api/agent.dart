import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

/// In the data of a tool result: the id of the agent that the user asked to have
/// instead, for the program that shows the chat.
const String answersNext = 'answers_next';

/// Who decides about actions that need approval.
enum ApprovalMode {
  /// Always ask the user.
  manual,

  /// Let a second model approve what is clearly harmless and in line with the
  /// request, and ask the user about the rest.
  smart,

  /// Never ask. Actions on the hard floor stay blocked.
  off,
}

/// A long-lived assistant with its own personality, memory, workspace and
/// conversations. Hermes calls it a profile.
@immutable
final class AgentProfile {
  const AgentProfile({
    required this.id,
    required this.name,
    required this.home,
    required this.workspace,
    required this.createdAt,
    this.emoji = '',
    this.hue = 0,
    this.description = '',
    this.isDefault = false,
    this.model,
    this.fallbacks,
    this.effort,
    this.temperature,
    this.maxOutputTokens,
    this.approvalMode = ApprovalMode.manual,
    this.disabledToolsets = const {},
    this.maxTurns = 120,
    this.isNew = false,
    this.revision = 1,
  });

  /// Short, unique and permanent: lowercase letters, digits, `-` and `_`,
  /// starting with a letter or digit, at most 64 characters. The first agent of
  /// a phone is called `default`, and it keeps that id when another one becomes
  /// the default agent.
  final String id;

  /// Name chosen by the user.
  final String name;
  final String emoji;

  /// Index of the agent's color in the design system, from 0 to 9.
  final int hue;
  final String description;
  final bool isDefault;

  /// Null uses the default model of the runtime.
  final ModelRef? model;

  /// Models to try when [model] fails, chosen by the user. Empty means that no
  /// other model ever answers. Null while the user has not decided: then those
  /// of the configuration apply, see `ModelService.standInsOf`.
  final List<ModelRef>? fallbacks;
  final ReasoningEffort? effort;

  /// How varied the answers are, from 0 to 2. Null leaves it to the model.
  /// Models that do not take it ignore it.
  final double? temperature;

  /// The longest answer in tokens. Null leaves it to the model.
  final int? maxOutputTokens;

  /// The mode that applies: that of the agent, or `approvals.mode` of the
  /// configuration when it has none of its own.
  final ApprovalMode approvalMode;
  final Set<String> disabledToolsets;

  /// Model calls allowed in one turn: the agent's own limit, or
  /// `agent.max_turns` of the configuration.
  final int maxTurns;

  /// Directory of `SOUL.md`, `MEMORY.md`, `USER.md` and `skills/`.
  final String home;

  /// Directory file tools work in.
  final String workspace;
  final DateTime createdAt;

  /// Whether it has not met its user yet: it begins the first conversation, see
  /// `PromptService.beginFirstConversation`. Only the runtime changes it, and
  /// [revision] stays the same.
  final bool isNew;
  final int revision;

  static const Object _keep = Object();

  AgentProfile copyWith({
    String? name,
    String? emoji,
    int? hue,
    String? description,
    bool? isDefault,
    Object? model = _keep,
    Object? fallbacks = _keep,
    Object? effort = _keep,
    Object? temperature = _keep,
    Object? maxOutputTokens = _keep,
    ApprovalMode? approvalMode,
    Set<String>? disabledToolsets,
    int? maxTurns,
    int? revision,
  }) => AgentProfile(
    id: id,
    name: name ?? this.name,
    home: home,
    workspace: workspace,
    createdAt: createdAt,
    emoji: emoji ?? this.emoji,
    hue: hue ?? this.hue,
    description: description ?? this.description,
    isDefault: isDefault ?? this.isDefault,
    model: identical(model, _keep) ? this.model : model as ModelRef?,
    fallbacks: identical(fallbacks, _keep)
        ? this.fallbacks
        // An empty list that is written here has no type of its own.
        : (fallbacks as List<Object?>?)?.cast<ModelRef>(),
    effort: identical(effort, _keep) ? this.effort : effort as ReasoningEffort?,
    temperature: identical(temperature, _keep)
        ? this.temperature
        : temperature as double?,
    maxOutputTokens: identical(maxOutputTokens, _keep)
        ? this.maxOutputTokens
        : maxOutputTokens as int?,
    approvalMode: approvalMode ?? this.approvalMode,
    disabledToolsets: disabledToolsets ?? this.disabledToolsets,
    maxTurns: maxTurns ?? this.maxTurns,
    isNew: isNew,
    revision: revision ?? this.revision,
  );
}

/// Stands in `agent.json` for an empty list of [AgentProfile.fallbacks].
///
/// An empty list itself does not say that the user wants none: it was written
/// for agents whose user had never thought about it.
const String noFallbacks = 'never';

/// [AgentProfile.fallbacks] as `agent.json` has them.
List<ModelRef>? fallbacksInFile(Object? value) {
  if (value == noFallbacks) return const [];
  final models = [
    if (value is List<Object?>)
      for (final item in value)
        if (item is String) ?ModelRef.tryParse(item),
  ];
  return models.isEmpty ? null : models;
}

/// A new agent as the user described it. One without a [description] and a [soul]
/// asks its user who it should be, see [AgentProfile.isNew].
@immutable
final class AgentDraft {
  const AgentDraft({
    required this.name,
    this.id,
    this.emoji = '',
    this.hue,
    this.description = '',
    this.soul,
    this.model,
    this.copyFrom,
  });

  final String name;

  /// Null derives one from [name].
  final String? id;
  final String emoji;

  /// Null picks the least used color.
  final int? hue;
  final String description;

  /// Text of `SOUL.md`. Null uses the standard one.
  final String? soul;
  final ModelRef? model;

  /// Id of an agent whose settings and skills to copy. Memory and
  /// conversations are never copied.
  final String? copyFrom;
}

/// The files that make up an agent's mind, all Markdown in its home directory.
enum AgentDocument {
  /// Personality and values, written by the user.
  soul('SOUL.md'),

  /// Standing instructions for the workspace.
  instructions('AGENTS.md'),

  /// Notes the agent keeps, one entry per `§`.
  memory('MEMORY.md'),

  /// What the agent knows about the user, same format.
  user('USER.md');

  const AgentDocument(this.fileName);

  final String fileName;
}
