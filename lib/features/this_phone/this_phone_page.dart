import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/needs_you.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/services/linux_home.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../services/web_search_words.dart';
import 'parts/background_row.dart';
import 'parts/phone_state.dart';
import 'parts/saving_row.dart';

/// This phone as a machine: how its agents are, who can use them, and what they
/// can use.
class ThisPhonePage extends ConsumerWidget {
  const ThisPhonePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final facts = ref.watch(factsProvider);
    final look = PhoneLook.watch(context, ref);
    return FcPage(
      title: words.appThisPhone,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            icon: FcIcon.phone,
            title: facts.deviceName,
            subtitle: facts.isAndroid
                ? words.phoneAndroid(facts.systemVersion)
                : words.phoneIos(facts.systemVersion),
            state: look.label,
            tone: look.tone,
          ),
        ),
        const SliverToBoxAdapter(child: PhoneObstacle()),
        const SliverToBoxAdapter(child: SavingRow()),
        const SliverToBoxAdapter(child: _Outside()),
        const SliverToBoxAdapter(child: _ForAgents()),
        if (facts.isAndroid) const SliverToBoxAdapter(child: BackgroundRow()),
        SliverToBoxAdapter(
          child: Inset(
            top: FcSpace.x6,
            child: WholeWords(
              words.phoneAppVersion(facts.version, facts.build),
              textAlign: TextAlign.center,
              style: context.type.footnote.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }
}

class _Outside extends ConsumerWidget {
  const _Outside();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final look = PhoneLook.watch(context, ref);
    final reach = phone.connections.status.watch(context).reach;
    final clients = phone.connections.clients.watch(context).length;
    final waiting = ref
        .watch(needsProvider)
        .watch(context)
        .where(
          (need) =>
              need is SignInNeed || need is PairingNeed || need is HelperNeed,
        )
        .length;
    final channels = phone.channels.all.watch(context);
    final connected = [
      for (final channel in channels)
        if (channel.isConfigured && channel.isEnabled) channel,
    ];
    final hasProblem = connected.any((channel) => channel.needsOwner);
    return FcSection(
      header: words.phoneOutside,
      children: [
        FcRow(
          icon: FcIcon.network,
          iconTone: FcTone.info,
          title: words.phoneWho,
          subtitle: !look.isReady
              ? look.label
              : switch (reach) {
                  GatewayReach.off => words.phoneReachOff,
                  GatewayReach.loopback => words.phoneWhoHere,
                  GatewayReach.network => words.phoneWhoNetwork(clients),
                },
          trailing: waiting == 0
              ? null
              : FcBadge(count: waiting, label: words.phoneWaiting(waiting)),
          selected: context.showsBeside(const ConnectionsSpot()),
          onTap: () => context.open(const ConnectionsSpot()),
        ),
        FcRow(
          icon: FcIcon.message,
          iconTone: hasProblem ? FcTone.danger : FcTone.info,
          title: words.phoneChannels,
          subtitle: hasProblem
              ? words.phoneChannelsProblem
              : connected.isEmpty
              ? words.phoneChannelsNone
              : words.phoneChannelsOn(connected.length),
          subtitleTone: hasProblem ? FcTone.danger : null,
          selected: context.showsBeside(const ChannelsSpot()),
          onTap: () => context.open(const ChannelsSpot()),
        ),
      ],
    );
  }
}

class _ForAgents extends ConsumerWidget {
  const _ForAgents();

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
