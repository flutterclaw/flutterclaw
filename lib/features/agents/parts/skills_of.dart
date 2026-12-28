import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import 'known_agent.dart';
import 'revisions.dart';
import 'skill_shelf.dart';

/// Gives the skills of an agent to a sliver, from wherever they are, and again
/// after every change.
class SkillsOf extends ConsumerWidget {
  const SkillsOf(this.agent, {required this.builder, super.key});

  final KnownAgent agent;

  /// [shelf] is null, and there are no skills, when the machine has none at all.
  final Widget Function(
    BuildContext context,
    SkillShelf? shelf,
    List<Skill> skills,
  )
  builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (SkillShelf.of(agent)) {
      case null:
        return builder(context, null, const []);
      case final MachineShelf shelf:
        final all = shelf.all.watch(context);
        final link = agent.machine.link.watch(context);
        final skills = [for (final skill in all) Skill.elsewhere(skill)];
        if (skills.isNotEmpty) return builder(context, shelf, skills);
        // Nothing may mean that they were not read yet.
        return Loaded<bool>.sliver(
          key: ValueKey(shelf),
          load: () async {
            await shelf.book.refresh(shelf.agentId);
            return true;
          },
          about: link.isUp,
          waiting: const FcSkeleton.rows(6),
          builder: (context, _, _) => builder(context, shelf, skills),
        );
      case final PhoneShelf shelf:
        final revisions = ref.watch(agentRevisions);
        return ListenableBuilder(
          listenable: revisions,
          builder: (context, _) => Loaded<List<Skill>>.sliver(
            load: shelf.all,
            about: (shelf, revisions.of(agent.id)),
            waiting: const FcSkeleton.rows(6),
            builder: (context, skills, _) => builder(context, shelf, skills),
          ),
        );
    }
  }
}
