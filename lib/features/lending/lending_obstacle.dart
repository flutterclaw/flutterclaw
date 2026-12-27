import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/parts/page_head.dart';
import '../../app/parts/steps.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../machines/parts/trouble_help.dart';

/// Why the agents of [machine] cannot use what this phone lends them, and what
/// to do there. Takes no room when they can.
class LendingObstacle extends StatelessWidget {
  const LendingObstacle(this.machine, {super.key});

  final Machine machine;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final warning = machine.info.watch(context).warning;
    if (warning == null) return const SizedBox(width: double.infinity);
    final name = machine.nameWithin(context);
    final missing = warning.missing;
    return Inset(
      top: FcSpace.x4,
      child: missing != null && _plainName.hasMatch(missing)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: FcSpace.x3,
              children: [
                FcBanner(
                  tone: FcTone.needsYou,
                  text: words.lendingPluginMissing(name),
                ),
                CopyLine(
                  'hermes plugins install $missing',
                  label: words.machinesRunThere,
                ),
                CopyLine('hermes plugins enable $missing'),
                const CopyLine('hermes gateway restart --detach'),
              ],
            )
          : TroubleHelp(
              warning,
              kind: machine.kind,
              text: warning.kind == TroubleKind.waitingForApproval
                  ? words.machinesWarningLending(name)
                  : null,
            ),
    );
  }

  /// The user is about to paste it into a terminal.
  static final RegExp _plainName = RegExp(r'^\w[\w.-]*$');
}
