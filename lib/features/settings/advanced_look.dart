import '../../app/navigation/spot.dart';
import '../../app/services/app_services.dart' show AppFacts;
import '../../local/this_phone.dart' show AgentProfile, SearchService;
import '../../words/words.dart';
import '../server/reliability.dart';
import '../services/web_search_words.dart';
import 'advanced_fields.dart';

/// One value of a setting that has only a few.
typedef SettingOption = ({String value, String title, String? subtitle});

/// Where a setting with words of its own is listed.
enum SettingPlace { agents, phone }

/// What a setting is called and what it does: in the language of the user for
/// what people may want to change, and in the English of the schema for the
/// rest.
final class SettingLook {
  const SettingLook({
    required this.title,
    required this.description,
    this.place,
    this.options = const [],
    this.example,
    this.unit,
    this.page,
  });

  /// [agents] are those of this phone.
  factory SettingLook.of(
    SettingField field,
    Words words, {
    required List<AgentProfile> agents,
    required AppFacts facts,
  }) => switch (field.path) {
    'agent.default' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetAgent,
      description: words.settingsSetAgentText,
      options: [
        for (final agent in agents)
          (value: agent.id, title: agent.name, subtitle: null),
      ],
    ),
    'approvals.mode' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetAsk,
      description: words.settingsSetAskText,
      options: [
        (
          value: 'manual',
          title: words.agentsAskAlways,
          subtitle: words.agentsAskAlwaysMore,
        ),
        (
          value: 'smart',
          title: words.agentsAskSmart,
          subtitle: words.agentsAskSmartMore,
        ),
        (
          value: 'off',
          title: words.agentsAskNever,
          subtitle: words.agentsAskNeverMore,
        ),
      ],
    ),
    'approvals.timeout' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetAskTime,
      description: words.settingsSetAskTimeText,
      unit: words.settingsAdvancedSeconds,
    ),
    'memory.memory_enabled' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetNotes,
      description: words.settingsSetNotesText,
    ),
    'memory.user_profile_enabled' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetProfile,
      description: words.settingsSetProfileText,
    ),
    'compression.enabled' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetShorten,
      description: words.settingsSetShortenText,
    ),
    'compression.save_memory' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetRemember,
      description: words.settingsSetRememberText,
    ),
    'auxiliary.model' => SettingLook(
      place: SettingPlace.agents,
      title: words.settingsSetHelper,
      description: words.settingsSetHelperText,
      example: 'openai/gpt-5-mini',
    ),
    'cron.enabled' => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetRoutines,
      description: words.settingsSetRoutinesText,
    ),
    'energy.mode' => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetReach,
      description: words.settingsSetReachText,
      options: [
        (
          value: 'auto',
          title: words.settingsSystemDefault,
          subtitle: words.settingsSetReachAuto,
        ),
        (value: 'open', title: words.settingsSetReachOpen, subtitle: null),
        (
          value: 'charging',
          title: words.settingsSetReachCharging,
          subtitle: null,
        ),
        (
          value: 'always',
          title: words.settingsSetReachAlways,
          subtitle: words.settingsSetReachAlwaysMore,
        ),
      ],
    ),
    'energy.cheaper_model' => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetCheaper,
      description: words.settingsSetCheaperText,
    ),
    Reliability.path => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetReliability,
      description: words.settingsSetReliabilityText,
      options: Reliability.choices(words, facts),
    ),
    // Both belong to a page that also has the keys of the services.
    'web.search_backend' => SettingLook(
      place: SettingPlace.phone,
      title: words.servicesSearch,
      description: words.settingsSetSearchText,
      page: const WebSearchSpot(),
      options: [
        for (final service in SearchService.values)
          (
            value: service.id,
            title: words.searchService(service),
            subtitle: null,
          ),
      ],
    ),
    'web.searxng_url' => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetSearxng,
      description: words.settingsSetSearxngText,
      page: const WebSearchSpot(),
    ),
    'web.local_hosts' => SettingLook(
      place: SettingPlace.phone,
      title: words.settingsSetHome,
      description: words.settingsSetHomeText,
      example: 'nas.local',
    ),
    _ => SettingLook(
      title: field.title,
      description: field.description,
      // The page knows which accounts can do it.
      page: switch (field.path) {
        'stt.provider' || 'image_gen.provider' => const AccountsSpot(),
        _ => null,
      },
      options: [
        for (final option in field.options)
          (value: option, title: option, subtitle: null),
      ],
    ),
  };

  final String title;
  final String description;

  /// Null for a setting under its name in the schema.
  final SettingPlace? place;

  /// The values to choose from. Empty when anything can be entered.
  final List<SettingOption> options;

  /// What a value looks like.
  final String? example;

  /// A number with what it counts.
  final String Function(int count)? unit;

  /// Where it is changed, in place of the sheet for one value.
  final Spot? page;

  /// [value] as a row shows it.
  String valueText(Words words, Object? value) => switch (value) {
    null => words.settingsAdvancedNotSet,
    final bool on => on ? words.settingsOn : words.settingsOff,
    final List<Object?> items when items.isEmpty =>
      words.settingsAdvancedEmptyList,
    final List<Object?> items => items.join(', '),
    final Map<Object?, Object?> map when map.isEmpty =>
      words.settingsAdvancedEmptyList,
    final Map<Object?, Object?> map => words.settingsAdvancedEntries(
      map.length,
    ),
    final int count when unit != null => unit!(count),
    final other =>
      options.where((option) => option.value == other).firstOrNull?.title ??
          '$other',
  };
}
