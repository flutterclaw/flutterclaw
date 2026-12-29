import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:meta/meta.dart';

/// What a setting holds, in the words of the form builder of Hermes.
enum SettingType { string, number, boolean, select, list }

/// A setting of Hermes that means the same on the phone. All others are left
/// out of the answers and refused when a client writes them.
@immutable
final class Setting {
  const Setting(
    this.key,
    this.type, {
    this.options = const [],
    this.isPerAgent = false,
  });

  /// Dotted, the way Hermes names it in `config.yaml`.
  final String key;
  final SettingType type;

  /// The values of a [SettingType.select].
  final List<String> options;

  /// Whether an agent can have a value of its own.
  final bool isPerAgent;

  List<String> get path => key.split('.');

  String get category => path.length == 1 ? 'general' : path.first;
}

const List<Setting> settings = [
  Setting('model', SettingType.string, isPerAgent: true),
  Setting('model_context_length', SettingType.number),
  Setting('fallback_providers', SettingType.list, isPerAgent: true),
  Setting('agent.max_turns', SettingType.number, isPerAgent: true),
  Setting(
    'approvals.mode',
    SettingType.select,
    options: ['manual', 'smart', 'off'],
    isPerAgent: true,
  ),
  Setting('approvals.timeout', SettingType.number),
  Setting('approvals.deny', SettingType.list),
  Setting('compression.enabled', SettingType.boolean),
  Setting('compression.threshold', SettingType.number),
  Setting('memory.memory_enabled', SettingType.boolean),
  Setting('memory.user_profile_enabled', SettingType.boolean),
  Setting('memory.memory_char_limit', SettingType.number),
  Setting('memory.user_char_limit', SettingType.number),
  Setting('delegation.max_concurrent_children', SettingType.number),
  Setting('delegation.max_depth', SettingType.number),
  Setting('web.search_backend', SettingType.string),
];

/// What the setting [key] is for, as a client shows it.
String describedSetting(String key, Phrases say) => switch (key) {
  'model' => say('Default model'),
  'model_context_length' => say(
    'How many tokens the model can read at the same time. 0 means what its '
    'AI provider says',
  ),
  'fallback_providers' => say('Models tried when the default model fails'),
  'agent.max_turns' => say('Steps an agent may take for one answer'),
  'approvals.mode' => say('Who gives permission for risky actions'),
  'approvals.timeout' => say(
    'Seconds until a question without an answer counts as a no',
  ),
  'approvals.deny' => say('Commands that never run'),
  'compression.enabled' => say('Summarize long chats'),
  'compression.threshold' => say(
    'How full the model may get before the chat is summarized. 0.5 is half',
  ),
  'memory.memory_enabled' => say('Notes of the agent'),
  'memory.user_profile_enabled' => say('Notes about you'),
  'memory.memory_char_limit' => say('Size of the notes of the agent'),
  'memory.user_char_limit' => say('Size of the notes about you'),
  'delegation.max_concurrent_children' => say(
    'Helpers that work at the same time',
  ),
  'delegation.max_depth' => say(
    'How many levels of helpers there can be. With 1, helpers start no others',
  ),
  'web.search_backend' => say('Search service, empty to choose by itself'),
  _ => '',
};
