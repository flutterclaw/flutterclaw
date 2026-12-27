import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';
import '../state/link_mood.dart';
import '../state/live_watch.dart';
import 'link_strip.dart';

/// Says that [machines] cannot be reached, once for all of them. What this phone
/// remembers of them stays in the list.
class LinkLine extends ConsumerWidget {
  const LinkLine(this.machines, {this.namesBlocked = true, super.key});

  final List<Machine> machines;

  /// Whether it is also about those where the user has to do something. A page
  /// that lists them anyway leaves them out.
  final bool namesBlocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gone = <Machine>[];
    var isOffline = false;
    for (final machine in machines) {
      switch (ref.watch(linkMoodProvider(machine.id)).watch(context)) {
        case LinkMood.fine || LinkMood.brief:
          break;
        case LinkMood.blocked:
          if (namesBlocked) gone.add(machine);
        case final mood:
          isOffline |= mood == LinkMood.offline;
          gone.add(machine);
      }
    }
    if (gone.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
      child: gone.length == 1 || isOffline
          ? LinkStrip(gone.first, canSendLater: false)
          : FcConnectionStrip(
              text: context.words.linkMachinesGone(gone.length),
              action: context.words.linkMachinesShow,
              onAction: () =>
                  context.cover(const SettingsCover([MachinesSpot()])),
            ),
    );
  }
}
