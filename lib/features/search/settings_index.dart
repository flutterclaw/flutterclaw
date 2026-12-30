import 'package:fc_design/fc_design.dart' show FcIcon;

import '../../app/navigation/spot.dart';
import '../../words/words.dart';
import 'matching.dart';

/// Companies without a license in mainland China, in the other words of pages:
/// a search does not show them there.
final RegExp _notNamedInChina = RegExp(
  'openai|anthropic|google|claude|chatgpt|gemini|grok|bedrock|谷歌',
  caseSensitive: false,
);

/// A page of the settings that can be found by its name, and by the words people
/// use who do not know its name.
final class SettingsEntry {
  const SettingsEntry(
    this.spot,
    this.icon,
    this.title,
    this.words, {
    this.within,
  });

  final Spot spot;
  final FcIcon icon;
  final String title;
  final List<String> words;

  /// The page above it, where the title alone does not say enough.
  final String? within;
}

final class SettingsHit {
  const SettingsHit(this.entry, {this.by});

  final SettingsEntry entry;

  /// The other word that was found. Null when the title says it already.
  final String? by;
}

/// All pages below the settings that do not belong to one thing alone.
List<SettingsEntry> settingsIndex(
  Words words, {
  required bool isAndroid,
  bool isInMainlandChina = false,
}) {
  SettingsEntry entry(
    Spot spot,
    FcIcon icon,
    String title,
    String others, {
    String? within,
  }) => SettingsEntry(spot, icon, title, [
    for (final word in others.split(_comma))
      if (word.trim().isNotEmpty &&
          !(isInMainlandChina && _notNamedInChina.hasMatch(word)))
        word.trim(),
  ], within: within);
  return [
    entry(
      const AccountsSpot(),
      FcIcon.key,
      words.settingsAccounts,
      words.searchWordsAccounts,
    ),
    entry(
      const AppearanceSpot(),
      FcIcon.appearance,
      words.settingsAppearance,
      words.searchWordsAppearance,
    ),
    entry(
      const NotificationsSpot(),
      FcIcon.notifications,
      words.settingsNotifications,
      words.searchWordsNotifications,
    ),
    entry(
      const MachinesSpot(),
      FcIcon.computer,
      words.settingsMachines,
      words.searchWordsMachines,
    ),
    entry(
      const ThisPhoneSpot(),
      FcIcon.phone,
      words.settingsThisPhone,
      words.searchWordsPhone,
    ),
    entry(
      const ConnectionsSpot(),
      FcIcon.lock,
      words.phoneWho,
      words.searchWordsConnections,
    ),
    entry(
      const LendingSpot(),
      FcIcon.approval,
      words.settingsLending,
      words.searchWordsLending,
    ),
    if (isAndroid)
      entry(
        const OtherAppsSpot(),
        FcIcon.screen,
        words.appsTitle,
        words.searchWordsApps,
        within: words.settingsLending,
      ),
    entry(
      const LendingHistorySpot(),
      FcIcon.history,
      words.lendingHistory,
      words.searchWordsLendingHistory,
      within: words.settingsLending,
    ),
    entry(
      const ChannelsSpot(),
      FcIcon.message,
      words.channelsTitle,
      words.searchWordsChannels,
    ),
    entry(
      const ServicesSpot(),
      FcIcon.apps,
      words.servicesTitle,
      words.searchWordsServices,
    ),
    entry(
      const EmailSpot(),
      FcIcon.mail,
      words.emailTitle,
      words.searchWordsEmail,
      within: words.appConnect,
    ),
    entry(
      const WebSearchSpot(),
      FcIcon.search,
      words.servicesSearch,
      words.searchWordsWebSearch,
      within: words.settingsThisPhone,
    ),
    entry(
      const LinuxSpot(),
      FcIcon.terminal,
      words.phoneLinux,
      words.searchWordsLinux,
      within: words.settingsThisPhone,
    ),
    entry(
      const VoiceSpot(),
      FcIcon.mic,
      words.settingsVoice,
      words.searchWordsVoice,
    ),
    entry(
      const UsageSpot(),
      FcIcon.usage,
      words.settingsUsage,
      words.searchWordsUsage,
    ),
    entry(
      const PrivacySpot(),
      FcIcon.privacy,
      words.settingsPrivacy,
      words.searchWordsPrivacy,
    ),
    entry(
      const StorageSpot(),
      FcIcon.storage,
      words.settingsStorage,
      words.searchWordsStorage,
    ),
    entry(
      const AdvancedSpot(),
      FcIcon.advanced,
      words.settingsAdvanced,
      words.searchWordsAdvanced,
    ),
    entry(
      const HelpSpot(),
      FcIcon.help,
      words.settingsHelp,
      words.searchWordsHelp,
    ),
    entry(
      const LogSpot(),
      FcIcon.report,
      words.settingsLogTitle,
      words.searchWordsLog,
    ),
    entry(
      const AboutSpot(),
      FcIcon.info,
      words.settingsAbout,
      words.searchWordsAbout,
    ),
  ];
}

final _comma = RegExp('[,،、，]');

/// Pages whose title says it come first.
List<SettingsHit> findSettings(List<SettingsEntry> index, SearchWords words) {
  final byTitle = <SettingsHit>[];
  final byWord = <SettingsHit>[];
  for (final entry in index) {
    if (words.isIn([entry.title])) {
      byTitle.add(SettingsHit(entry));
      continue;
    }
    // Several words may be in the title and in others: "delete storage".
    final by = entry.words.where((word) => words.isIn([word])).firstOrNull;
    if (by != null) {
      byWord.add(SettingsHit(entry, by: by));
    } else if (words.isIn([entry.title, ...entry.words])) {
      byWord.add(SettingsHit(entry));
    }
  }
  return [...byTitle, ...byWord];
}
