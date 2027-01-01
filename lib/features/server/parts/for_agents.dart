import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../services/web_search_words.dart';

/// What the agents of this phone work with, each with its page.
class ConnectForAgents extends ConsumerWidget {
  const ConnectForAgents({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final search = phone.webSearch.state.watch(context).answering;
    final mail = phone.mail.all.watch(context);
    return FcSection(
      header: words.phoneForAgents,
      children: [
        FcRow(
          icon: FcIcon.approval,
          iconTile: true,
          title: words.phoneCanUse,
          subtitle: words.phoneCanUseWhy,
          selected: context.showsBeside(const LendingSpot()),
          onTap: () => context.open(const LendingSpot()),
        ),
        FcRow(
          icon: FcIcon.mail,
          iconTile: true,
          title: words.emailTitle,
          subtitle: switch (mail) {
            [] => words.serverEmailNone,
            [final account] => account.address,
            _ => words.emailCount(mail.length),
          },
          selected: context.showsBeside(const EmailSpot()),
          onTap: () => context.open(const EmailSpot()),
        ),
        FcRow(
          icon: FcIcon.search,
          iconTile: true,
          title: words.servicesSearch,
          subtitle: search == null
              ? words.phoneSearchCannot
              : words.servicesSearchNow(words.searchService(search)),
          subtitleTone: search == null ? FcTone.danger : null,
          selected: context.showsBeside(const WebSearchSpot()),
          onTap: () => context.open(const WebSearchSpot()),
        ),
      ],
    );
  }
}
