import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../schedule_words.dart';
import '../support.dart';
import 'may_tool.dart';

/// That the last run had to do without something, with the way to allow it.
/// Gone as soon as it is allowed.
class RefusedBanner extends ConsumerWidget {
  const RefusedBanner({
    required this.machine,
    required this.routine,
    required this.refused,
    required this.onEdit,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final Set<String> refused;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (machine.kind != MachineKind.phone) return const SizedBox.shrink();
    final rules = ref.watch(thisPhoneProvider).agents.rules.watch(context);
    final missing = refused.difference(allowedIn(routine, rules));
    if (missing.isEmpty) return const SizedBox.shrink();
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final canEdit = changesRoutines(machine) && routine.canEdit;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.needsYou,
        text: words.routinesRefusedText(
          words.list([for (final tool in missing) words.mayTitle(tool)]),
        ),
        action: canEdit ? words.routinesRefusedAllow : null,
        onAction: canEdit ? onEdit : null,
      ),
    );
  }
}
