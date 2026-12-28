import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Agents that are ready to be used, as a start.
enum Archetype {
  helper('🦊', AgentHue.wing),
  researcher('🔭', AgentHue.lagoon),
  planner('🗂️', AgentHue.tangerine),
  writer('🪶', AgentHue.orchid),
  teacher('🦉', AgentHue.leaf),
  maker('🔧', AgentHue.cobalt);

  const Archetype(this.emoji, this.hue);

  final String emoji;
  final AgentHue hue;
}

extension ArchetypeWords on Words {
  /// "Research".
  String archetype(Archetype type) => switch (type) {
    Archetype.helper => agentsTypeHelper,
    Archetype.researcher => agentsTypeResearcher,
    Archetype.planner => agentsTypePlanner,
    Archetype.writer => agentsTypeWriter,
    Archetype.teacher => agentsTypeTeacher,
    Archetype.maker => agentsTypeMaker,
  };

  /// What it is for, which also becomes the description of the agent.
  String aboutArchetype(Archetype type) => switch (type) {
    Archetype.helper => agentsTypeHelperMore,
    Archetype.researcher => agentsTypeResearcherMore,
    Archetype.planner => agentsTypePlannerMore,
    Archetype.writer => agentsTypeWriterMore,
    Archetype.teacher => agentsTypeTeacherMore,
    Archetype.maker => agentsTypeMakerMore,
  };

  /// A name for those who have no idea.
  String archetypeName(Archetype type) => switch (type) {
    Archetype.helper => agentsTypeHelperName,
    Archetype.researcher => agentsTypeResearcherName,
    Archetype.planner => agentsTypePlannerName,
    Archetype.writer => agentsTypeWriterName,
    Archetype.teacher => agentsTypeTeacherName,
    Archetype.maker => agentsTypeMakerName,
  };

  /// The text the model reads, in Markdown.
  String personality(Archetype type, String name) => switch (type) {
    Archetype.helper => agentsTypeHelperSoul(name),
    Archetype.researcher => agentsTypeResearcherSoul(name),
    Archetype.planner => agentsTypePlannerSoul(name),
    Archetype.writer => agentsTypeWriterSoul(name),
    Archetype.teacher => agentsTypeTeacherSoul(name),
    Archetype.maker => agentsTypeMakerSoul(name),
  };
}

/// The archetypes as cards next to each other, or below each other where there is
/// no room.
class ArchetypeGrid extends StatelessWidget {
  const ArchetypeGrid({required this.onChosen, this.chosen, super.key});

  final Archetype? chosen;
  final ValueChanged<Archetype> onChosen;

  /// Narrower ones cannot hold a sentence.
  static const double _narrowest = 156;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: FcSpace.form),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrowest = MediaQuery.textScalerOf(context).scale(_narrowest);
          final columns = (constraints.maxWidth / narrowest).floor().clamp(
            1,
            3,
          );
          return Column(
            children: [
              for (
                var start = 0;
                start < Archetype.values.length;
                start += columns
              )
                Padding(
                  padding: EdgeInsets.only(top: start == 0 ? 0 : FcSpace.x3),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = start; i < start + columns; i++) ...[
                          if (i > start) const SizedBox(width: FcSpace.x3),
                          Expanded(
                            child: i < Archetype.values.length
                                ? _ArchetypeCard(
                                    Archetype.values[i],
                                    isChosen: Archetype.values[i] == chosen,
                                    onTap: () => onChosen(Archetype.values[i]),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _ArchetypeCard extends StatelessWidget {
  const _ArchetypeCard(
    this.type, {
    required this.isChosen,
    required this.onTap,
  });

  final Archetype type;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final fc = context.fc;
    return Semantics(
      selected: isChosen,
      child: AnimatedContainer(
        duration: fc.motion.duration(FcMove.fade),
        foregroundDecoration: ShapeDecoration(
          shape: fc.shape.rounded(
            fc.shape.card,
            side: BorderSide(
              width: 2,
              color: isChosen
                  ? fc.colors.hue(type.hue).solid
                  : fc.colors.line.withValues(alpha: 0),
            ),
          ),
        ),
        child: FcCard(
          onTap: onTap,
          semanticLabel:
              '${words.archetype(type)}\n${words.aboutArchetype(type)}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AgentOrb(hue: type.hue, emoji: type.emoji, size: 36),
              const SizedBox(height: FcSpace.x3),
              WholeWords(words.archetype(type), style: fc.type.headline),
              const SizedBox(height: FcSpace.x1 / 2),
              WholeWords(
                words.aboutArchetype(type),
                style: fc.type.footnote.copyWith(
                  color: fc.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
