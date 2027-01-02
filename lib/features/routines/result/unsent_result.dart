import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/origins.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import '../groups.dart';
import '../support.dart';

/// That the result below is not in the chat it was for, why, and what helps.
class UnsentResult extends StatelessWidget {
  const UnsentResult(
    this.entry, {
    required this.delivery,
    required this.onEdit,
    super.key,
  });

  final RoutineEntry entry;

  /// What the answer says about it. Null on machines whose answers do not.
  final Undelivered? delivery;

  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final delivery = this.delivery;
    final hasFailed =
        delivery == null || delivery.state == UndeliveredState.failed;
    final text = delivery == null
        ? [
            words.routinesLastNotSent,
            ?readableError(entry.routine.lastError),
          ].join('\n')
        : words.undelivered(delivery);
    final color = hasFailed
        ? context.colors.tone(FcTone.danger).ink
        : context.colors.textSecondary;
    return FcRowSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x3,
        children: [
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FcSpace.x2,
              children: [
                FcIconView(
                  hasFailed ? FcIcon.failed : FcIcon.info,
                  size: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.6)
                      .scale(FcSpace.x5),
                  color: color,
                ),
                Expanded(
                  child: NaturalText.label(
                    text,
                    maxLines: linesFor(context, 6),
                    style: context.type.callout.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
          if (delivery?.state != UndeliveredState.waiting)
            UnsentButtons(entry, onEdit: onEdit),
        ],
      ),
    );
  }
}

/// Sending the last result again, which costs nothing and repeats no work, and
/// changing where it goes.
class UnsentButtons extends ConsumerStatefulWidget {
  const UnsentButtons(this.entry, {required this.onEdit, super.key});

  final RoutineEntry entry;
  final VoidCallback onEdit;

  @override
  ConsumerState<UnsentButtons> createState() => _UnsentButtonsState();
}

class _UnsentButtonsState extends ConsumerState<UnsentButtons> with Acting {
  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final RoutineEntry(:machine, :routine) = widget.entry;
    return Wrap(
      spacing: FcSpace.x2,
      runSpacing: FcSpace.x2,
      children: [
        // No protocol has a way to ask another machine for this.
        if (machine.kind == MachineKind.phone)
          FcButton(
            label: words.chatSendAgain,
            icon: FcIcon.retry,
            kind: FcButtonKind.secondary,
            size: FcButtonSize.small,
            busy: isBusy(),
            onPressed: () => unawaited(
              act(
                () => ref
                    .read(thisPhoneProvider)
                    .agents
                    .sendResultAgain(routine.id),
                done: words.routinesSentAgain(routine.name),
              ),
            ),
          ),
        if (changesRoutines(machine) && routine.canEdit)
          FcButton(
            label: words.routinesChange,
            kind: FcButtonKind.secondary,
            size: FcButtonSize.small,
            onPressed: widget.onEdit,
          ),
      ],
    );
  }
}
