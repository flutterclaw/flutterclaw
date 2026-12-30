import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart' show PhoneReady;
import '../../words/words.dart';
import '../server/power_mode.dart';

/// Tells somebody whose app was set up before that the phone is a server now,
/// which nothing in their chats would show. A first start says it itself.
class NewsCard extends ConsumerWidget {
  const NewsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(preferencesProvider);
    final isNew =
        preferences.isWelcomed.watch(context) &&
        !preferences.knowsServer.watch(context);
    if (!isNew) return const SizedBox.shrink();
    final phone = ref.watch(thisPhoneProvider);
    final state = phone.state.watch(context);
    if (state is! PhoneReady ||
        !phone.accounts.all.watch(context).any((it) => it.isConfigured)) {
      return const SizedBox.shrink();
    }

    final words = context.words;
    final facts = ref.watch(factsProvider);
    final settings = phone.settings;
    settings.all.watch(context);
    final oldNumber = phone.channels.oldWhatsApp.watch(context);
    void close() {
      preferences.knowsServer.value = true;
      // It offers the same things, and would come up in the place of this one.
      preferences.closedSuggestions.value = true;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x4,
        vertical: FcSpace.x1,
      ),
      child: FcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x2,
          children: [
            Semantics(
              header: true,
              child: WholeWords(
                words.chatsNewsTitle,
                style: context.type.headline,
              ),
            ),
            WholeWords(
              joinSentences([
                !PowerMode.of(settings).isOn
                    ? words.chatsNewsOpen
                    : facts.isAndroid
                    ? words.chatsNewsAlways
                    : words.chatsNewsAlwaysApple,
                if (oldNumber != null)
                  words.inboxOldWhatsappText('+$oldNumber'),
                if (facts.canControlScreen) words.chatsNewsApps,
                if (state.movedIn?.later != null) words.chatsNewsMoved,
              ]),
              style: context.type.body,
            ),
            Wrap(
              spacing: FcSpace.x2,
              runSpacing: FcSpace.x2,
              children: [
                FcButton(
                  label: oldNumber == null
                      ? words.chatsNewsServer
                      : words.chatsNewsWhatsapp,
                  size: FcButtonSize.small,
                  onPressed: () {
                    close();
                    AppNavigator.of(context).go(Destination.server, [
                      if (oldNumber != null) ...const [
                        ChannelsSpot(),
                        ChannelSpot('whatsapp'),
                      ],
                    ]);
                  },
                ),
                // It leaves the card, which has a second thing to try.
                if (facts.canControlScreen)
                  FcButton(
                    label: words.appsTitle,
                    kind: FcButtonKind.secondary,
                    size: FcButtonSize.small,
                    onPressed: () =>
                        context.cover(const SettingsCover([OtherAppsSpot()])),
                  ),
                FcButton(
                  label: words.appClose,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  onPressed: close,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
