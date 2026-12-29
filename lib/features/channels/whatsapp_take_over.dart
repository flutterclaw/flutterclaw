import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Offers to go on with the link that version 1 made, in place of linking again.
class WhatsAppTakeOver extends ConsumerStatefulWidget {
  const WhatsAppTakeOver({
    required this.channel,
    required this.number,
    super.key,
  });

  final ChannelView channel;

  /// The account of the old link, in digits.
  final String number;

  @override
  ConsumerState<WhatsAppTakeOver> createState() => _WhatsAppTakeOverState();
}

class _WhatsAppTakeOverState extends ConsumerState<WhatsAppTakeOver>
    with Acting {
  late final Channels _channels = ref.read(thisPhoneProvider).channels;

  Future<void> _leave() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.channelsWhatsappOldLeaveTitle,
      message: words.channelsWhatsappOldLeaveText,
      confirm: words.channelsWhatsappOldLeave,
    );
    if (!sure || !mounted) return;
    await act(_channels.declineOldWhatsApp);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcPage(
      title: widget.channel.name,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.channelsWhatsappOldText('+${widget.number}'),
            children: [
              FcButtonRow(
                label: words.channelsWhatsappOldGoOn,
                icon: FcIcon.connection,
                busy: isBusy(),
                onPressed: isBusy()
                    ? null
                    : () => unawaited(act(_channels.takeOverOldWhatsApp)),
              ),
              FcButtonRow(
                label: words.channelsWhatsappOldAnew,
                icon: FcIcon.message,
                onPressed: isBusy() ? null : () => unawaited(_leave()),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
