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

/// Why [skill] cannot work here, or null when it can.
String? whyUnfit(Kernel kernel, StoredSkill skill, ToolReach reach) {
  final platforms = skill.document.platforms;
  final here = kernel.host.status.platform;
  if (platforms.isNotEmpty && !platforms.contains(here)) {
    if (!platforms.contains('linux')) {
      return kernel.say('Made for {names}.', {
        'names': kernel.say.list(platforms.map(_platformName)),
      });
    }
    if (kernel.host.shell == null) {
      return kernel.say('Needs the Linux sandbox.');
    }
  }
  final conditions = skill.document.conditions;
  final missing = [
    ...conditions.requiresToolsets.where(
      (name) => !reach.toolsets.contains(name),
    ),
    ...conditions.requiresTools.where((name) => !reach.tools.contains(name)),
  ];
  if (missing.isNotEmpty) {
    return kernel.say('Needs tools that are not available: {names}', {
      'names': missing.join(', '),
    });
  }
  return null;
}

String _platformName(String platform) => switch (platform) {
  'macos' || 'darwin' => 'macOS',
  'ios' => 'iOS',
  'android' => 'Android',
  'windows' || 'win32' => 'Windows',
  _ => platform,
};
