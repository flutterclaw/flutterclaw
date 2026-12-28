import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Asks whether to end what [helper] lends. True once it is over.
Future<bool> endHelper(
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
  if (!isSure || !context.mounted) return false;
  return attempt(context, () => connections.removeHelper(helper.nodeId));
}

/// Other devices that lend their abilities to the agents of this phone.
class HelpersSection extends ConsumerWidget {
  const HelpersSection({super.key});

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
          onSelected: () => unawaited(endHelper(context, connections, helper)),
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
            selected: context.showsBeside(HelperSpot(helper.nodeId)),
            onTap: () => context.open(HelperSpot(helper.nodeId)),
            trailing: FcIconButton(
              icon: FcIcon.more,
              quiet: true,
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
