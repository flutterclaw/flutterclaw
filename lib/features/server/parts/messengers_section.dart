import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/mark.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../channels/channel_words.dart';

/// Connected in a few minutes, by anybody. Signal needs a computer that runs all
/// the time, so it stands with the others.
const List<String> _easy = ['whatsapp', 'telegram'];

/// Most people have the first ones already.
const List<String> _wellKnown = ['whatsapp', 'telegram', 'signal'];

/// [channels], the best known first.
List<ChannelView> offeredFirst(List<ChannelView> channels) => [
  for (final id in _wellKnown) ...channels.where((channel) => channel.id == id),
  ...channels.where((channel) => !_wellKnown.contains(channel.id)),
];

/// Where people write to the agents of this phone, how each of the messengers
/// is, and the way to connect another one. Until there is one, the easiest are
/// offered right here.
class ConnectMessengers extends ConsumerWidget {
  const ConnectMessengers({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final all = offeredFirst(
      ref.watch(thisPhoneProvider).channels.all.watch(context),
    );
    // What is broken stands on top. Its page says why, and what helps.
    final connected = [
      for (final channel in all)
        if (channel.isBroken) channel,
      for (final channel in all)
        if (channel.isConfigured && !channel.isBroken) channel,
    ];
    final others = [
      for (final channel in all)
        if (!channel.isConfigured) channel,
    ];
    final offered = [
      if (connected.isEmpty)
        for (final channel in others)
          if (_easy.contains(channel.id)) channel,
    ];
    final further = [
      for (final channel in others)
        if (!offered.contains(channel)) channel,
    ];
    return FcSection(
      header: words.serverMessengers,
      footer: connected.isEmpty ? words.serverMessengersWhy : null,
      children: [
        for (final channel in connected) _Messenger(channel),
        for (final channel in offered) _Offer(channel),
        if (further.isNotEmpty)
          FcRow(
            leading: Mark.icon(offered.isEmpty ? FcIcon.add : FcIcon.more),
            title: offered.isEmpty
                ? words.serverConnect
                : words.serverOtherMessengers,
            subtitle: further.length > 3
                ? words.serverConnectWhy(
                    words.row([further.first.name, further[1].name]),
                  )
                : words.row([for (final channel in further) channel.name]),
            selected: context.showsBeside(const ChannelsSpot()),
            onTap: () => context.open(const ChannelsSpot()),
          ),
      ],
    );
  }
}

class _Messenger extends StatelessWidget {
  const _Messenger(this.channel);

  final ChannelView channel;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final state = words.channelState(channel);
    final tone = channelTone(channel);
    final spot = ChannelSpot(channel.id);
    return FcRow(
      leading: Mark.channel(channel.id, name: channel.name),
      title: channel.name,
      subtitle: switch (channel.lastActivityAt) {
        final at? when !channel.needsOwner => words.serverFacts(
          state,
          When.of(context).inList(at),
        ),
        _ => state,
      },
      subtitleTone: tone == FcTone.neutral ? null : tone,
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}

/// One that is not connected yet. Its page is the guide.
class _Offer extends StatelessWidget {
  const _Offer(this.channel);

  final ChannelView channel;

  @override
  Widget build(BuildContext context) {
    final spot = ChannelSpot(channel.id);
    return FcRow(
      leading: Mark.channel(channel.id, name: channel.name),
      title: channel.name,
      subtitle: context.words.channelAbout(channel.id),
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}
