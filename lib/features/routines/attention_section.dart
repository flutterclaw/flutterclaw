import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart' show ProviderView;
import '../../words/words.dart';
import 'groups.dart';
import 'result/account_behind.dart';
import 'result/advice.dart';
import 'result/remedy_buttons.dart';
import 'result/unsent_result.dart';
import 'routine_row.dart';
import 'schedule_words.dart';

/// A routine whose last run failed, or whose result was not sent: why, and the
/// one thing to try. Running it again comes second when its account cannot work
/// before the user has seen to it.
class AttentionSection extends ConsumerStatefulWidget {
  const AttentionSection(this.entry, this.shared, {this.header, super.key});

  final RoutineEntry entry;
  final RowContext shared;
  final String? header;

  @override
  ConsumerState<AttentionSection> createState() => _AttentionSectionState();
}

class _AttentionSectionState extends ConsumerState<AttentionSection> {
  /// The user was where it can be repaired. Only a run shows whether it is.
  bool _wasThere = false;

  /// What has to be done first, and with which account.
  (List<RunRemedy>, ProviderView?) _first(BuildContext context) {
    final entry = widget.entry;
    if (_wasThere || entry.machine.kind != MachineKind.phone) {
      return (const [], null);
    }
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final account = accountBehind(
      context,
      accounts,
      entry.machine,
      entry.routine,
    );
    final remedies = remediesFor(context, accounts, account);
    return (possibleRemedies(remedies, entry, account), account);
  }

  @override
  void didUpdateWidget(AttentionSection old) {
    super.didUpdateWidget(old);
    // It was tried, and has failed again.
    if (old.entry.routine.lastRunAt != widget.entry.routine.lastRunAt) {
      _wasThere = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AttentionSection(:entry, :shared, :header) = widget;
    final (remedies, account) = _first(context);
    final words = context.words;
    final routine = entry.routine;
    final actions = shared.actions;
    final danger = context.colors.tone(FcTone.danger);
    final isUnsent = routine.lastResult == RoutineResult.notSent;
    final what = isUnsent
        ? words.routinesLastNotSent
        : words.routinesLastFailed;
    final error = readableError(routine.lastError);
    return FcSection(
      header: header,
      children: [
        FcRow(
          leading: OrbOf(agentOf(context, entry.machine, routine.agentId)),
          title: routine.name,
          maxTitleLines: 2,
          subtitle: words.routinesFacts(
            words.scheduleWithZone(
              routine.timing,
              When.of(context),
              shared.now(),
            ),
            agentLine(context, entry, showsMachine: shared.showsMachine),
          ),
          disclosure: context.fc.isApple,
          selected: shared.isOpen(entry),
          onTap: () => shared.open(entry),
          menu: actions.routineMenu(entry),
        ),
        FcRowSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: FcSpace.x2,
                  children: [
                    FcIconView(
                      FcIcon.failed,
                      size: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.6)
                          .scale(FcSpace.x5),
                      color: danger.ink,
                      // Otherwise the words beside it say so.
                      label: error == null || isUnsent ? null : what,
                    ),
                    Expanded(
                      child: NaturalText.label(
                        // The reason alone sounds like one of the work.
                        isUnsent && error != null
                            ? '$what\n$error'
                            : error ?? what,
                        maxLines: linesFor(context, 3),
                        style: context.type.callout.copyWith(color: danger.ink),
                      ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: isUnsent
                    ? UnsentButtons(
                        entry,
                        onEdit: () => actions.editRoutine(entry),
                      )
                    : remedies.isNotEmpty
                    ? RemedyButtons(
                        remedies: remedies,
                        entry: entry,
                        actions: actions,
                        account: account,
                        onTaken: () => setState(() => _wasThere = true),
                      )
                    : FcButton(
                        label: words.routinesRunAgain,
                        icon: FcIcon.retry,
                        kind: FcButtonKind.secondary,
                        size: FcButtonSize.small,
                        busy: actions.isStarting(entry),
                        onPressed: () => actions.runRoutine(entry),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
