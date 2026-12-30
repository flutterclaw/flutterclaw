import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../services/web_search_words.dart';

/// What the agents work with and what works without anybody looking at it: who
/// searches the web for them, and their Linux.
class ServerTools extends ConsumerWidget {
  const ServerTools({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final search = ref
        .watch(thisPhoneProvider)
        .webSearch
        .state
        .watch(context)
        .answering;
    final linux = ref.watch(linuxProvider).state.watch(context);
    return FcSection(
      header: words.phoneForAgents,
      children: [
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
        FcRow(
          icon: FcIcon.terminal,
          iconTile: true,
          title: words.phoneLinux,
          subtitle: switch (linux) {
            LinuxUnsupported() => words.phoneLinuxCannot,
            LinuxMissing() => words.phoneLinuxMissing,
            LinuxInstalling(:final done) => words.phoneLinuxInstalling(
              words.percent(done),
            ),
            LinuxReady(:final version) => version,
            LinuxBroken() => words.phoneLinuxBroken,
          },
          subtitleTone: linux is LinuxBroken ? FcTone.danger : null,
          selected: context.showsBeside(const LinuxSpot()),
          onTap: () => context.open(const LinuxSpot()),
        ),
      ],
    );
  }
}
