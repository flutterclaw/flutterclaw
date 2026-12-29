import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'settings_table.dart';

/// The settings in force for [agent], nested the way Hermes writes them.
JsonMap configView(ClawRuntime runtime, AgentProfile agent) {
  final view = <String, Object?>{};
  for (final setting in settings) {
    putSetting(view, setting.path, settingValue(runtime, agent, setting.key));
  }
  return view;
}

/// The settings a new installation starts with, in the same form.
JsonMap configDefaultsView(ClawRuntime runtime) {
  final view = <String, Object?>{};
  for (final setting in settings) {
    final value = switch (setting.key) {
      'model' => '',
      'model_context_length' => 0,
      'fallback_providers' => <Object?>[],
      _ => _shown(setting.key, _valueAt(runtime.config.defaults, setting.path)),
    };
    putSetting(view, setting.path, value);
  }
  return view;
}

/// The value of one setting of [settings] for [agent].
Object? settingValue(ClawRuntime runtime, AgentProfile agent, String key) {
  switch (key) {
    case 'model':
      return runtime.models.modelOf(agent)?.model ?? '';
    case 'model_context_length':
      return 0;
    case 'fallback_providers':
      // Also those that take over while the user has chosen none, so that a
      // client which clears the list says something.
      final model = runtime.models.modelOf(agent);
      return [
        if (model != null)
          for (final ref in runtime.models.standInsOf(agent, model))
            _fallback(ref),
      ];
    case 'agent.max_turns':
      return agent.maxTurns;
    case 'approvals.mode':
      return agent.approvalMode.name;
    default:
      return _shown(key, runtime.config.value(key));
  }
}

JsonMap _fallback(ModelRef ref) => {
  'provider': ref.provider,
  'model': ref.model,
};

/// Hermes leaves the search backend empty where the phone writes `auto`.
Object? _shown(String key, Object? value) =>
    key == 'web.search_backend' && (value == 'auto' || value == null)
    ? ''
    : value;

Object? _valueAt(JsonMap map, List<String> path) {
  Object? node = map;
  for (final part in path) {
    node = asJsonMap(node)?[part];
  }
  return node;
}

/// Writes [value] at [path], creating the objects on the way.
void putSetting(JsonMap map, List<String> path, Object? value) {
  var node = map;
  for (final part in path.take(path.length - 1)) {
    node = node.putIfAbsent(part, () => <String, Object?>{})! as JsonMap;
  }
  node[path.last] = value;
}

/// The form Hermes clients build their settings page from.
JsonMap configSchemaView(Phrases say) => {
  'fields': {
    for (final setting in settings)
      setting.key: {
        'type': setting.type.name,
        'description': describedSetting(setting.key, say),
        'category': setting.category,
        if (setting.options.isNotEmpty) 'options': setting.options,
      },
  },
  'category_order': [
    ...{for (final setting in settings) setting.category},
  ],
};

/// What is wrong with the configuration, for the banner of Desktop.
JsonMap configIssues(ClawRuntime runtime) => {
  'issues': [
    if (runtime.models.defaultModel == null)
      {
        'severity': 'error',
        'message': runtime.say('No model is set up.'),
        'hint': runtime.say(
          'Connect an AI account in FlutterClaw on the phone.',
        ),
      },
    for (final provider in runtime.models.providers)
      if (provider.isConfigured)
        if (provider.problem case final problem?)
          {
            'severity': 'warning',
            'message': runtime.say('{name}: {text}', {
              'name': provider.name,
              'text': modelTrouble(problem, runtime.say),
            }),
            'hint': runtime.say(
              'Check the account in FlutterClaw on the phone.',
            ),
          },
  ],
};
