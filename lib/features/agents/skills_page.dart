import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../words/words.dart';
import 'parts/known_agent.dart';
import 'parts/revisions.dart';
import 'parts/set_turned_off.dart';
import 'parts/skill_editor.dart';
import 'parts/skill_needs.dart';
import 'parts/skill_shelf.dart';
import 'parts/skills_of.dart';

/// What an agent has learned.
class SkillsPage extends StatelessWidget {
  const SkillsPage({required this.machineId, required this.agentId, super.key});

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent(
    machineId: machineId,
    agentId: agentId,
    builder: (context, agent) => _SkillsView(agent),
  );
}

class _SkillsView extends ConsumerStatefulWidget {
  const _SkillsView(this.agent);

  final KnownAgent agent;

  @override
  ConsumerState<_SkillsView> createState() => _SkillsViewState();
}

class _SkillsViewState extends ConsumerState<_SkillsView> with Acting {
  Future<void> _switch(SkillShelf shelf, Skill skill, bool isOn) async {
    final revisions = ref.read(agentRevisions);
    await act(() => shelf.setEnabled(skill.id, enabled: isOn), key: skill.id);
    revisions.touch(widget.agent.id);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final agent = widget.agent;
    void find() => context.cover(FindSkillsCover(agent.id));
    return FcPage(
      title: words.agentsSkills,
      grouped: true,
      items: [
        if (agent.isOurs)
          FcBarItem(
            id: 'write',
            label: words.agentsSkillWrite,
            icon: FcIcon.edit,
            menu: [
              FcAction(
                label: words.agentsSkillWrite,
                icon: FcIcon.edit,
                onSelected: () => showSkillEditor(context, agent),
              ),
              FcAction(
                label: words.agentsSkillLet(agent.name),
                icon: FcIcon.skill,
                onSelected: () => startChat(
                  context,
                  ref,
                  agent: agent.summary,
                  begun: words.agentsSkillLetSaid,
                  isToWrite: true,
                ),
              ),
            ],
          ),
      ],
      primaryAction: agent.isOurs
          ? FcBarItem(
              id: 'find',
              label: words.agentsSkillsFind,
              icon: FcIcon.add,
              onPressed: find,
            )
          : null,
      slivers: [
        SliverToBoxAdapter(child: SkillsTurnedOff(agent)),
        SkillsOf(
          agent,
          builder: (context, shelf, skills) {
            if (skills.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: FcEmpty(
                  icon: FcIcon.skill,
                  title: words.agentsSkillsNone(agent.name),
                  text: words.agentsSkillsNoneMore,
                  action: agent.isOurs ? words.agentsSkillsFind : null,
                  onAction: agent.isOurs ? find : null,
                ),
              );
            }
            return FcSliverGroup(
              slivers: [
                for (final (:header, :footer, :skills) in _groups(
                  words,
                  skills,
                  isForAll: shelf!.isForAllAgents,
                ))
                  FcSliverSection(
                    header: header,
                    footer: footer,
                    itemCount: skills.length,
                    itemBuilder: (context, index) => _SkillRow(
                      key: ValueKey(skills[index].id),
                      skill: skills[index],
                      onOpen: () => context.open(
                        SkillSpot(agent.machineId, agent.id, skills[index].id),
                      ),
                      onSwitch: shelf.canSwitch && !isBusy(skills[index].id)
                          ? (isOn) => _switch(shelf, skills[index], isOn)
                          : null,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// What needs the user first, then what they and the agent have made, then
  /// what came with the app.
  Iterable<({String? header, String? footer, List<Skill> skills})> _groups(
    Words words,
    List<Skill> all, {
    required bool isForAll,
  }) sync* {
    final sorted = [...all]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final suspicious = sorted.where((skill) => skill.needsLook).toList();
    if (suspicious.isNotEmpty) {
      yield (
        header: words.agentsSkillsLook,
        footer: words.agentsSkillsLookMore,
        skills: suspicious,
      );
    }
    for (final (origin, header) in [
      (SkillOrigin.machine, null),
      (SkillOrigin.own, words.agentsSkillsOwn),
      (SkillOrigin.internet, words.agentsSkillsInternet),
      (SkillOrigin.app, words.agentsSkillsApp),
    ]) {
      final skills = [
        for (final skill in sorted)
          if (skill.origin == origin && !skill.needsLook) skill,
      ];
      if (skills.isEmpty) continue;
      yield (
        header: header,
        footer: switch (origin) {
          SkillOrigin.own => words.agentsSkillsOwnMore,
          SkillOrigin.machine when isForAll => words.agentsSkillsForAll,
          _ => null,
        },
        skills: skills,
      );
    }
  }
}

/// The row opens the skill, the switch next to it turns it on and off.
class _SkillRow extends StatelessWidget {
  const _SkillRow({
    required this.skill,
    required this.onOpen,
    required this.onSwitch,
    super.key,
  });

  final Skill skill;
  final VoidCallback onOpen;

  /// Null where it cannot be switched.
  final ValueChanged<bool>? onSwitch;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final problem = skill.isEnabled ? words.lackOf(skill) : null;
    return FcRow(
      leading: skill.emoji == null
          ? null
          : ExcludeSemantics(
              child: Text(skill.emoji!, style: context.type.title),
            ),
      icon: skill.needsLook ? FcIcon.warning : null,
      iconTone: FcTone.needsYou,
      title: skill.title,
      subtitle: problem ?? skill.description,
      subtitleTone: problem == null ? null : FcTone.needsYou,
      maxSubtitleLines: 2,
      onTap: onOpen,
      disclosure: skill.needsLook ? null : false,
      value: onSwitch == null && !skill.needsLook && !skill.isEnabled
          ? words.agentsSkillOff
          : null,
      trailing: skill.needsLook || onSwitch == null
          ? null
          : FcSwitch(
              label: skill.title,
              value: skill.isEnabled,
              onChanged: onSwitch,
            ),
    );
  }
}
