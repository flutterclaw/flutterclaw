import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/loaded.dart';
import '../../words/words.dart';
import 'result/last_runs.dart';
import 'result/run_error.dart';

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
      RoutineResult.notSent => (
        FcIcon.failed,
        FcTone.danger,
        words.routinesRunNotSent,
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
    final error = run.error?.trim() ?? '';
    final readable = readableError(error);
    final about = switch (run) {
      // The chat of the run says why.
      RoutineRun(result: RoutineResult.notSent, :final summary?) =>
        words.routinesFacts(said, summary),
      _ => readable ?? run.summary ?? said,
    };
    void details() => showRunError(context, error);
    final hidesDetails = error.isNotEmpty && readable == null;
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
      subtitleTone: tone == FcTone.danger ? tone : null,
      maxSubtitleLines: 3,
      value: switch (run.duration) {
        final time? => words.duration(time),
        null => null,
      },
      onTap: chat != null
          ? () => context.open(ChatSpot(chat))
          : hidesDetails
          ? details
          : null,
      menu: [
        if (hidesDetails)
          FcAction(
            label: words.routinesDetails,
            icon: FcIcon.info,
            onSelected: details,
          ),
      ],
    );
  }
}
