import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'background_note.dart';
import 'channel_words.dart';

/// The messengers through which people reach the agents.
class ChannelsPage extends StatelessWidget {
  const ChannelsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.channelsTitle, child: const _Channels());
}

class _Channels extends ConsumerWidget {
  const _Channels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final channels = ref.watch(thisPhoneProvider).channels;
    final all = channels.all.watch(context);
    final requests = channels.requests.watch(context);
    final oldNumber = channels.oldWhatsApp.watch(context);
    final connected = [
      for (final channel in all)
        if (channel.isConfigured) channel,
    ];
    final others = [
      for (final channel in all)
        if (!channel.isConfigured) channel,
    ];
    final names = {for (final channel in all) channel.id: channel.name};
    return FcPage(
      title: words.channelsTitle,
      grouped: true,
      slivers: [
        const SliverToBoxAdapter(child: BackgroundNote()),
        if (requests.isNotEmpty)
          FcSliverSection(
            header: words.channelsWaiting,
            itemCount: requests.length,
            itemBuilder: (context, index) {
              final request = requests[index];
              final name = words.revealed(
                request.senderName ?? request.senderId,
              );
              return FcRow(
                leading: Mark.channel(
                  request.channel,
                  name: names[request.channel] ?? request.channel,
                ),
                title: request.isGroup
                    ? words.channelsGroupWaits(name)
                    : words.channelsPersonWaits(name),
                subtitle: words.channelsNeedsYou,
                subtitleTone: FcTone.needsYou,
                onTap: () => context.open(ChannelSpot(request.channel)),
              );
            },
          ),
        if (connected.isNotEmpty)
          FcSliverSection(
            header: words.channelsYours,
            itemCount: connected.length,
            itemBuilder: (context, index) => _ConnectedRow(connected[index]),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.channelsAdd,
            footer: words.channelsText,
            children: [
              for (final channel in others)
                _OfferRow(
                  channel,
                  oldNumber: channel.id == 'whatsapp' ? oldNumber : null,
                ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _ConnectedRow extends StatelessWidget {
  const _ConnectedRow(this.channel);

  final ChannelView channel;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final spot = ChannelSpot(channel.id);
    final state = words.channelState(channel);
    final account = channel.accountName;
    final last = channel.lastActivityAt;
    return FcRow(
      leading: Mark.channel(channel.id, name: channel.name),
      title: channel.name,
      // Where all is well, whom one writes to says more than that it is so.
      subtitle:
          account != null &&
              channel.isEnabled &&
              channel.state == 'connected' &&
              !channel.needsOwner
          ? words.revealed(account)
          : state,
      subtitleTone: channelTone(channel),
      // With large text the line below the name needs the room.
      value: last == null || MediaQuery.textScalerOf(context).scale(1) > 1.3
          ? null
          : When.of(context).inList(last),
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}

class _OfferRow extends StatelessWidget {
  const _OfferRow(this.channel, {this.oldNumber});

  final ChannelView channel;

  /// The number of a link from version 1 that can go on.
  final String? oldNumber;

  @override
  Widget build(BuildContext context) {
    final spot = ChannelSpot(channel.id);
    return FcRow(
      leading: Mark.channel(channel.id, name: channel.name),
      title: channel.name,
      subtitle: switch (oldNumber) {
        final number? => context.words.inboxOldWhatsappText('+$number'),
        null => context.words.channelAbout(channel.id),
      },
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}
