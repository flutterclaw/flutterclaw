import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../lines/work_teller.dart';
import 'chat_scope.dart';
import 'command_controls.dart';

/// What the agent does right now, or did between a message and its answer.
class WorkView extends StatelessWidget {
  const WorkView(this.work, {super.key});

  final Work work;

  @override
  Widget build(BuildContext context) {
    final ChatScope(:acts, :teller) = ChatScope.of(context);
    final waitsForUser = work.waitsFor?.reason == WorkPauseReason.user;
    if (!work.isRunning || waitsForUser) {
      if (!teller.hasEntries(work)) {
        return const SizedBox(width: double.infinity);
      }
      return FcWork(
        id: 'work ${work.id}',
        duration: work.duration ?? Duration.zero,
        entries: teller.entriesOf(work),
        failed: !waitsForUser && WorkTeller.failedForGood(work),
        label: waitsForUser ? teller.soFar(work) : teller.titleOf(work),
      );
    }
    final now = teller.now(work);
    final live = ValueListenableBuilder(
      valueListenable: acts.stopsBelow,
      builder: (context, stopsBelow, _) => FcLiveWork(
        id: 'work ${work.id}',
        label: now.label,
        startedAt: now.since,
        place: teller.placeOf(work),
        entries: teller.entriesOf(work),
        onStop: stopsBelow ? null : acts.stop,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        live,
        if (acts.machine.kind == MachineKind.phone && _runsCommand(work))
          CommandControls(acts.chat.chatId),
      ],
    );
  }

  static bool _runsCommand(Work work) => work.entries.any(
    (entry) =>
        entry is ToolStep &&
        entry.tool == 'terminal' &&
        entry.state == StepState.running,
  );
}

/// The agent has the message, and nothing it does has arrived yet.
class StartView extends StatelessWidget {
  const StartView({required this.since, super.key});

  final DateTime? since;

  @override
  Widget build(BuildContext context) {
    final acts = ChatScope.of(context).acts;
    return ValueListenableBuilder(
      valueListenable: acts.stopsBelow,
      builder: (context, stopsBelow, _) => FcLiveWork(
        label: context.words.chatThinking,
        startedAt: since,
        entries: const [],
        onStop: stopsBelow ? null : acts.stop,
      ),
    );
  }
}
