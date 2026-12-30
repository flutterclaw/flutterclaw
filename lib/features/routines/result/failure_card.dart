import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import '../support.dart';
import 'advice.dart';
import 'last_runs.dart';
import 'run_error.dart';

/// That the last run failed, why, and what helps.
class FailureCard extends ConsumerWidget {
  const FailureCard({
    required this.machine,
    required this.routine,
    required this.runs,
    required this.onEdit,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final LastRuns runs;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Loaded<LatestRun?>(
    load: () async {
      try {
        return await runs.latest(machine, routine);
      } on Trouble {
        // What the routine says itself has to do. The history below tells that
        // the runs could not be read.
        return null;
      }
    },
    about: runs.about(routine),
    waiting: _card(context, ref, null, isKnown: false),
    builder: (context, latest, _) => _card(context, ref, latest),
  );

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    LatestRun? latest, {
    bool isKnown = true,
  }) {
    final words = context.words;
    final failure = latest?.report.failure;
    final advice = isKnown
        ? words.adviceFor(
            (
              kind: failure?.kind,
              hasAnswer: latest?.report.answer != null,
              saidSo: latest?.report.saidItFailed ?? false,
              hasChat: latest?.run.chat != null,
            ),
            isPhone: machine.kind == MachineKind.phone,
            isAndroid: ref.watch(factsProvider).isAndroid,
          )
        : null;
    final error =
        (routine.lastError ?? latest?.run.error ?? failure?.detail)?.trim() ??
        '';
    final said = readableError(error);
    final saidSo = latest?.report.saidItFailed ?? false;
    final canEdit = changesRoutines(machine) && routine.canEdit;
    return FcCard(
      tone: FcTone.danger,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x2,
        children: [
          FcStatus(
            tone: FcTone.danger,
            icon: FcIcon.failed,
            label: words.routinesFailedTitle,
          ),
          if (advice != null) WholeWords(advice.text, style: context.type.body),
          // Its own explanation is the result below.
          if (saidSo)
            const SizedBox.shrink()
          else if (said != null)
            NaturalText(
              said,
              maxLines: 6,
              style: context.type.footnote.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          if (!saidSo && said == null && error.isNotEmpty)
            FcButton(
              label: words.routinesDetails,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              onPressed: () => showRunError(context, error),
            ),
          if (advice?.remedy case final remedy?)
            if (remedy == RunRemedy.openAccounts || canEdit)
              FcButton(
                label: switch (remedy) {
                  RunRemedy.openAccounts => words.routinesOpenAccounts,
                  RunRemedy.editRoutine => words.routinesChange,
                },
                kind: FcButtonKind.secondary,
                size: FcButtonSize.small,
                onPressed: switch (remedy) {
                  RunRemedy.openAccounts => () => context.cover(
                    const SettingsCover([AccountsSpot()]),
                  ),
                  RunRemedy.editRoutine => onEdit,
                },
              ),
        ],
      ),
    );
  }
}
