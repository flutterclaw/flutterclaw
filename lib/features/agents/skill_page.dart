import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/changes.dart';
import 'parts/known_agent.dart';
import 'parts/revisions.dart';
import 'parts/set_turned_off.dart';
import 'parts/skill_content.dart';
import 'parts/skill_editor.dart';
import 'parts/skill_needs.dart';
import 'parts/skill_programs.dart';
import 'parts/skill_shelf.dart';
import 'parts/skills_of.dart';

/// One skill of an agent.
class SkillPage extends StatelessWidget {
  const SkillPage({
    required this.machineId,
    required this.agentId,
    required this.skillId,
    super.key,
  });

  final String machineId;
  final String agentId;
  final String skillId;

  @override
  Widget build(BuildContext context) => OfAgent(
    machineId: machineId,
    agentId: agentId,
    builder: (context, agent) => _SkillView(agent, skillId),
  );
}

class _SkillView extends ConsumerStatefulWidget {
  const _SkillView(this.agent, this.skillId);

  final KnownAgent agent;
  final String skillId;

  @override
  ConsumerState<_SkillView> createState() => _SkillViewState();
}

class _SkillViewState extends ConsumerState<_SkillView> with Acting {
  /// Known once the list has arrived; the menu depends on it.
  Skill? _skill;

  KnownAgent get _agent => widget.agent;
  AgentRevisions get _revisions => ref.read(agentRevisions);

