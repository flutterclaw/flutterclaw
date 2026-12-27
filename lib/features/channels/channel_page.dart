import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'channel_guide.dart';
import 'channel_home.dart';

/// One messenger: connecting it, then who may write and which agent answers.
class ChannelPage extends ConsumerStatefulWidget {
  const ChannelPage({required this.channelId, super.key});

  final String channelId;

  @override
  ConsumerState<ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends ConsumerState<ChannelPage> {
  /// The settings are being changed with the guide.
  bool _isChanging = false;

  /// Invites the Discord bot that was just connected to a server.
  Uri? _invite;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final channels = ref.watch(thisPhoneProvider).channels;
    final channel = channels.all
        .watch(context)
        .where((channel) => channel.id == widget.channelId)
        .firstOrNull;
    final Widget page;
    if (channel == null) {
      page = FcPage(
        title: widget.channelId == 'whatsapp'
            ? 'WhatsApp'
            : words.channelsTitle,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.message,
                art: widget.channelId == 'whatsapp'
                    ? Mark.channel(
                        'whatsapp',
                        name: 'WhatsApp',
                        size: FcSpace.x12 + FcSpace.x6,
                      )
                    : null,
                title: widget.channelId == 'whatsapp'
                    ? words.channelsWhatsappTitle
                    : words.channelsUnknown,
                text: widget.channelId == 'whatsapp'
                    ? words.channelsWhatsappText
                    : null,
                action: widget.channelId == 'whatsapp'
                    ? words.channelsWhatsappMachines
                    : null,
                onAction: () => context.open(const MachinesSpot()),
              ),
            ),
          ),
        ],
      );
    } else if (!channel.isConfigured || _isChanging) {
      page = ChannelGuide(
        key: ValueKey(channel.id),
        channel: channel,
        onCancel: _isChanging
            ? () => setState(() => _isChanging = false)
            : null,
        onConnected: (invite) => setState(() {
          _isChanging = false;
          _invite = invite;
        }),
      );
    } else {
      page = ChannelHome(
        key: ValueKey(channel.id),
        channel: channel,
        invite: _invite,
        onChange: () => setState(() => _isChanging = true),
        // From here, because this context outlives the removed messenger.
        onRemoved: () {
          if (context.mounted) context.leave();
        },
      );
    }
    return PhoneGate(title: channel?.name ?? words.channelsTitle, child: page);
  }
}
