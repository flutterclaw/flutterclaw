import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// Looks like the place to write and opens a new chat with one tap. Shows who
/// will answer; a tap on the orb chooses somebody else.
class NewChatBar extends ConsumerWidget {
  const NewChatBar({this.agent, super.key});

  /// Whose chats are shown. Null for the usual agent.
  final AgentSummary? agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final who = agent ?? watchUsualAgent(context, ref);
    if (who == null) return const SizedBox.shrink();
    final words = context.words;
    final fc = context.fc;
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: FcSpace.column + 2 * FcSpace.x4,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FcSpace.x4,
            vertical: FcSpace.x2,
          ),
          child: FcGlassSurface(
            child: Row(
              children: [
                _Who(who),
                Expanded(
                  child: _Field(
                    label: words.chatsAsk(who.name),
                    onTap: () =>
                        startChat(context, ref, agent: who, isToWrite: true),
                  ),
                ),
                AgentTint(
                  hue: hueOf(
                    context,
                    ref,
                    machineId: who.machineId,
                    agentId: who.id,
                  ),
                  child: Builder(
                    builder: (context) => FcIconButton(
                      icon: FcIcon.talk,
                      label: words.chatsTalk(who.name),
                      kind: FcButtonKind.primary,
                      tint: AgentTint.of(context),
                      onPressed: () => context.cover(
                        TalkCover(
                          ChatRef.unborn(
                            machineId: who.machineId,
                            agentId: who.id,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: fc.isApple ? FcSpace.x1 : FcSpace.x2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The agent a new chat goes to unless the user says otherwise, and builds
/// [context] again when that is somebody else.
AgentSummary? watchUsualAgent(BuildContext context, WidgetRef ref) {
  final preferences = ref.watch(preferencesProvider);
  preferences.machine.watch(context);
  preferences.lastAgent.watch(context);
  for (final machine in ref.watch(fleetProvider).machines.watch(context)) {
    machine.agents.all.watch(context);
    machine.link.watch(context);
  }
  return usualAgent(ref);
}

class _Who extends ConsumerWidget {
  const _Who(this.agent);

  final AgentSummary agent;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    button: true,
    label: context.words.chatsChooseAgent(agent.name),
    excludeSemantics: true,
    onTap: () => _choose(context, ref),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _choose(context, ref),
      child: SizedBox.square(
        dimension: NewChatBarMetrics.height(context),
        child: Center(child: OrbOf(agent, size: 32)),
      ),
    ),
  );

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final chosen = await showAgentSheet(context, chosen: agent);
    // Whoever chooses an agent here wants to write to them.
    if (chosen != null && context.mounted) {
      startChat(context, ref, agent: chosen, isToWrite: true);
    }
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: NewChatBarMetrics.height(context),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: FcSpace.x1,
              vertical: FcSpace.x2,
            ),
            child: Text(
              label,
              maxLines: MediaQuery.textScalerOf(context).scale(10) > 15 ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: context.type.body.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

abstract final class NewChatBarMetrics {
  static double height(BuildContext context) => context.fc.isApple ? 52 : 56;
}
