import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart';
import '../../words/words.dart';
import 'choice_sheet.dart';

/// Whether answers show pictures from the web without a tap.
class WebPicturesSection extends ConsumerWidget {
  const WebPicturesSection({super.key});

  static Future<void> _choose(
    BuildContext context,
    Preference<PictureLoading> preference,
  ) async {
    final words = context.words;
    final chosen = await showChoiceSheet(
      context,
      title: words.settingsPrivacyPictures,
      choices: [
        for (final loading in PictureLoading.values)
          (
            value: loading,
            title: _nameOf(words, loading),
            subtitle: switch (loading) {
              PictureLoading.always => words.settingsPrivacyPicturesAlwaysText,
              PictureLoading.ask => words.settingsPrivacyPicturesAskText,
            },
          ),
      ],
      chosen: preference.value,
    );
    if (chosen != null) preference.value = chosen.value;
  }

  static String _nameOf(Words words, PictureLoading loading) =>
      switch (loading) {
        PictureLoading.always => words.settingsPrivacyPicturesAlways,
        PictureLoading.ask => words.settingsPrivacyPicturesAsk,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final preference = ref.watch(preferencesProvider).webPictures;
    return FcSection(
      footer: words.settingsPrivacyPicturesNote,
      children: [
        FcRow(
          icon: FcIcon.photos,
          title: words.settingsPrivacyPictures,
          value: _nameOf(words, preference.watch(context)),
          onTap: () => _choose(context, preference),
        ),
      ],
    );
  }
}
