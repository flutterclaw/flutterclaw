import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/abilities.dart';
import '../../../app/look/toolsets.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'known_agent.dart';
import 'skill_shelf.dart';
import 'toolsets_of_agent.dart';

const String _linux = 'terminal';

extension SkillNeedWords on Words {
  /// What [skill] lacks, in a few words. Null when it lacks nothing.
  String? lackOf(Skill skill) => switch (skill.need) {
    SkillNeed(kind: SkillNeedKind.linux) => agentsSkillNeeds(abilityShell),
    SkillNeed(kind: SkillNeedKind.tools, :final names) => agentsSkillNeeds(
      list([for (final name in names) toolOrSet(name)]),
    ),
    _ => skill.missing.firstOrNull,
  };

  /// A skill names single tools as well as sets of them.
  String toolOrSet(String name) => switch (abilityOfTool(name)) {
    final ability? => this.ability(ability),
    null => toolset(name),
  };

  /// Why commands do not work, and what a tap does.
  String linuxLack(LinuxState state) => switch (state) {
    LinuxInstalling() => agentsLacksLinuxYet,
    LinuxBroken() => agentsLacksLinuxBroken,
    _ => agentsLacksLinux,
  };
}

/// What [skill] needs before its agent can use it, with the way there.
class SkillNeeds extends ConsumerWidget {
  const SkillNeeds({required this.skill, required this.agent, super.key});

  final Skill skill;
  final KnownAgent agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final linux = ref.watch(linuxProvider).state.watch(context);
    return FcSection(
      header: words.agentsToolsLacking,
      children: switch (skill.need) {
        // Installed, so it is this agent that may not use it.
        SkillNeed(kind: SkillNeedKind.linux) when linux is LinuxReady => [
          _tool(context, _linux),
        ],
        SkillNeed(kind: SkillNeedKind.linux) => [
          FcRow(
            icon: iconOfToolset(_linux),
            title: words.abilityShell,
            subtitle: words.linuxLack(linux),
            onTap: () => context.open(const LinuxSpot()),
          ),
        ],
        SkillNeed(kind: SkillNeedKind.tools, :final names) => [
          for (final name in names)
            if (name == _linux && linux is LinuxUnsupported)
              FcRow(
                icon: iconOfToolset(_linux),
                title: words.abilityShell,
                subtitle: words.agentsSkillLacksHere,
              )
            else
              _tool(context, name),
        ],
        _ => [
          for (final missing in skill.missing)
            FcRow(
              icon: FcIcon.warning,
              iconTone: FcTone.needsYou,
              title: missing,
            ),
        ],
      },
    );
  }

  Widget _tool(BuildContext context, String name) => FcRow(
    icon: abilityOfTool(name)?.icon ?? iconOfToolset(name),
    title: context.words.toolOrSet(name),
    subtitle: context.words.agentsSkillLacksTool(agent.name),
    onTap: () => context.open(AbilitiesSpot(agent.machineId, agent.id)),
  );
}
