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
  final List<String> missing;
}

/// The skills of one machine.
abstract interface class SkillBook {
  /// Skills of [agentId], followed until the last listener is gone.
  Live<List<SkillSummary>> of(String agentId);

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
