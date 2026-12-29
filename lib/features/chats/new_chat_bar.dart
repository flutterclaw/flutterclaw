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
import '../talk/talk_desk.dart';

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
                          ref
                              .read(talkDeskProvider)
                              .chatWith(
                                machineId: who.machineId,
                                agentId: who.id,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: NewChatBarMetrics.end(context)),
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

  static const double _orb = 32;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    button: true,
    label: context.words.chatsChooseAgent(agent.name),
    excludeSemantics: true,
    onTap: () => _choose(context, ref),
    child: Pressable(
      onTap: () => _choose(context, ref),
      builder: (context, state) => SizedBox.square(
        dimension: NewChatBarMetrics.height,
        child: Center(
          child: FocusRing(
            visible: state.focused,
            radius: _orb / 2,
            child: OrbOf(agent, size: _orb),
          ),
        ),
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
    child: Pressable(
      onTap: onTap,
      builder: (context, state) => FocusRing(
        visible: state.focused,
        radius: context.fc.shape.well,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: NewChatBarMetrics.height,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                FcSpace.x1,
                FcSpace.x2,
                FcSpace.x2,
                FcSpace.x2,
              ),
              child: FcOneLine(
                label,
                style: context.type.body.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Those of the composer, which takes its place when it is tapped.
abstract final class NewChatBarMetrics {
  static const double height = 56;

  /// Behind the round button.
  static double end(BuildContext context) =>
      context.fc.isApple ? 6 : FcSpace.x2;
}
