import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../services/web_search_words.dart';

/// What the agents of this phone can use, each with its page.
class ServerForAgents extends ConsumerWidget {
  const ServerForAgents({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final services = phone.services.all.watch(context).length;
    final search = phone.webSearch.state.watch(context).answering;
    final linux = ref.watch(linuxProvider).state.watch(context);
    return FcSection(
      header: words.phoneForAgents,
      children: [
        FcRow(
          icon: FcIcon.privacy,
          iconTile: true,
          title: words.phoneCanUse,
          subtitle: words.phoneCanUseWhy,
          selected: context.showsBeside(const LendingSpot()),
          onTap: () => context.open(const LendingSpot()),
        ),
        FcRow(
          icon: FcIcon.connection,
          iconTile: true,
          title: words.phoneServices,
          subtitle: services == 0
              ? words.phoneServicesNone
              : words.phoneServicesOn(services),
          selected: context.showsBeside(const ServicesSpot()),
          onTap: () => context.open(const ServicesSpot()),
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
        // iOS lets no app run programs of its own.
        if (ref.watch(factsProvider).isAndroid)
          FcRow(
            icon: FcIcon.terminal,
            iconTile: true,
            title: words.phoneLinux,
            subtitle: switch (linux) {
              LinuxUnsupported(isLeftOut: true) => words.phoneLinuxLeftOut,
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
