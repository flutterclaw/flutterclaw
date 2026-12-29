import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/loaded.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'known_agent.dart';
import 'revisions.dart';
import 'skill_needs.dart';
import 'skill_shelf.dart';
import 'trying.dart';

/// Lets [agent] rewrite [skill] for this phone, and the user choose between that
/// and the original.
Future<void> showAdaptSkill(
  BuildContext context,
  KnownAgent agent,
  Skill skill,
) => showFcSheet<void>(
  context,
  title: context.words.agentsSkillAdapt,
  initial: 0.9,
  builder: (_) => _AdaptSkill(agent, skill),
);

class _AdaptSkill extends StatefulWidget {
  const _AdaptSkill(this.agent, this.skill);

  final KnownAgent agent;
  final Skill skill;

  @override
  State<_AdaptSkill> createState() => _AdaptSkillState();
}

class _AdaptSkillState extends State<_AdaptSkill> with Trying {
  Future<void> _use(SkillProposal proposal) async {
    final words = context.words;
    final revisions = revisionsOf(context);
    final _AdaptSkill(:agent, :skill) = widget;
    final isDone = await tryTo(
      () => agent.home!.writeSkill(
        agent.id,
        skill.id,
        proposal.text!,
        base: proposal.original,
        keepsOld: true,
      ),
    );
    if (!isDone) return;
    revisions.touch(agent.id);
    if (!mounted) return;
    showFcNotice(context, words.agentsSkillAdapted);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final _AdaptSkill(:agent, :skill) = widget;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        FcSpace.x4,
        FcSpace.x2,
        FcSpace.x4,
        FcSpace.x4 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Loaded<SkillProposal>(
        load: () => agent.home!.adaptSkill(agent.id, skill.id),
        waiting: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x4,
          children: [
            WholeWords(
              words.agentsSkillAdapting(agent.name),
              style: context.type.body,
            ),
            const FcSkeleton.text(8),
          ],
        ),
        builder: (context, proposal, _) => _answer(proposal),
      ),
    );
  }

  Widget _answer(SkillProposal proposal) {
    final words = context.words;
    if (proposal.text == null || proposal.changes.isEmpty) {
      return FcEmpty(
        icon: FcIcon.skill,
        title: words.agentsSkillAdaptNot,
        text: switch (proposal.reason) {
          final reason? => words.revealed(reason),
          null => words.agentsSkillAdaptSame,
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x4,
      children: [
        WholeWords(
          words.agentsSkillAdaptLook(widget.agent.name),
          style: context.type.body,
        ),
        if (proposal.stillNeeds case final need?)
          FcBanner(
            text: '${words.agentsSkillAdaptStill}\n${words.needed(need)}',
            tone: FcTone.needsYou,
          ),
        if (proposal.warnings.isNotEmpty)
          FcBanner(
            text: [
              words.agentsSkillFound,
              ...proposal.warnings.map(words.revealed),
            ].join('\n'),
            tone: FcTone.danger,
          ),
        FcDiff(
          patch: words.revealed(proposal.changes, keepsGaps: true),
          title: 'SKILL.md',
          preview: 60,
        ),
        if (trouble case final trouble?)
          FcBanner(text: words.trouble(trouble), tone: FcTone.danger),
        FcButton(
          label: words.agentsSkillAdaptUse,
          expand: true,
          busy: isTrying,
          onPressed: () => _use(proposal),
        ),
        FcButton(
          label: words.agentsSkillAdaptKeep,
          kind: FcButtonKind.plain,
          expand: true,
          onPressed: isTrying ? null : () => Navigator.pop(context),
        ),
      ],
    );
  }
}
