import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/notices.dart' show NoticePermission;
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../may/run_banner.dart';

/// Whether nobody hears of the results of [routine] without a notification: they
/// go to a chat of this phone and nowhere else.
bool needsNotices(Machine machine, Routine routine) =>
    machine.kind == MachineKind.phone &&
    routine.deliverTo == null &&
    !routine.isDone;

/// That the results of a routine come without a notification, with the way to
/// turn it on.
class NoticesBanner extends ConsumerWidget {
  const NoticesBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notices = ref.watch(noticesProvider);
    final permission = notices.permission.watch(context);
    if (permission == NoticePermission.granted) return const SizedBox.shrink();
    final words = context.words;
    return RunBanner(
      text: words.routinesUnheard,
      action: words.routinesUnheardTurnOn,
      // Nobody is asked by the system a second time.
      onAction: permission == NoticePermission.notAsked
          ? () => unawaited(notices.ask())
          : notices.openSystemSettings,
    );
  }
}
