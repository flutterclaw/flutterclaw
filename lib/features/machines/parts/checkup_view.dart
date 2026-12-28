import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/page_head.dart';
import '../../../words/words.dart';
import '../flow/examination.dart';
import 'find_guide.dart';
import 'trouble_help.dart';

/// The steps of a look at the connection, each with its result as soon as there
/// is one, and below them the one thing that helps.
class CheckupView extends StatelessWidget {
  const CheckupView(this.examination, this.machine, {super.key});

  final Examination examination;
  final Machine machine;

  String _title(Words words, CheckStep step) => switch (step) {
    CheckStep.network => words.machinesCheckNetwork,
    CheckStep.address => words.machinesCheckAddress,
    CheckStep.encryption => words.machinesCheckEncryption,
    CheckStep.program => words.machinesCheckProgram(
      machine.kind.programName ?? '',
    ),
    CheckStep.signIn => words.machinesCheckSignIn,
    CheckStep.version => words.machinesCheckVersion,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: examination,
    builder: (context, _) {
      final words = context.words;
      final report = examination.report;
      if (report == null && !examination.isRunning) {
        return const SizedBox.shrink();
      }
      final steps = report?.steps ?? const {};
      final current = examination.current;
      final problem = examination.isRunning ? null : report?.problem;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SoftSize(
            child: FcSection(
              header: examination.isRunning
                  ? words.machinesChecking
                  : words.machinesChecked,
              children: [
                for (final step in CheckStep.values)
                  if (step == current)
                    _StepRow(_title(words, step), CheckResult.pending)
                  else if (steps[step]
                      case CheckResult.ok || CheckResult.failed)
                    _StepRow(_title(words, step), steps[step]!),
              ],
            ),
          ),
          if (problem != null)
            Inset(
              top: FcSpace.x4,
              child: Semantics(
                liveRegion: true,
                child: TroubleHelp(
                  problem,
                  kind: machine.kind,
                  onRetry: examination.start,
                  onUse: (address) =>
                      context.cover(MoveMachineCover(machine.id, address)),
                  onFind: () => showFindGuide(context, kind: machine.kind),
                  onSignIn: () => context.cover(SignInAgainCover(machine.id)),
                ),
              ),
            )
          else if (examination.foundNothing)
            Inset(
              top: FcSpace.x4,
              child: Semantics(
                liveRegion: true,
                child: FcBanner(
                  tone: FcTone.success,
                  text: words.machinesCheckDoneWhy(machine.nameFor(words)),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.title, this.result);

  final String title;
  final CheckResult result;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    return FcRow(
      title: title,
      trailing: switch (result) {
        CheckResult.ok => FcIconView(
          FcIcon.done,
          size: symbolSize(context, 22),
          color: colors.tone(FcTone.success).ink,
          label: words.machinesCheckOk,
        ),
        CheckResult.failed => FcIconView(
          FcIcon.failed,
          size: symbolSize(context, 22),
          color: colors.tone(FcTone.danger).solid,
          label: words.machinesCheckFailed,
        ),
        CheckResult.pending ||
        CheckResult.skipped => FcSpinner(label: words.appBusy),
      },
    );
  }
}
