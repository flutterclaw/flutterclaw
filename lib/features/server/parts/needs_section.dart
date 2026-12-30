import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart' show BrokenChannel;
import '../../../words/words.dart';
import '../../channels/channel_refusal.dart';
import '../../settings/attention.dart';
import '../../settings/attention_section.dart';
import '../background.dart';
import '../power_mode.dart';
import '../stopped.dart';

/// What keeps people from reaching the agents of this phone, each with the way to
/// mend it. Takes no room when nothing does. What agents ask is not here: Chats
/// says how much of it waits, next to the way to it.
class ConnectNeeds extends ConsumerWidget {
  const ConnectNeeds(this.background, {super.key});

  final Background background;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    phone.settings.all.watch(context);
    final attention = attentionFor(
      phone: phone.state.watch(context),
      accounts: phone.accounts.all.watch(context),
      isFull: phone.storage.data.watch(context).isFull,
      machines: const [],
      notices: ref.watch(noticesProvider).permission.watch(context),
      // Whoever leaves the phone alone wants to hear from it.
      hasRoutines: true,
    ).where((item) => item is! PhoneNotWorking);
    final broken = [
      for (final channel in phone.channels.all.watch(context))
        if (channel.isBroken) channel,
    ];
    final oldNumber = phone.channels.oldWhatsApp.watch(context);
    final rows = [
      if (watchIsStopped(context, ref, background))
        FcRow(
          icon: FcIcon.pause,
          iconTone: FcTone.needsYou,
          title: words.serverStopped,
          subtitle: words.serverStoppedWhy,
          onTap: () => unawaited(
            attempt(
              context,
              () => PowerMode.start(
                ref.read(thisPhoneProvider).settings,
                ref.read(serverWatchProvider),
              ),
            ),
          ),
        ),
      for (final item in attention) attentionRow(context, item),
      for (final channel in broken)
        FcRow(
          icon: FcIcon.message,
          iconTone: FcTone.danger,
          title: words.serverMessengerProblem(channel.name),
          subtitle: words.channelAttention(channel),
          selected: context.showsBeside(ChannelSpot(channel.id)),
          onTap: () => context.open(ChannelSpot(channel.id)),
        ),
      if (oldNumber != null)
        FcRow(
          icon: FcIcon.message,
          title: words.inboxOldWhatsapp,
          subtitle: words.inboxOldWhatsappText('+$oldNumber'),
          selected: context.showsBeside(const ChannelSpot('whatsapp')),
          onTap: () => context.open(const ChannelSpot('whatsapp')),
        ),
      if (background.isFree == false && PowerMode.of(phone.settings).isOn)
        FcRow(
          icon: FcIcon.battery,
          iconTone: FcTone.needsYou,
          title: words.serverBatteryHeld,
          subtitle: words.serverBatteryHeldWhy,
          onTap: () => unawaited(
            attempt(context, ref.read(outsideProvider).askForBackground),
          ),
        ),
    ];
    if (rows.isEmpty) return const SizedBox(width: double.infinity);
    return FcSection(header: words.serverNeedsYou, children: rows);
  }
}
