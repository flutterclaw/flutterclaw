import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';
import 'config_view.dart';
import 'settings_table.dart';

/// Changes settings for [agent] to what a client sent in [wanted], which has
/// the nested form of [configView]. [namesAgent] says whether the client asked
/// for this agent, in which case values that agents can have of their own are
/// written to it and not for everyone.
///
/// Values equal to the ones in force are not written, so a client may send back
/// all it was given. A setting the phone does not have refuses the whole write
/// with `invalid_params`, unless it is sent empty.
Future<void> writeConfig(
  ClawRuntime runtime,
  AgentProfile agent, {
  required bool namesAgent,
  JsonMap wanted = const {},
  List<List<String>> unset = const [],
}) async {
  final known = {for (final setting in settings) setting.key: setting};
  final draft = _Draft(runtime, agent, namesAgent: namesAgent);
  final changes = <(Setting, Object?)>[];

  void visit(JsonMap map, String prefix) {
    for (final MapEntry(:key, :value) in map.entries) {
      final path = prefix.isEmpty ? key : '$prefix.$key';
      final setting = known[path];
      if (setting != null) {
        final current = settingValue(runtime, agent, path);
        if (canonicalJson(value) != canonicalJson(current)) {
          changes.add((setting, value));
        }
      } else if (asJsonMap(value) case final nested?) {
        visit(nested, path);
      } else if (!_isEmpty(value)) {
        throw _refused(path, 'The phone has no setting "$path".');
      }
    }
  }

  visit(wanted, '');
  for (final (setting, value) in changes) {
    await draft.set(setting, value);
  }
  for (final path in unset) {
    final setting = known[path.join('.')];
    if (setting != null) draft.reset(setting);
  }
  await draft.save();
}

bool _isEmpty(Object? value) =>
    value == null || value == '' || (value is List<Object?> && value.isEmpty);

RuntimeRefusal _refused(String key, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: key,
  fields: [key],
  detail: detail,
);

/// The changes of one write, checked before any of them is made.
final class _Draft {
  _Draft(this.runtime, this.agent, {required this.namesAgent});

  final ClawRuntime runtime;
  final AgentProfile agent;
  final bool namesAgent;

  final JsonMap patch = {};
  AgentProfile? changedAgent;
  ModelRef? newDefault;

  AgentProfile get _agent => changedAgent ?? agent;

  /// Whether a value of [setting] belongs to the agent and not to everyone.
  bool _isOwn(Setting setting) {
    if (namesAgent && !agent.isDefault) return true;
    return switch (setting.key) {
      'model' => agent.model != null,
      'fallback_providers' => agent.fallbacks != null,
      'agent.max_turns' =>
        agent.maxTurns != runtime.config.value('agent.max_turns'),
      'approvals.mode' =>
        agent.approvalMode.name != runtime.config.value('approvals.mode'),
      _ => false,
    };
  }

  Future<void> set(Setting setting, Object? value) async {
    final key = setting.key;
    switch (key) {
      case 'model':
        final ref = await _model(value);
        if (_isOwn(setting)) {
          changedAgent = _agent.copyWith(model: ref);
        } else {
          newDefault = ref;
        }
      case 'model_context_length':
        throw _refused(key, 'The context window cannot be overridden here.');
      case 'fallback_providers':
        final refs = _fallbacks(value);
        if (_isOwn(setting)) {
          changedAgent = _agent.copyWith(fallbacks: refs);
        } else {
          putSetting(
            patch,
            ['model', 'fallbacks'],
            [for (final ref in refs) '$ref'],
          );
        }
      case 'agent.max_turns' when _isOwn(setting):
        final turns = _whole(key, value);
        if (turns < 1 || turns > 500) {
          throw _refused(key, 'The turn limit must be from 1 to 500.');
        }
        changedAgent = _agent.copyWith(maxTurns: turns);
      case 'approvals.mode' when _isOwn(setting):
        final mode = ApprovalMode.values.asNameMap()[value];
        if (mode == null) {
          throw _refused(key, '$key must be manual, smart or off.');
        }
        changedAgent = _agent.copyWith(approvalMode: mode);
      default:
        putSetting(patch, setting.path, _stored(setting, value));
    }
  }

  /// Takes a value back to its default.
  void reset(Setting setting) {
    if (setting.key == 'fallback_providers') {
      if (_isOwn(setting)) {
        changedAgent = _agent.copyWith(fallbacks: null);
      } else {
        putSetting(patch, ['model', 'fallbacks'], null);
      }
    } else if (setting.key == 'model' ||
        setting.key == 'model_context_length') {
      throw _refused(setting.key, '${setting.key} cannot be removed.');
    } else {
      putSetting(patch, setting.path, null);
    }
  }

  Future<void> save() async {
    // The runtime checks the patch before it writes, so it goes first.
    if (patch.isNotEmpty) await runtime.config.patch(patch);
    if (newDefault case final ref?) await runtime.models.setDefault(ref);
    if (changedAgent case final changed?) await runtime.agents.save(changed);
  }

  Object _stored(Setting setting, Object? value) {
    final key = setting.key;
    switch (setting.type) {
      case SettingType.boolean:
        if (value is bool) return value;
        throw _refused(key, '$key must be true or false.');
      case SettingType.number:
        if (value is int) return value;
        if (value is double && value.isFinite) {
          return value == value.roundToDouble() ? value.round() : value;
        }
        throw _refused(key, '$key must be a number.');
      case SettingType.string:
        if (value is! String) throw _refused(key, '$key must be text.');
        return key == 'web.search_backend' && value.isEmpty ? 'auto' : value;
      case SettingType.select:
        if (value is String && setting.options.contains(value)) return value;
        throw _refused(
          key,
          '$key must be one of: ${setting.options.join(', ')}.',
        );
      case SettingType.list:
        if (value is List<Object?> && value.every((item) => item is String)) {
          return value;
        }
        throw _refused(key, '$key must be a list of texts.');
    }
  }

  int _whole(String key, Object? value) => switch (value) {
    final int whole => whole,
    final double number
        when number.isFinite && number == number.roundToDouble() =>
      number.round(),
    _ => throw _refused(key, '$key must be a whole number.'),
  };

  /// The model a client means by a name. The provider in use comes first, so
  /// that a model id with a slash is not taken for another provider's.
  Future<ModelRef> _model(Object? value) async {
    if (value is! String || value.trim().isEmpty) {
      throw _refused('model', 'model must be the name of a model.');
    }
    final name = value.trim();
    final current = runtime.models.modelOf(agent);
    if (current != null && await _offers(current.provider, name)) {
      return ModelRef(current.provider, name);
    }
    return modelNamed(runtime, name, near: current) ??
        (throw _refused('model', 'No provider is set up for this model.'));
  }

  Future<bool> _offers(String provider, String model) async {
    try {
      final models = await runtime.models.modelsOf(provider);
      return models.any((info) => info.ref.model == model);
    } on LlmException {
      return false;
    }
  }

  List<ModelRef> _fallbacks(Object? value) {
    const key = 'fallback_providers';
    final configured = {
      for (final provider in runtime.models.providers)
        if (provider.isConfigured) provider.id,
    };
    if (value is! List<Object?>) throw _refused(key, '$key must be a list.');
    return [
      for (final item in value)
        switch (asJsonMap(item)) {
          {'provider': final String provider, 'model': final String model}
              when configured.contains(provider) && model.isNotEmpty =>
            ModelRef(provider, model),
          _ => throw _refused(
            key,
            runtime.say(
              'Each entry of {name} needs a model and an AI provider that is set up.',
              {'name': key},
            ),
          ),
        },
    ];
  }
}
