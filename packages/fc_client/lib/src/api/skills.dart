import 'package:meta/meta.dart';

import 'live.dart';

@immutable
final class SkillSummary {
  const SkillSummary({
    required this.id,
    required this.name,
    this.description,
    this.emoji,
    this.category,
    this.isEnabled = true,
    this.missing = const [],
  });

  /// As the machine wants it back.
  final String id;
  final String name;
  final String? description;
  final String? emoji;
  final String? category;
  final bool isEnabled;

  /// What has to be installed or set up before it works.
  final List<SkillLack> missing;
}

enum SkillLackKind {
  /// A program on the machine.
  program,

  /// A setting of the machine, such as a key.
  setting,

  /// Another operating system.
  system,

  /// What this version does not know.
  other,
}

/// One thing a skill needs and does not find on its machine.
@immutable
final class SkillLack {
  const SkillLack(this.kind, this.name);

  final SkillLackKind kind;

  /// As the machine calls it, such as `ffmpeg`.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is SkillLack && other.kind == kind && other.name == name;

  @override
  int get hashCode => Object.hash(kind, name);
}

/// The skills of one machine.
abstract interface class SkillBook {
  /// Whether a skill is on or off for all agents of the machine at once.
  bool get isForAllAgents;

  /// Skills of [agentId], followed until the last listener is gone.
  Live<List<SkillSummary>> of(String agentId);

  /// Reads them again. Throws a `Trouble` when that is not possible: an empty list
  /// alone does not tell that there are none.
  Future<void> refresh(String agentId);

  Future<void> setEnabled(
    String agentId,
    String skillId, {
    required bool enabled,
  });

  /// The instructions in Markdown. Null when the machine does not give them
  /// away.
  Future<String?> read(String agentId, String skillId);
}
