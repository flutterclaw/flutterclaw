import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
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
    final mail = phone.mail.all.watch(context);
    final search = phone.webSearch.state.watch(context).answering;
    final linux = ref.watch(linuxProvider).state.watch(context);
    final facts = ref.watch(factsProvider);
    final host = ref.watch(phoneProvider);
    return FcSection(
      header: words.phoneForAgents,
      children: [
        // iOS lets no app use another one.
        if (facts.isAndroid)
          StreamBuilder(
            stream: host.changes,
            builder: (context, _) => FcRow(
              icon: FcIcon.screen,
              iconTile: true,
              title: words.appsTitle,
              subtitle: !facts.canControlScreen
                  ? words.appsStoreTitle
                  : host.permission(PhoneAbility.screen) ==
                        PermissionState.granted
                  ? words.lendingAllowed
                  : words.lendingSwitchOff,
              selected: context.showsBeside(const OtherAppsSpot()),
              onTap: () => context.open(const OtherAppsSpot()),
            ),
          ),
        FcRow(
          icon: FcIcon.privacy,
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
            [] => words.emailNone,
            [final account] => account.address,
            _ => words.emailCount(mail.length),
          },
          selected: context.showsBeside(const EmailSpot()),
          onTap: () => context.open(const EmailSpot()),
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
        if (facts.isAndroid)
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
