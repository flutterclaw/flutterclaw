import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/services/notices.dart' show NoticePermission;
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart' show PhoneReady;
import '../../words/words.dart';

/// What the first start leaves out, offered above the chats once the assistant
/// can answer: a row for each thing that is not done yet, until the card is
/// closed or nothing is left.
class SuggestionsCard extends ConsumerWidget {
  const SuggestionsCard({super.key});

  /// Below this height three rows would leave no room for the chats.
  static const double _short = 700;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider);
    // Who still has to hear the news has one card to read already.
    if (!preferences.isWelcomed.watch(context) ||
        !preferences.knowsServer.watch(context) ||
        preferences.closedSuggestions.watch(context)) {
      return const SizedBox.shrink();
    }
    final phone = ref.watch(thisPhoneProvider);
    if (phone.state.watch(context) is! PhoneReady ||
        !phone.accounts.all.watch(context).any((it) => it.isConfigured)) {
      return const SizedBox.shrink();
    }
    final agents = phone.agents.all.watch(context);
    if (agents.isEmpty) return const SizedBox.shrink();
    final agent =
        agents.where((it) => it.isDefault).firstOrNull ?? agents.first;
    final channels = phone.channels.all.watch(context);
    final notices = ref.watch(noticesProvider);
    final permission = notices.permission.watch(context);
    final facts = ref.watch(factsProvider);
    final host = ref.watch(phoneProvider);
    final words = context.words;

    return StreamBuilder(
      stream: host.changes,
      builder: (context, _) {
        final offers = [
          if (channels.isNotEmpty && !channels.any((it) => it.isConfigured))
            (
              icon: FcIcon.message,
              title: words.chatsMoreMessengers,
              open: () =>
                  AppNavigator.of(context)
                      .go(Destination.server, const [ChannelsSpot()]),
            ),
          if (facts.canControlScreen &&
              host.permission(PhoneAbility.screen) != PermissionState.granted)
            (
              icon: FcIcon.screen,
              title: words.chatsMoreApps,
              open: () => context.cover(const SettingsCover([OtherAppsSpot()])),
            ),
          if (permission != NoticePermission.granted)
            (
              icon: FcIcon.notifications,
              title: words.chatsMoreNotices,
              // Nobody is asked by the system a second time.
              open: permission == NoticePermission.notAsked
                  ? () => unawaited(notices.ask())
                  : notices.openSystemSettings,
            ),
        ];
        if (offers.isEmpty) return const SizedBox.shrink();
        final isTight =
            hasLargeText(context) || MediaQuery.sizeOf(context).height < _short;
        final shown = isTight ? offers.take(1).toList() : offers;
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FcSpace.x4,
            vertical: FcSpace.x1,
          ),
          child: FcCard(
            padding: const EdgeInsets.only(bottom: FcSpace.x1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    FcSpace.x4,
                    FcSpace.x1,
                    FcSpace.x1,
                    0,
                  ),
                  child: Row(
                    spacing: FcSpace.x2,
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: WholeWords(
                            words.chatsMoreTitle(agent.name),
                            style: context.type.headline,
                          ),
                        ),
                      ),
                      FcIconButton(
                        icon: FcIcon.close,
                        label: words.chatsMoreClose,
                        onPressed: () =>
                            preferences.closedSuggestions.value = true,
                      ),
                    ],
                  ),
                ),
                for (final (index, offer) in shown.indexed)
                  FcPlainRow(
                    key: ValueKey(offer.icon),
                    leading: FcIconView(offer.icon),
                    title: offer.title,
                    maxTitleLines: 2,
                    last: index == shown.length - 1,
                    onTap: offer.open,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
