import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import '../../settings/links.dart';

/// In the edition from Google Play: why agents do not use other apps, where the
/// edition is that can, and what they do here.
class StoreEdition extends ConsumerWidget {
  const StoreEdition({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          footer: words.appsStoreMove,
          children: [
            FcRow(
              icon: FcIcon.screen,
              title: words.appsStoreTitle,
              subtitle: words.appsStoreText,
            ),
            FcButtonRow(
              label: words.appsStoreGet,
              icon: FcIcon.web,
              onPressed: () => unawaited(
                browse(context, ref.read(outsideProvider), Links.releases),
              ),
            ),
          ],
        ),
        FcSection(
          header: words.appsStoreCan,
          children: [
            FcRow(
              icon: FcIcon.apps,
              title: words.appsStoreOpen,
              subtitle: words.appsStoreOpenMore,
            ),
            FcRow(
              icon: FcIcon.message,
              title: words.appsStoreShare,
              subtitle: words.appsStoreShareMore,
            ),
            FcRow(
              icon: FcIcon.alarm,
              title: words.appsStoreClock,
              subtitle: words.appsStoreClockMore,
            ),
          ],
        ),
      ],
    );
  }
}
