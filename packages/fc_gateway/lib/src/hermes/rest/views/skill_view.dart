import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Where Hermes clients think a skill comes from. What the user or the agent
/// wrote may be edited there.
String skillProvenance(String origin) => switch (origin) {
  'bundled' => 'bundled',
  'hub' => 'hub',
  _ => 'agent',
};

/// A skill as `GET /api/skills` lists it. Its folder is not shared.
JsonMap skillRow(SkillInfo skill) => {
  'name': skill.name,
  'description': skill.description,
  'category': skill.category,
  'path': null,
  'locked': skill.isPinned,
  'enabled': skill.isEnabled,
  'usage': skill.useCount,
  'provenance': skillProvenance(skill.origin),
};
