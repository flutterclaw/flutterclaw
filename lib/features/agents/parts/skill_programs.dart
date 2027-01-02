import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import 'known_agent.dart';
import 'skill_shelf.dart';

/// The programs that [skill] says it uses. Whether they are there is not looked
/// up, because Linux would have to start for it.
class SkillPrograms extends ConsumerWidget {
  const SkillPrograms({required this.skill, required this.agent, super.key});

  final Skill skill;
  final KnownAgent agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final linux = ref.watch(linuxProvider).state.watch(context);
    return FcSection(
      header: words.agentsSkillPrograms,
      footer: linux is LinuxUnsupported
          ? words.agentsSkillProgramsNowhere(agent.name)
          : words.agentsSkillProgramsMore(agent.name),
      children: [
        for (final any in skill.programs)
          FcRow(
            title: any.length == 1
                ? any.single
                : words.agentsSkillProgramOneOf(words.list(any)),
          ),
      ],
    );
  }
}
