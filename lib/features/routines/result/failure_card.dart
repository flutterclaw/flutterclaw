import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart' show ProviderView;
import '../../../words/words.dart';
import '../../accounts/account_facts.dart';
import '../actions.dart';
import '../groups.dart';
import 'account_behind.dart';
import 'advice.dart';
import 'last_runs.dart';
import 'remedy_buttons.dart';
import 'run_error.dart';

/// That the last run failed, why, and what helps.
class FailureCard extends ConsumerWidget {
  const FailureCard({
    required this.entry,
    required this.runs,
    required this.actions,
    super.key,
  });

  final RoutineEntry entry;
  final LastRuns runs;
  final RoutineActing<StatefulWidget> actions;

  Machine get machine => entry.machine;
  Routine get routine => entry.routine;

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

  /// The account that refused, when it is one of this phone. A run that does not
  /// name it used the one of its model, which then is known not to work.
  ProviderView? _account(
    BuildContext context,
    WidgetRef ref,
    ChatFailure? failure,
  ) {
    if (failure == null || machine.kind != MachineKind.phone) return null;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final usual = accountBehind(context, accounts, machine, routine);
    return accountCalled(context, accounts, failure.provider) ??
        (usual != null && healthOf(usual).needsUser ? usual : null);
  }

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
    final account = _account(context, ref, failure);
    final remedies = possibleRemedies(
      advice?.remedies ?? const [],
      entry,
      account,
    );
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
          if (remedies.isNotEmpty)
            RemedyButtons(
              remedies: remedies,
              entry: entry,
              actions: actions,
              account: account,
            ),
        ],
      ),
    );
  }
}
