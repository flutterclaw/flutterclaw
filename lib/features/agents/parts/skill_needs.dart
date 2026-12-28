import 'package:fc_client/fc_client.dart' show SkillLack, SkillLackKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/abilities.dart';
import '../../../app/look/tool_names.dart';
import '../../../app/look/toolsets.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'known_agent.dart';
import 'skill_shelf.dart';

const String _linux = 'terminal';

extension SkillNeedWords on Words {
  /// What [skill] lacks, in a few words. Null when it lacks nothing.
  String? lackOf(Skill skill) => switch (skill.need) {
    SkillNeed(kind: SkillNeedKind.linux) => agentsSkillNeeds(abilityShell),
    SkillNeed(kind: SkillNeedKind.tools, :final names) => agentsSkillNeeds(
      list([for (final name in names) nameOfTool(name)]),
    ),
    _ => switch (skill.lacks.firstOrNull) {
      final lack? => lackElsewhere(lack),
      null => skill.unavailableReason,
    },
  };

  /// What a skill lacks on another machine. Names are those of the machine.
  String lackElsewhere(SkillLack lack) {
    final name = revealed(lack.name);
    return switch (lack.kind) {
      SkillLackKind.program => agentsSkillLacksProgram(name),
      SkillLackKind.setting => agentsSkillLacksSetting(name),
      SkillLackKind.system => agentsSkillLacksSystem(_system(name)),
      SkillLackKind.other => agentsSkillNeeds(name),
    };
  }

  static String _system(String name) => switch (name) {
    'darwin' || 'macos' => 'macOS',
    'linux' => 'Linux',
    'win32' || 'windows' => 'Windows',
    _ => name,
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
          for (final lack in [
            ...skill.lacks.map(words.lackElsewhere),
            ?skill.unavailableReason,
          ])
            FcRow(icon: FcIcon.warning, iconTone: FcTone.needsYou, title: lack),
        ],
      },
    );
  }

  Widget _tool(BuildContext context, String name) => FcRow(
    icon: abilityOfTool(name)?.icon ?? iconOfToolset(name),
    title: context.words.nameOfTool(name),
    subtitle: context.words.agentsSkillLacksTool(agent.name),
    onTap: () => context.open(AbilitiesSpot(agent.machineId, agent.id)),
  );
}
