import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/services/notices.dart' show NoticePermission, Notices;
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart' show PhoneReady;
import '../../words/words.dart';

/// What the card can offer, in this order.
enum _Offer { messengers, apps, notices }

/// What the first start leaves out, offered above the chats once the assistant
/// can answer: a row for each thing that is not done yet, until the card is
/// closed or nothing is left.
class SuggestionsCard extends ConsumerStatefulWidget {
  const SuggestionsCard({super.key});

  @override
  ConsumerState<SuggestionsCard> createState() => _SuggestionsCardState();
}

class _SuggestionsCardState extends ConsumerState<SuggestionsCard> {
  /// Below this height three rows would leave no room for the chats.
  static const double _short = 700;

  /// What may be there. Null until the card could be seen for the first time.
  Set<_Offer>? _settled;

  /// Rows only come while nobody sees the page, and in its first picture. Later
  /// they would push the chats down below a finger that is on its way.
  List<_Offer> _withoutLate(List<_Offer> offers, {required bool isInSight}) {
    final settled = _settled;
    if (!isInSight || settled == null) {
      _settled = offers.toSet();
      return offers;
    }
    return offers.where(settled.contains).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isInSight = TickerMode.valuesOf(context).enabled;
    final preferences = ref.watch(preferencesProvider);
    // Who still has to hear the news has one card to read already.
    if (!preferences.isWelcomed.watch(context) ||
        !preferences.knowsServer.watch(context) ||
        preferences.closedSuggestions.watch(context)) {
      _settled = null;
      return const SizedBox.shrink();
    }
    final phone = ref.watch(thisPhoneProvider);
    final accounts = phone.accounts.all.watch(context);
    final agents = phone.agents.all.watch(context);
    final channels = phone.channels.all.watch(context);
    final notices = ref.watch(noticesProvider);
    final permission = notices.permission.watch(context);
    final facts = ref.watch(factsProvider);
    final host = ref.watch(phoneProvider);
    final words = context.words;
    // None of these lists is empty once the phone has told what it has.
    final isKnown =
        phone.state.watch(context) is PhoneReady &&
        accounts.isNotEmpty &&
        agents.isNotEmpty &&
        channels.isNotEmpty;

    return StreamBuilder(
      stream: host.changes,
      builder: (context, _) {
        final offers = <_Offer>[];
        var name = preferences.suggestionsFor.value ?? '';
        if (isKnown) {
          name =
              (agents.where((it) => it.isDefault).firstOrNull ?? agents.first)
                  .name;
          if (accounts.any((it) => it.isConfigured)) {
            offers.addAll([
              if (!channels.any((it) => it.isConfigured)) _Offer.messengers,
              if (facts.canControlScreen &&
                  host.permission(PhoneAbility.screen) !=
                      PermissionState.granted)
                _Offer.apps,
              if (permission != NoticePermission.granted) _Offer.notices,
            ]);
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            preferences
              ..suggestions.value = offers.isEmpty
                  ? null
                  : offers.map((it) => it.name).join(' ')
              ..suggestionsFor.value = offers.isEmpty ? null : name;
          });
        } else {
          final last = preferences.suggestions.value?.split(' ') ?? const [];
          offers.addAll(_Offer.values.where((it) => last.contains(it.name)));
        }
        final ready = _withoutLate(offers, isInSight: isInSight);
        if (ready.isEmpty) return const SizedBox.shrink();
        final isTight =
            hasLargeText(context) || MediaQuery.sizeOf(context).height < _short;
        final shown = isTight ? ready.take(1).toList() : ready;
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
                            words.chatsMoreTitle(name),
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
                    key: ValueKey(offer),
                    leading: FcIconView(switch (offer) {
                      _Offer.messengers => FcIcon.message,
                      _Offer.apps => FcIcon.screen,
                      _Offer.notices => FcIcon.notifications,
                    }),
                    title: switch (offer) {
                      _Offer.messengers => words.chatsMoreMessengers,
                      _Offer.apps => words.chatsMoreApps,
                      _Offer.notices => words.chatsMoreNotices,
                    },
                    maxTitleLines: 2,
                    last: index == shown.length - 1,
                    onTap: () => _open(offer, notices),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _open(_Offer offer, Notices notices) {
    switch (offer) {
      case _Offer.messengers:
        AppNavigator.of(context).go(Destination.server, const [ChannelsSpot()]);
      case _Offer.apps:
        context.cover(const SettingsCover([OtherAppsSpot()]));
      // Nobody is asked by the system a second time.
      case _Offer.notices
          when notices.permission.value != NoticePermission.notAsked:
        notices.openSystemSettings();
      case _Offer.notices:
        unawaited(notices.ask());
    }
  }
}
