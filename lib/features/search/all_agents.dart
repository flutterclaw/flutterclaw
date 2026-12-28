import 'package:fc_client/fc_client.dart' show AgentSummary;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../words/words.dart';

/// The agents of all machines below an empty field for searching, like the apps
/// that Spotlight proposes: whoever comes here to find one need not type.
class AllAgents extends StatelessWidget {
  const AllAgents(this.agents, {required this.onOpen, this.footer, super.key});

  final List<AgentSummary> agents;
  final ValueChanged<AgentSummary> onOpen;
  final String? footer;

  /// More are found by typing.
  static const int _most = 12;

  /// The narrowest place for an orb and a short name.
  static const double _cell = 76;

  @override
  Widget build(BuildContext context) {
    final shown = agents.take(_most).toList();
    return FcSection(
      header: context.words.appAgents,
      footer: footer,
      children: [
        Padding(
          padding: const EdgeInsets.all(FcSpace.x2),
          child: LayoutBuilder(
            builder: (context, room) {
              final least = MediaQuery.textScalerOf(context).scale(_cell);
              final inRow = (room.maxWidth / least).floor().clamp(2, 8);
              return Wrap(
                children: [
                  for (final agent in shown)
                    SizedBox(
                      width: room.maxWidth / inRow,
                      child: _Agent(agent, onTap: () => onOpen(agent)),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Agent extends StatelessWidget {
  const _Agent(this.agent, {required this.onTap});

  final AgentSummary agent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Semantics(
      container: true,
      button: true,
      label: agent.name,
      onTap: onTap,
      excludeSemantics: true,
      child: TappableSurface(
        color: fc.colors.card.withValues(alpha: 0),
        radius: fc.shape.field,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FcSpace.x1,
            vertical: FcSpace.x2,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x2,
            children: [
              OrbOf(agent, size: 56),
              Text(
                agent.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: fc.type.footnote.copyWith(color: fc.colors.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
