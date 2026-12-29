import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'channel_guide.dart';
import 'channel_home.dart';
import 'channel_logic.dart';
import 'whatsapp_guide.dart';
import 'whatsapp_take_over.dart';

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

  /// It was connected while this page is open.
  bool _isNew = false;

  /// Invites the Discord bot that was just connected to a server.
  Uri? _invite;

  /// Leaves the guide with everything as it was.
  void _keep() => setState(() => _isChanging = false);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final channels = ref.watch(thisPhoneProvider).channels;
    final channel = channels.all
        .watch(context)
        .where((channel) => channel.id == widget.channelId)
        .firstOrNull;
    // Before the guide, which would link anew.
    final oldLink = channel != null && isLinked(channel)
        ? channels.oldWhatsApp.watch(context)
        : null;
    final Widget page;
    if (channel == null) {
      page = FcPage(
        title: words.channelsTitle,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.message,
                title: words.channelsUnknown,
              ),
            ),
          ),
        ],
      );
    } else if (!channel.isConfigured && oldLink != null) {
      page = WhatsAppTakeOver(channel: channel, number: oldLink);
    } else if ((!channel.isConfigured || _isChanging) && isLinked(channel)) {
      page = WhatsAppGuide(
        key: ValueKey(channel.id),
        channel: channel,
        onCancel: _isChanging ? _keep : null,
        onLinked: () => setState(() {
          _isChanging = false;
          _isNew = true;
        }),
      );
    } else if (!channel.isConfigured || _isChanging) {
      page = ChannelGuide(
        key: ValueKey(channel.id),
        channel: channel,
        onCancel: _isChanging ? _keep : null,
        onConnected: (invite) => setState(() {
          _isChanging = false;
          _isNew = true;
          _invite = invite;
        }),
      );
    } else {
      page = ChannelHome(
        key: ValueKey(channel.id),
        channel: channel,
        invite: _invite,
        isNew: _isNew,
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
