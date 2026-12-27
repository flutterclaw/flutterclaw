import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Other devices that lend their abilities to the agents of this phone.
class HelpersSection extends ConsumerWidget {
  const HelpersSection({super.key});

  Future<void> _remove(
    BuildContext context,
    Connections connections,
    NodeSummary helper,
  ) async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.phoneHelperEndAsk(helper.name),
      message: words.phoneHelperEndWhy,
      confirm: words.appRemove,
      destructive: true,
    );
    if (!isSure || !context.mounted) return;
    await attempt(context, () => connections.removeHelper(helper.nodeId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final connections = ref.watch(thisPhoneProvider).connections;
    final helpers = [
      for (final helper in connections.helpers.watch(context))
        // The others are among the requests on top.
        if (!helper.isWaiting) helper,
    ];
    if (helpers.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: words.phoneHelpers,
      footer: words.phoneHelpersWhy,
      itemCount: helpers.length,
      itemBuilder: (context, index) {
        final helper = helpers[index];
        final remove = FcAction(
          label: words.appRemove,
          icon: FcIcon.delete,
          destructive: true,
          onSelected: () => unawaited(_remove(context, connections, helper)),
        );
        return FcSwipe(
          trailing: [remove],
          child: FcRow(
            icon: FcIcon.phone,
            iconTone: helper.isConnected ? FcTone.success : FcTone.neutral,
            title: helper.name,
            subtitle: helper.isConnected
                ? words.phoneHelperCan(helper.commands.length)
                : words.phoneHelperAway,
            trailing: FcIconButton(
              icon: FcIcon.more,
              label: words.appMore,
              size: FcButtonSize.small,
              onPressed: null,
              menu: [remove],
            ),
          ),
        );
      },
    );
  }
}
