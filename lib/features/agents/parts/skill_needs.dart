import 'package:fc_client/fc_client.dart'
    show SkillLack, SkillLackKind, Trouble, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart' show SkillFault, SkillRevoked;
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
import 'adapt_skill.dart';
import 'known_agent.dart';
import 'skill_shelf.dart';

const String _linux = 'terminal';

extension SkillNeedWords on Words {
  /// What [skill] lacks, in a few words. Null when it lacks nothing.
  String? lackOf(Skill skill) => switch (skill.need) {
    final need? when need.kind != SkillNeedKind.platform => needed(need),
    _ => switch (skill.lacks.firstOrNull) {
      final lack? => lackElsewhere(lack),
      null => skill.unavailableReason,
    },
  };

  /// Why a skill could not be installed, or why none can be looked for.
  String skillTrouble(Trouble trouble) {
    if (trouble.reason == SkillRevoked.name) return agentsSkillRevoked;
    return switch (SkillFault.values.asNameMap()[trouble.reason]) {
      SkillFault.harmful => agentsSkillHarmful,
      SkillFault.withheld => agentsSkillWithheld,
      SkillFault.missing => agentsSkillMissing,
      SkillFault.unusable => agentsSkillUnusable,
      SkillFault.tooLarge => agentsSkillTooLarge,
      SkillFault.nameTaken => agentsSkillOtherTaken,
      SkillFault.unreachable when trouble.kind == TroubleKind.unreachable =>
        agentsSkillNoAnswer,
      _ => this.trouble(trouble),
    };
  }

  /// [need] in a few words.
  String needed(SkillNeed need) => switch (need.kind) {
    SkillNeedKind.linux => agentsSkillNeeds(abilityShell),
    SkillNeedKind.tools => agentsSkillNeeds(
      list([for (final name in need.names) nameOfTool(name)]),
    ),
    SkillNeedKind.platform => agentsSkillLacksSystem(
      list([for (final name in need.names) _system(revealed(name))]),
    ),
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
    final lacks = FcSection(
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
    if (skill.need == null ||
        !agent.isOurs ||
        skill.origin == SkillOrigin.app) {
      return lacks;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        lacks,
        FcSection(
          footer: words.agentsSkillAdaptMore(agent.name),
          children: [
            FcButtonRow(
              label: words.agentsSkillAdapt,
              onPressed: () => showAdaptSkill(context, agent, skill),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tool(BuildContext context, String name) => FcRow(
    icon: abilityOfTool(name)?.icon ?? iconOfToolset(name),
    title: context.words.nameOfTool(name),
    subtitle: context.words.agentsSkillLacksTool(agent.name),
    onTap: () => context.open(AbilitiesSpot(agent.machineId, agent.id)),
  );
}
