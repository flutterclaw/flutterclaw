import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// The agent that answers where nobody has chosen one.
String? usualAgentId(WidgetRef ref) =>
    ref.read(thisPhoneProvider).agents.all.value.firstOrNull?.id;

/// Asks for one of the agents of this phone. Null when none was chosen.
Future<String?> pickAnsweringAgent(BuildContext context) async =>
    (await showAgentSheet(
      context,
      title: context.words.channelsAnswers,
      where: (machine) => machine.kind == MachineKind.phone,
    ))?.id;

/// The agent that gets the messages.
class AnsweringAgent extends ConsumerWidget {
  const AnsweringAgent(
    this.chosen, {
    required this.footer,
    required this.onTap,
    super.key,
  });

  /// As it is in the settings: null for the usual agent.
  final Object? chosen;
  final String footer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final agent =
        agents.where((agent) => agent.id == chosen).firstOrNull ??
        (chosen == null ? agents.firstOrNull : null);
    return FcSection(
      header: words.channelsAnswers,
      footer: footer,
      children: [
        FcRow(
          title: agent?.name ?? words.channelsNoAgent,
          leading: agent == null
              ? null
              : AgentOrb(
                  hue: hueOf(
                    context,
                    ref,
                    machineId: phoneMachineId(ref),
                    agentId: agent.id,
                  ),
                  size: FcSpace.x8,
                  emoji: agent.emoji.isEmpty ? null : agent.emoji,
                ),
          onTap: onTap,
        ),
      ],
    );
  }
}
