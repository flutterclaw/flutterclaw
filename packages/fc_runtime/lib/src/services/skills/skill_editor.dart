import '../../api/catalog.dart';

/// Who changes a skill. The agent must leave pinned skills alone.
enum SkillAuthor { user, agent }

/// The part of the skill service that the skill tools use, in addition to
/// `SkillService`.
abstract interface class SkillEditor {
  SkillInfo? find(String agentId, String name);

  /// Text of `SKILL.md`, or of the supporting file [file]. Counts as a use of
  /// the skill, unlike `SkillService.read`.
  String view(String agentId, String name, {String? file});

  /// Creates a skill or replaces its `SKILL.md`. [category] is the directory a
  /// new one goes to.
  Future<SkillInfo> save(
    String agentId,
    String name,
    String text, {
    required SkillAuthor by,
    String? category,
  });

  /// Writes a supporting file below `references/`, `templates/`, `scripts/` or
  /// `assets/`; null deletes it.
  Future<SkillInfo> saveFile(
    String agentId,
    String name,
    String file,
    String? text, {
    required SkillAuthor by,
  });

  Future<void> removeBy(String agentId, String name, {required SkillAuthor by});

  Future<void> setPinned(String agentId, String name, {required bool pinned});

  /// What the check of a downloaded skill found, as sentences.
  List<String> warningsOf(String agentId, String name);
}