  void _know(Skill? skill) {
    if (_skill?.origin == skill?.origin && _skill?.source == skill?.source) {
      _skill = skill;
      return;
    }
    // Found while the page is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _skill = skill);
    });
  }

  Future<void> _switch(SkillShelf shelf, Skill skill, bool isOn) async {
    final words = context.words;
    if (isOn && skill.warnings.isNotEmpty) {
      final isSure = await showFcConfirm(
        context,
        title: words.agentsSkillTrust(skill.title),
        message: words.agentsSkillTrustMore(_agent.name),
        confirm: words.agentsSkillTurnOn,
        destructive: true,
      );
      if (!isSure || !mounted) return;
    }
    final revisions = _revisions;
    await act(() => shelf.setEnabled(skill.id, enabled: isOn), key: 'switch');
    revisions.touch(_agent.id);
  }

  Future<void> _edit(Skill skill) async {
    String? text;
    await act(
      () async => text = await _agent.home!.readSkill(_agent.id, skill.id),
      key: 'edit',
    );
    if (text == null || !mounted) return;
    await showSkillEditor(context, _agent, skill: skill, text: text!);
  }

  /// Gets the latest version from where it came from.
  Future<void> _update(Skill skill) async {
    final words = context.words;
    final revisions = _revisions;
    SkillInfo? updated;
    await act(
      () async => updated = await _agent.home!.installSkill(
        _agent.id,
        SkillListing(
          reference: '${skill.source}',
          name: skill.id,
          description: skill.description,
        ),
      ),
      key: 'update',
      say: words.skillTrouble,
    );
    revisions.touch(_agent.id);
    if (updated case final info? when mounted) {
      showFcNotice(
        context,
        info.isEnabled || info.warnings.isEmpty
            ? words.agentsSkillUpdated
            : words.agentsSkillUpdatedLook,
      );
    }
  }

  Future<void> _remove(Skill skill) async {
    final words = context.words;
    final last = lastingContext(context);
    final phone = ref.read(thisPhoneProvider);
    final revisions = _revisions;
    String? trashId;
    final isRemoved = await act(
      () async => trashId = await _agent.home!.removeSkill(_agent.id, skill.id),
      key: 'remove',
    );
    revisions.touch(_agent.id);
    if (!isRemoved || !mounted) return;
    context.leave();
    if (last.mounted) {
      offerUndelete(
        last,
        phone,
        trashId: trashId,
        text: words.agentsSkillRemoved(skill.title),
        onBack: () => revisions.touch(_agent.id),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final skill = _skill;
    return FcPage(
      title: readableName(widget.skillId),
      grouped: true,
      items: [
        if (skill != null && _agent.isOurs && skill.canEdit)
          FcBarItem(
            id: 'edit',
            label: words.appEdit,
            icon: FcIcon.edit,
            onPressed: () => _edit(skill),
          ),
        if (skill != null && _agent.isOurs && skill.origin != SkillOrigin.app)
          FcBarItem(
            id: 'more',
            label: words.appMore,
            icon: FcIcon.more,
            menu: [
              if (skill.source case final source?) ...[
                FcAction(
                  label: words.agentsSkillUpdate,
                  icon: FcIcon.download,
                  onSelected: () => _update(skill),
                ),
                FcAction(
                  label: words.agentsSkillSource,
                  icon: FcIcon.link,
                  onSelected: () => attempt(
                    context,
                    () => ref.read(outsideProvider).browse(source),
                  ),
                ),
              ],
              FcAction(
                label: words.appRemove,
                icon: FcIcon.delete,
                destructive: true,
                section: 1,
                onSelected: () => _remove(skill),
              ),
            ],
          ),
      ],
      slivers: [
        SliverToBoxAdapter(child: SkillsTurnedOff(_agent)),
        SkillsOf(
          _agent,
          builder: (context, shelf, skills) {
            final skill = skills
                .where((skill) => skill.id == widget.skillId)
                .firstOrNull;
            _know(skill);
            if (skill == null || shelf == null) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: FcEmpty(
                  icon: FcIcon.skill,
                  title: words.agentsSkillGone,
                  text: words.agentsSkillGoneMore(_agent.name),
                ),
              );
            }
            return FcSliverGroup(
              slivers: [
                SliverList.list(
                  children: [
                    _About(
                      skill: skill,
                      agent: _agent,
                      isForAll: shelf.isForAllAgents,
                      isBusy: isBusy('switch') || isBusy('update'),
                      onSwitch: shelf.canSwitch && !skill.isRevoked
                          ? (isOn) => _switch(shelf, skill, isOn)
                          : null,
                    ),
                    SkillInstructions(
                      shelf: shelf,
                      skill: skill,
                      revision: _revisions.of(_agent.id),
                    ),
                  ],
                ),
                if (shelf is PhoneShelf) SkillFiles(shelf: shelf, skill: skill),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// What it does, whether it is on, and what stands in the way.
class _About extends StatelessWidget {
  const _About({
    required this.skill,
    required this.agent,
    required this.isForAll,
    required this.isBusy,
    required this.onSwitch,
  });

  final Skill skill;
  final KnownAgent agent;

  /// The switch is about all agents of the machine.
  final bool isForAll;
  final bool isBusy;
  final ValueChanged<bool>? onSwitch;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final agentName = agent.name;
    final facts = [
      switch (skill.origin) {
        SkillOrigin.app => words.agentsSkillFromApp,
        SkillOrigin.own when skill.isByAgent => words.agentsSkillFromAgent(
          agentName,
        ),
        SkillOrigin.own => words.agentsSkillFromYou,
        SkillOrigin.internet => switch (skill.source?.host) {
          final host? when host.isNotEmpty => words.agentsSkillFromHost(host),
          _ => words.agentsSkillFromInternet,
        },
        SkillOrigin.machine => null,
      },
      if (skill.version.isNotEmpty) words.agentsSkillVersion(skill.version),
      if (skill.lastUsedAt case final at?)
        words.agentsRuleUsed(when.within.full(at)),
    ].nonNulls;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          footer: facts.isEmpty ? null : facts.join(' · '),
          children: [
            if (skill.description.isNotEmpty)
              FcRowSurface(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
                  child: NaturalText(
                    skill.description,
                    style: context.type.body,
                  ),
                ),
              ),
            FcSwitchRow(
              title: isForAll
                  ? words.agentsSkillUseAll
                  : words.agentsSkillUse(agentName),
              value: skill.isEnabled,
              busy: isBusy,
              onChanged: onSwitch,
            ),
          ],
        ),
        if (!skill.isRevoked && words.lackOf(skill) != null)
          SkillNeeds(skill: skill, agent: agent),
        if (!skill.isRevoked && skill.programs.isNotEmpty)
          SkillPrograms(skill: skill, agent: agent),
        if (skill.warnings.isNotEmpty)
          FcSection(
            header: words.agentsSkillFound,
            footer: skill.isRevoked
                ? words.agentsSkillRevokedMore(agentName)
                : words.agentsSkillFoundMore(agentName),
            children: [
              for (final warning in skill.warnings)
                FcRow(
                  icon: FcIcon.warning,
                  iconTone: FcTone.danger,
                  title: words.revealed(warning),
                ),
            ],
          ),
      ],
    );
  }
}
