import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/needs_you.dart';
import '../../app/parts/faces.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'chat_choice.dart';

/// "3 need you", with the faces of those who wait. Leads to the inbox, where
/// they are answered. Takes no room when nobody waits.
class NeedsYouLine extends ConsumerWidget {
  const NeedsYouLine({super.key});

  static const double _size = 28;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needs = ref.watch(needsProvider).watch(context);
    if (needs.isEmpty) return const SizedBox.shrink();
    final words = context.words;
    final tone = context.colors.tone(FcTone.needsYou);
    final fleet = ref.watch(fleetProvider);
    final faces = <AgentSummary>{
      for (final need in needs)
        if (need case AskNeed(:final ask))
          if (fleet.find(ask.chat.machineId) case final machine?)
            agentOf(context, machine, ask.chat.agentId),
    }.toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FcSpace.x4,
        FcSpace.x1,
        FcSpace.x4,
        FcSpace.x1,
      ),
      child: FcCard(
        tone: FcTone.needsYou,
        padding: const EdgeInsetsDirectional.fromSTEB(
          FcSpace.x3,
          FcSpace.x3,
          FcSpace.x4,
          FcSpace.x3,
        ),
        semanticLabel: words.appInboxBadge(needs.length),
        onTap: () => AppNavigator.of(context).select(Destination.inbox),
        child: Row(
          children: [
            if (faces.isEmpty)
              const FcIconView(FcIcon.approval, size: _size)
            else
              Faces(faces, ground: tone.container, size: _size),
            const SizedBox(width: FcSpace.x3),
            Expanded(
              child: WholeWords(
                words.appInboxBadge(needs.length),
                style: context.type.headline,
              ),
            ),
            FcIconView(
              FcIcon.next,
              size: context.fc.isApple
                  ? MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.6)
                        .scale(15)
                  : 20,
            ),
          ],
        ),
      ),
    );
  }
}

/// What the list is limited to, and a way back.
class ChoiceLine extends StatelessWidget {
  const ChoiceLine(this.choice, {required this.onChanged, super.key});

  final ChatChoice choice;
  final ValueChanged<ChatChoice> onChanged;

  @override
  Widget build(BuildContext context) {
    if (choice.isAll) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x4,
        vertical: FcSpace.x1,
      ),
      child: Wrap(
        spacing: FcSpace.x2,
        runSpacing: FcSpace.x2,
        children: [
          if (choice.agent case final agent?)
            FcChip(
              label: agent.name,
              leading: OrbOf(agent, size: 20),
              selected: true,
              onRemove: () => onChanged(ChatChoice(source: choice.source)),
            ),
          if (choice.source case final source?)
            FcChip(
              label: source.nameIn(context.words),
              icon: source.icon,
              selected: true,
              onRemove: () => onChanged(ChatChoice(agent: choice.agent)),
            ),
        ],
      ),
    );
  }
}
