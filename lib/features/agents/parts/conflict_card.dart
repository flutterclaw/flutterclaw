import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Both have written: whose text stays?
class ConflictCard extends StatelessWidget {
  const ConflictCard({
    required this.name,
    required this.onTake,
    required this.onKeep,
    super.key,
  });

  /// Of the agent.
  final String name;
  final VoidCallback onTake;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcCard(
      tone: FcTone.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WholeWords(words.agentsConflict(name)),
          const SizedBox(height: FcSpace.x3),
          Wrap(
            spacing: FcSpace.x2,
            runSpacing: FcSpace.x2,
            children: [
              FcButton(
                label: words.agentsConflictMine,
                size: FcButtonSize.small,
                kind: FcButtonKind.secondary,
                onPressed: onKeep,
              ),
              FcButton(
                label: words.agentsConflictTheirs(name),
                size: FcButtonSize.small,
                kind: FcButtonKind.plain,
                onPressed: onTake,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
