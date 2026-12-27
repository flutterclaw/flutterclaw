import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/agent_look.dart';
import '../../../app/look/machines.dart';
import '../../../app/services/app_services.dart';
import '../../../app/start_chat.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../flow/connect_flow.dart';
import 'connect_page.dart';
import 'link_art.dart';
import 'rename.dart';

/// The end of the way: the machine, who lives there, and the first chat.
class ConnectedStep extends ConsumerStatefulWidget {
  const ConnectedStep({
    required this.flow,
    required this.machine,
    required this.barTitle,
    required this.onClose,
    super.key,
  });

  final ConnectFlow flow;
  final Machine machine;
  final String barTitle;
  final VoidCallback onClose;

  @override
  ConsumerState<ConnectedStep> createState() => _ConnectedStepState();
}

class _ConnectedStepState extends ConsumerState<ConnectedStep> {
  @override
  void initState() {
    super.initState();
    FcHaptics.finished();
  }

  void _chat(AgentSummary agent) {
    widget.onClose();
    startChat(context, ref, agent: agent);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final machine = widget.machine;
    final name = machine.nameIn(context);
    final agents = machine.agents.all.watch(context);
    return ConnectPage(
      flow: widget.flow,
      barTitle: widget.barTitle,
      onClose: widget.onClose,
      stage: LinkStage.joined,
      title: words.machinesJoined(name),
      isNews: true,
      text: agents.isEmpty ? null : words.machinesJoinedAgents(agents.length),
      action: FcButton(
        label: agents.isEmpty ? words.appDone : words.machinesStartChat,
        size: FcButtonSize.large,
        expand: true,
        onPressed: agents.isEmpty
            ? widget.onClose
            : () => _chat(
                agents.firstWhere(
                  (agent) => agent.isDefault,
                  orElse: () => agents.first,
                ),
              ),
      ),
      children: [
        if (agents.isNotEmpty)
          FcSection(
            header: words.appAgents,
            children: [
              for (final agent in agents.take(_mostShown))
                FcRow(
                  leading: OrbOf(agent),
                  title: agent.name,
                  subtitle: agent.description,
                  maxSubtitleLines: 2,
                  onTap: () => _chat(agent),
                ),
              if (agents.length > _mostShown)
                FcRow(
                  title: words.machinesMoreAgents(agents.length - _mostShown),
                ),
            ],
          ),
        FcSection(
          footer: words.machinesNameWhy,
          children: [
            FcRow(
              title: words.machinesName,
              value: name,
              onTap: () =>
                  renameMachine(context, ref.read(fleetProvider), machine),
            ),
          ],
        ),
      ],
    );
  }

  static const int _mostShown = 5;
}
