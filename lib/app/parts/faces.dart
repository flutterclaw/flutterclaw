import 'package:fc_client/fc_client.dart' show AgentSummary;
import 'package:flutter/widgets.dart';

import '../agent_look.dart';

/// Several agents at a glance: their orbs, each a little above the one before.
/// Says nothing to screen readers; the text next to it does.
class Faces extends StatelessWidget {
  const Faces(
    this.agents, {
    required this.ground,
    this.size = 28,
    this.most = 3,
    super.key,
  });

  final List<AgentSummary> agents;

  /// What they lie on, which parts one from the next.
  final Color ground;

  final double size;

  /// How many there is room for.
  final int most;

  static const double _edge = 1.5;

  @override
  Widget build(BuildContext context) {
    final shown = agents.take(most).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final step = size * 0.64;
    return ExcludeSemantics(
      child: SizedBox(
        width: size + (shown.length - 1) * step,
        height: size,
        child: Stack(
          children: [
            for (final (index, agent) in shown.indexed)
              PositionedDirectional(
                start: index * step,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ground,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(_edge),
                    child: OrbOf(agent, size: size - 2 * _edge),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
