import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/mark.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../channels/channel_words.dart';

/// Most people have the first ones already.
const List<String> _wellKnown = ['whatsapp', 'telegram', 'signal'];

/// [channels] as they are offered to somebody who has none, the best known
/// first.
List<ChannelView> offeredFirst(List<ChannelView> channels) => [
  for (final id in _wellKnown) ...channels.where((channel) => channel.id == id),
  ...channels.where((channel) => !_wellKnown.contains(channel.id)),
];

/// Where people write to the agents of this phone, how each of the messengers
/// is, and the way to connect another one.
class ServerMessengers extends ConsumerWidget {
  const ServerMessengers({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final all = ref.watch(thisPhoneProvider).channels.all.watch(context);
    final connected = [
      for (final channel in all)
        if (channel.isConfigured) channel,
    ];
    final others = [
      for (final channel in offeredFirst(all))
        if (!channel.isConfigured) channel,
    ];
    return FcSection(
      header: words.serverMessengers,
      footer: connected.isEmpty ? words.serverMessengersWhy : null,
      children: [
        for (final channel in connected) _Messenger(channel),
        if (others.isNotEmpty)
          FcRow(
            icon: FcIcon.add,
            iconTile: true,
            title: words.serverConnect,
            subtitle: others.length > 2
                ? words.serverConnectWhy(
                    words.row([others.first.name, others[1].name]),
                  )
                : words.row([for (final channel in others) channel.name]),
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
