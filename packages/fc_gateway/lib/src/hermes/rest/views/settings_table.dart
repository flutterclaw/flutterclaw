import 'package:meta/meta.dart';

/// What a setting holds, in the words of the form builder of Hermes.
enum SettingType { string, number, boolean, select, list }

/// A setting of Hermes that means the same on the phone. All others are left
/// out of the answers and refused when a client writes them.
@immutable
final class Setting {
  const Setting(
    this.key,
    this.type,
    this.description, {
    this.options = const [],
    this.isPerAgent = false,
  });

  /// Dotted, the way Hermes names it in `config.yaml`.
  final String key;
  final SettingType type;
  final String description;

  /// The values of a [SettingType.select].
  final List<String> options;

  /// Whether an agent can have a value of its own.
  final bool isPerAgent;

  List<String> get path => key.split('.');

  String get category => path.length == 1 ? 'general' : path.first;
}

const List<Setting> settings = [
  Setting('model', SettingType.string, 'Default model', isPerAgent: true),
  Setting(
    'model_context_length',
    SettingType.number,
    'Context window override, 0 for the model\'s own',
  ),
  Setting(
    'fallback_providers',
    SettingType.list,
    'Models tried when the default model fails',
    isPerAgent: true,
  ),
  Setting(
    'agent.max_turns',
    SettingType.number,
    'Model calls allowed in one turn',
    isPerAgent: true,
  ),
  Setting(
    'approvals.mode',
    SettingType.select,
    'Who approves dangerous actions',
    options: ['manual', 'smart', 'off'],
    isPerAgent: true,
  ),
  Setting(
    'approvals.timeout',
    SettingType.number,
    'Seconds until an unanswered request is denied',
  ),
  Setting('approvals.deny', SettingType.list, 'Commands that never run'),
  Setting(
    'compression.enabled',
    SettingType.boolean,
    'Summarize long conversations',
  ),
  Setting(
    'compression.threshold',
    SettingType.number,
    'Share of the context window at which to summarize',
  ),
  Setting('memory.memory_enabled', SettingType.boolean, 'Notes of the agent'),
  Setting(
    'memory.user_profile_enabled',
    SettingType.boolean,
    'Notes about you',
  ),
  Setting(
    'memory.memory_char_limit',
    SettingType.number,
    'Size of the notes of the agent',
  ),
  Setting(
    'memory.user_char_limit',
    SettingType.number,
    'Size of the notes about you',
  ),
  Setting(
    'delegation.max_concurrent_children',
    SettingType.number,
    'Subagents that run at the same time',
  ),
  Setting(
    'web.search_backend',
    SettingType.string,
    'Search service, empty to choose by itself',
  ),
];
