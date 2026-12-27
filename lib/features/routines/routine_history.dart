import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/loaded.dart';
import '../../words/words.dart';
import 'result/last_runs.dart';

/// The last runs, each with how it went. A run with a chat opens it.
class RoutineHistory extends StatelessWidget {
  const RoutineHistory({
    required this.machine,
    required this.routine,
    required this.runs,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final LastRuns runs;

  @override
  Widget build(BuildContext context) => Loaded<List<RoutineRun>>.sliver(
    load: () => runs.of(machine, routine),
    about: runs.about(routine),
    waiting: const FcSkeleton.rows(3),
    builder: (context, runs, _) {
      final words = context.words;
      if (runs.isEmpty) {
        return SliverToBoxAdapter(
          child: FcSection(
            header: words.routinesHistory,
            children: [
              FcRow(icon: FcIcon.history, title: words.routinesNeverRan),
            ],
          ),
        );
      }
      return FcSliverSection(
        header: words.routinesHistory,
        itemCount: runs.length,
        itemBuilder: (context, index) => _RunRow(runs[index]),
      );
    },
  );
}

class _RunRow extends StatelessWidget {
  const _RunRow(this.run);

  final RoutineRun run;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final (icon, tone, said) = switch (run.result) {
      RoutineResult.ok => (FcIcon.done, FcTone.success, words.routinesRunOk),
      RoutineResult.failed => (
        FcIcon.failed,
        FcTone.danger,
        words.routinesRunFailed,
      ),
      RoutineResult.skipped => (
        FcIcon.info,
        FcTone.neutral,
        words.routinesRunSkipped,
      ),
      RoutineResult.stopped => (
        FcIcon.stop,
        FcTone.neutral,
        words.routinesRunStopped,
      ),
      RoutineResult.running => (
        FcIcon.waiting,
        FcTone.info,
        words.routinesRunGoing,
      ),
    };
    final chat = run.chat;
    final about = run.error ?? run.summary ?? said;
    return FcRow(
      leading: FcIconView(
        icon,
        color: context.colors.tone(tone).ink,
        label: said,
      ),
      title: switch (run.startedAt) {
        final at? => when.full(at),
        null => said,
      },
      subtitle: run.isUnread
          ? words.routinesFacts(words.routinesRunNew, about)
          : about,
      subtitleTone: run.result == RoutineResult.failed ? FcTone.danger : null,
      maxSubtitleLines: 3,
      value: switch (run.duration) {
        final time? => words.duration(time),
        null => null,
      },
      onTap: chat == null ? null : () => context.open(ChatSpot(chat)),
    );
  }
}
