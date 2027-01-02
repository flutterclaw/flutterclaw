import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/principal.dart';
import '../../kernel/kernel.dart';
import 'skill_library.dart';

/// Tools an agent can use, and the toolsets they belong to.
typedef ToolReach = ({Set<String> tools, Set<String> toolsets});

/// What [agentId] can use on this phone right now. [offered] restricts it to
/// the tools of one session; `tool_search` among them opens up all others.
ToolReach toolsWithin(Kernel kernel, String agentId, {Set<String>? offered}) {
  final isOpen = offered == null || offered.contains('tool_search');
  final usable = [
    for (final view in kernel.tools.toolsOf(agentId))
      if (view.isEnabled &&
          view.isAvailable &&
          (isOpen || offered.contains(view.descriptor.name)))
        view.descriptor,
  ];
  return (
    tools: {for (final tool in usable) tool.name, ...?offered},
    toolsets: {for (final tool in usable) tool.toolset},
  );
}

/// Whether [agentId] can run commands when it works for [by]. [offered] are the
/// tools of its conversation, as for [toolsWithin].
bool canRunCommands(
  Kernel kernel,
  String agentId, {
  required Principal by,
  Iterable<String>? offered,
}) =>
    (offered == null ||
        offered.contains(_linux) ||
        offered.contains('tool_search')) &&
    kernel.tools
        .toolsOf(agentId, by: by)
        .any(
          (view) =>
              view.descriptor.name == _linux &&
              view.isEnabled &&
              view.isAvailable,
        );

/// What [skill] needs and does not find here, or null when it can work.
SkillNeed? needOf(Kernel kernel, StoredSkill skill, ToolReach reach) {
  final platforms = skill.document.platforms;
  final here = kernel.host.status.platform;
  // Null on a system that cannot have it, not where it is only not installed.
  final canHaveLinux = kernel.host.shell != null;
  final hasLinux = canHaveLinux && reach.toolsets.contains(_linux);
  if (platforms.isNotEmpty && !platforms.contains(here)) {
    if (!platforms.contains('linux') || !canHaveLinux) {
      return SkillNeed(SkillNeedKind.platform, names: platforms);
    }
    if (!hasLinux) return const SkillNeed(SkillNeedKind.linux);
  }
  final conditions = skill.document.conditions;
  final missing = {
    ...conditions.requiresToolsets.where(
      (name) => !reach.toolsets.contains(name),
    ),
    ...conditions.requiresTools.where((name) => !reach.tools.contains(name)),
  };
  if (missing.isEmpty) return null;
  return canHaveLinux && missing.contains(_linux)
      ? const SkillNeed(SkillNeedKind.linux)
      : SkillNeed(SkillNeedKind.tools, names: missing.toList());
}

/// The toolset that runs commands, and its first tool.
const String _linux = 'terminal';

/// [need] as a sentence.
String tellNeed(SkillNeed need, Phrases say) => switch (need.kind) {
  SkillNeedKind.linux => say('Needs the Linux sandbox.'),
  SkillNeedKind.platform => say('Made for {names}.', {
    'names': say.list(need.names.map(_platformName)),
  }),
  SkillNeedKind.tools => say('Needs tools that are not available: {names}', {
    'names': need.names.join(', '),
  }),
};

String _platformName(String platform) => switch (platform) {
  'macos' || 'darwin' => 'macOS',
  'ios' => 'iOS',
  'android' => 'Android',
  'windows' || 'win32' => 'Windows',
  'linux' => 'Linux',
  _ => platform,
};
