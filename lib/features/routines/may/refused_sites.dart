import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import 'may_tool.dart';
import 'run_banner.dart';

/// That the last run did not use addresses the agent had put together itself, or
/// did not send anything to one that is not in the task, because nobody was there
/// to look at it. It does once the user allows the website for this routine, or
/// writes the addresses into the task.
///
/// A page can have led the agent to one of these websites. So nothing is allowed
/// before the user has read what that means, and several are chosen one by one.
class RefusedSites extends ConsumerWidget {
  const RefusedSites({
    required this.machine,
    required this.routine,
    required this.sites,
    required this.onEdit,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final Set<String> sites;

  /// Null when the routine cannot be changed.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isHere = machine.kind == MachineKind.phone;
    final missing = isHere
        ? sites.difference(
            sitesIn(
              routine,
              ref.watch(thisPhoneProvider).agents.rules.watch(context),
            ),
          )
        : sites;
    if (missing.isEmpty) return const SizedBox.shrink();
    final only = isHere && missing.length == 1 ? missing.single : null;
    return RunBanner(
      text: words.routinesRefusedSites(
        words.list([for (final site in missing) words.revealed(site)]),
      ),
      action: only != null
          ? words.routinesSitesAllow
          : isHere
          ? words.routinesRefusedAllow
          : words.routinesEditTitle,
      onAction: only != null && onEdit != null
          ? () => unawaited(_allow(context, ref, only))
          : onEdit,
    );
  }

  Future<void> _allow(BuildContext context, WidgetRef ref, String site) async {
    final words = context.words;
    final agents = ref.read(thisPhoneProvider).agents;
    final isSure = await showFcConfirm(
      context,
      title: words.routinesSitesTitle(words.revealed(site)),
      message: words.routinesSitesMore,
      confirm: words.appsCareAllow,
    );
    if (!isSure || !context.mounted) return;
    await attempt(context, () => agents.allowSiteInRoutine(routine.id, site));
  }
}
