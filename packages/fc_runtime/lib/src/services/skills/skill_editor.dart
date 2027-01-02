import '../../api/catalog.dart';
import '../../api/runtime.dart';
import 'skill_scan.dart';
import 'skill_text.dart';

/// Who changes a skill. The agent must leave pinned skills alone.
enum SkillAuthor { user, agent }

/// What a download holds, before anything of it is installed.
typedef SkillPreview = ({
  String name,
  String description,
  String sourceUrl,
  int files,
  bool hasScripts,
  List<SkillFinding> findings,

  /// Tells this content from any other.
  String hash,
});

/// The skill service with what the skill tools need besides.
abstract interface class SkillEditor implements SkillService {
  SkillInfo? find(String agentId, String name);

  /// Text of `SKILL.md`, or of the supporting file [file]. Counts as a use of
  /// the skill, unlike `SkillService.read`.
  String view(String agentId, String name, {String? file});

  /// The whole `SKILL.md` for an agent that is going to follow it, with its
  /// files as [loadSkill] prepares them. Counts as a use as well.
  LoadedSkill load(String agentId, String name, {required String? workspace});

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

  /// Downloads and checks what [reference] names, and installs nothing.
  Future<SkillPreview> preview(String reference);

  /// Like `SkillService.install`, but refused when the download is another one
  /// than the [preview] with [hash]: the user agreed to that one.
  Future<SkillInfo> installShown(
    String agentId,
    String reference,
    String? hash,
  );
}
