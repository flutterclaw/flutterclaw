import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'choice_sheet.dart';
import 'language_names.dart';
import 'theme_picker.dart';

/// Colors, light and dark, language, motion.
class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  Future<void> _chooseLanguage(BuildContext context, WidgetRef ref) async {
    final words = context.words;
    final preference = ref.read(preferencesProvider).language;
    final picked = await showChoiceSheet<Locale?>(
      context,
      title: words.settingsLookLanguage,
      chosen: preference.value,
      choices: [
        (value: null, title: words.settingsVoiceSameAsPhone, subtitle: null),
        for (final locale in Words.supportedLocales)
          (
            value: locale,
            title: languageName(locale.toLanguageTag()),
            subtitle: null,
          ),
      ],
    );
    if (picked != null) preference.value = picked.value;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final preferences = ref.watch(preferencesProvider);
    final isApple = context.fc.isApple;
    final language = preferences.language.watch(context);
    return FcPage(
      title: words.settingsAppearance,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsLookTheme,
            footer: words.settingsLookTextSize,
            children: [
              ...themeRows(
                context,
                value: preferences.appearance.watch(context),
                onChanged: (value) {
                  FcHaptics.selection();
                  preferences.appearance.value = value;
                },
              ),
              if (!isApple)
                FcSwitchRow(
                  icon: FcIcon.appearance,
                  title: words.settingsLookWallpaper,
                  value: preferences.wallpaperColors.watch(context),
                  onChanged: (value) =>
                      preferences.wallpaperColors.value = value,
                ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsLookChats,
            footer: words.settingsLookThoughtsNote,
            children: [
              FcSwitchRow(
                title: isApple
                    ? words.settingsLookReturnApple
                    : words.settingsLookReturnAndroid,
                value: preferences.returnSends.watch(context),
                onChanged: (value) => preferences.returnSends.value = value,
              ),
              FcSwitchRow(
                title: isApple
                    ? words.settingsLookHapticsApple
                    : words.settingsLookHapticsAndroid,
                value: preferences.haptics.watch(context),
                onChanged: (value) => preferences.haptics.value = value,
              ),
              FcSwitchRow(
                title: words.settingsLookThoughts,
                value: preferences.showThoughts.watch(context),
                onChanged: (value) => preferences.showThoughts.value = value,
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcRow(
                icon: FcIcon.language,
                title: words.settingsLookLanguage,
                value: language == null
                    ? words.settingsVoiceSameAsPhone
                    : languageName(language.toLanguageTag()),
                onTap: () => _chooseLanguage(context, ref),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
