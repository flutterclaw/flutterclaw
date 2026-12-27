import 'package:fc_runtime/fc_runtime.dart';

/// Settings that only say how a client draws itself. The phone keeps them for
/// each agent, so that they are the same on every client.
final class ClientPreferences {
  const ClientPreferences(this._runtime, this._agentId);

  final ClawRuntime _runtime;
  final String _agentId;

  static const Set<String> themes = {'auto', 'light', 'dark'};
  static const Set<String> indicators = {
    'ascii',
    'emoji',
    'kaomoji',
    'unicode',
  };
  static const Set<String> detailModes = {'hidden', 'collapsed', 'expanded'};
  static const Set<String> detailSections = {
    'thinking',
    'tools',
    'subagents',
    'activity',
  };
  static const Set<String> toggles = {
    'display.message_reactions',
    'display.in_app_tips',
    'display.in_app_tours',
  };

  String _key(String name) => 'hermes.ui.$_agentId.$name';

  String? read(String name) => _runtime.storage.read(_key(name));

  void write(String name, String? value) =>
      _runtime.storage.write(_key(name), value);

  /// The `display` section of the configuration, as far as it was ever set.
  Map<String, Object?> get display {
    final section = <String, Object?>{};
    final sections = <String, Object?>{};
    final prefix = _key('');
    for (final MapEntry(:key, :value)
        in _runtime.storage.readAll(prefix).entries) {
      final name = key.substring(prefix.length);
      if (name.startsWith('details_mode.')) {
        sections[name.substring('details_mode.'.length)] = value;
      } else if (toggles.contains(name)) {
        section[name.substring('display.'.length)] = value == 'true';
      } else {
        section[switch (name) {
              'theme' => 'tui_theme',
              'indicator' => 'tui_status_indicator',
              _ => name,
            }] =
            value;
      }
    }
    if (sections.isNotEmpty) section['sections'] = sections;
    return section;
  }
}
