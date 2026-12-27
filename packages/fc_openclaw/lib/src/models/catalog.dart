import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// One step of a model's effort setting, such as `off`, `low` or `high`.
@immutable
final class ThinkingLevel {
  const ThinkingLevel(this.id, this.label);

  static List<ThinkingLevel> listFrom(JsonMap json, String key) => [
    for (final level in json.objects(key))
      if (level.text('id') case final id?)
        ThinkingLevel(id, level.text('label') ?? id),
  ];

  final String id;
  final String label;
}

/// An agent of the gateway.
@immutable
final class AgentInfo {
  const AgentInfo({
    required this.id,
    this.name,
    this.emoji,
    this.avatarUrl,
    this.primaryModel,
    this.workspace,
    this.thinkingLevels = const [],
    this.thinkingDefault,
  });

  factory AgentInfo.fromJson(JsonMap json) {
    final identity = json.object('identity') ?? const {};
    return AgentInfo(
      id: json.requireStr('id'),
      name: identity.text('name') ?? json.text('name'),
      emoji: identity.text('emoji'),
      avatarUrl: identity.text('avatarUrl') ?? identity.text('avatar'),
      primaryModel: json.object('model')?.text('primary') ?? json.text('model'),
      workspace: json.text('workspace'),
      thinkingLevels: ThinkingLevel.listFrom(json, 'thinkingLevels'),
      thinkingDefault: json.text('thinkingDefault'),
    );
  }

  final String id;
  final String? name;
  final String? emoji;
  final String? avatarUrl;

  /// `provider/model`.
  final String? primaryModel;

  /// Folder on the gateway's computer.
  final String? workspace;
  final List<ThinkingLevel> thinkingLevels;
  final String? thinkingDefault;

  String get displayName => name ?? id;
}

/// The agents and which of them answers by default.
@immutable
final class AgentList {
  const AgentList({required this.defaultId, required this.agents});

  factory AgentList.fromJson(JsonMap json) => AgentList(
    defaultId: json.text('defaultId') ?? 'main',
    agents: [
      for (final a in json.objects('agents'))
        if (a.text('id') != null) AgentInfo.fromJson(a),
    ],
  );

  final String defaultId;
  final List<AgentInfo> agents;
}

/// A model the gateway can use.
@immutable
final class ModelInfo {
  const ModelInfo({
    required this.id,
    required this.provider,
    required this.name,
    this.contextWindow,
    this.canReason = false,
    this.isAvailable = true,
    this.tags = const [],
    this.thinkingLevels = const [],
    this.thinkingDefault,
  });

  factory ModelInfo.fromJson(JsonMap json) {
    final id = json.requireStr('id');
    return ModelInfo(
      id: id,
      provider: json.text('provider') ?? '',
      name: json.text('name') ?? id,
      contextWindow: json.integer('contextWindow'),
      canReason: json.flag('reasoning'),
      isAvailable: json.flag('available', orElse: true),
      tags: json.strings('tags'),
      thinkingLevels: ThinkingLevel.listFrom(json, 'thinkingLevels'),
      thinkingDefault: json.text('thinkingDefault'),
    );
  }

  final String id;
  final String provider;
  final String name;

  /// In tokens.
  final int? contextWindow;
  final bool canReason;

  /// False when the gateway has no credentials for the provider.
  final bool isAvailable;
  final List<String> tags;
  final List<ThinkingLevel> thinkingLevels;
  final String? thinkingDefault;

  /// The form in which sessions and cron jobs name a model.
  String get ref => provider.isEmpty ? id : '$provider/$id';
}

/// A skill and what it still needs.
@immutable
final class SkillInfo {
  const SkillInfo({
    required this.key,
    required this.name,
    this.description = '',
    this.source,
    this.emoji,
    this.isBundled = false,
    this.isEnabled = true,
    this.isEligible = true,
    this.missing = const {},
  });

  factory SkillInfo.fromJson(JsonMap json) {
    final name = json.text('name') ?? json.requireStr('skillKey');
    final missing = json.object('missing') ?? const {};
    return SkillInfo(
      key: json.text('skillKey') ?? name,
      name: name,
      description: json.str('description') ?? '',
      source: json.text('source'),
      emoji: json.text('emoji'),
      isBundled: json.flag('bundled'),
      isEnabled: !json.flag('disabled'),
      isEligible: json.flag('eligible', orElse: true),
      missing: {
        for (final kind in missing.keys)
          if (missing.strings(kind) case final items when items.isNotEmpty)
            kind: items,
      },
    );
  }

  final String key;
  final String name;
  final String description;
  final String? source;
  final String? emoji;
  final bool isBundled;
  final bool isEnabled;

  /// Whether every requirement is met.
  final bool isEligible;

  /// Unmet requirements by kind: `bins`, `anyBins`, `env`, `config`, `os`.
  final Map<String, List<String>> missing;
}
