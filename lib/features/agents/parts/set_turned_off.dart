import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/toolsets.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'known_agent.dart';

extension TurnedOffSets on PhoneAgents {
  /// Whether [agentId] can use none of the tools in [toolset], because the user has
  /// turned them off for it or for all agents.
  Future<bool> isTurnedOff(String agentId, String toolset) async {
    final own = [
      for (final tool in (await tools(agentId)).tools)
        if (tool.descriptor.toolset == toolset) tool,
    ];
    return own.isNotEmpty && own.every((tool) => !tool.isEnabled);
  }
}

/// Says that a set of tools is turned off, and leads to where that was done.
class TurnedOffRow extends StatelessWidget {
  const TurnedOffRow({
    required this.own,
    required this.toolset,
    required this.text,
    super.key,
  });

  final OwnAgent own;
  final String toolset;
  final String text;

  @override
  Widget build(BuildContext context) {
    final OwnAgent(:agent, :profile) = own;
    return FcSection(
      children: [
        FcRow(
          icon: iconOfToolset(toolset),
          title: text,
          onTap: () => context.open(
            profile.disabledToolsets.contains(toolset)
                ? AbilitiesSpot(agent.machineId, profile.id)
                : AskingSpot(agent.machineId, profile.id),
          ),
        ),
      ],
    );
  }
}

/// Above the skills of an agent that may not read any.
class SkillsTurnedOff extends ConsumerWidget {
  const SkillsTurnedOff(this.agent, {super.key});

  static const String _toolset = 'skills';

  final KnownAgent agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (agent case KnownAgent(:final profile?, :final home?)) {
      final settings = ref.watch(thisPhoneProvider).settings.all.watch(context);
      return Loaded<bool>(
        load: () async {
          try {
            return await home.isTurnedOff(profile.id, _toolset);
          } on Trouble {
            // The list below says that the phone does not answer.
            return false;
          }
        },
        about: (profile.id, profile.disabledToolsets, settings.hash),
        waiting: const SizedBox.shrink(),
        builder: (context, isOff, _) => isOff
            ? TurnedOffRow(
                own: (agent: agent, profile: profile, home: home),
                toolset: _toolset,
                text: context.words.agentsSkillsSetOff(profile.name),
              )
            : const SizedBox.shrink(),
      );
    }
    return const SizedBox.shrink();
  }
}
