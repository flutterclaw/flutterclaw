import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:path/path.dart' as p;

import '../api/agent.dart' show fallbacksInFile, noFallbacks;
import '../services/shared/atomic_file.dart';
import '../store/codec.dart';
import 'agent_import.dart';
import 'home_builder.dart';
import 'leftover_import.dart';
import 'legacy_config.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_of_accounts.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The models of version 1 that stand in for others, those whose name or account
/// 2.0.0 got wrong, and what it did not know of an agent or had read wrong.
final class RestOfAgents {
  RestOfAgents(this._trial, this._home, this._plan, this._readSecret);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Reads the keychain of this version.
  final Future<String?> Function(String name) _readSecret;
  late final RestOfAccounts _accounts = RestOfAccounts(
    _trial,
    _home,
    _plan,
    _readSecret,
  );

  /// Whether the default model is the one of version 1, at the latest with this
  /// plan. Otherwise the user has chosen another one.
  bool _isDefaultAsBefore = false;

  Future<void> run() async {
    await _accounts.run();
    final name = HomeBuilder.defaultOf(_trial.config);
    final shared = name == null ? null : _trial.providers.refOf(name);
    if (name != null && shared != null) _defaultModel(name, shared);
    for (final agent in _trial.agents) {
      if (_home.settingsOf(agent) case final there?) {
        _agent(agent, there, shared: shared);
        _actionCenter(agent);
      }
    }
    _chats();
  }

  /// What 2.0.0 wrote for the model called [name].
  String? _before(String name) =>
      _trial.providers.former.refOf(name)?.toString();

  bool _isThere(ModelRef ref) =>
      _accounts.added.contains(ref.provider) || _home.hasProvider(ref.provider);

  void _defaultModel(String name, ModelRef model) {
    final there = _home.valueAt(['model', 'default']);
    if (there != '$model') {
      if (there != _before(name) || !_isThere(model)) return;
      _plan
        ..changeConfig(['model', 'default'], was: there, now: '$model')
        ..settle(MigrationNoticeKind.modelUnknown, 'agent', null);
    }
    _isDefaultAsBefore = true;
    final others = _othersThan(model);
    if (others != null && _home.valueAt(['model', 'fallbacks']) == null) {
      _plan.changeConfig(['model', 'fallbacks'], now: others);
    }
  }

  /// The other models of version 1, as far as their accounts are still there.
  List<String>? _othersThan(ModelRef model) {
    final others = [
      for (final other
          in _trial.providers.othersThan(model) ?? const <ModelRef>[])
        if (_accounts.added.contains(other.provider) || _home.canUse(other))
          '$other',
    ];
    return others.isEmpty ? null : others;
  }

  void _agent(PlannedAgent agent, JsonMap there, {required ModelRef? shared}) {
    final file = LivedHome.agentFile(agent.id);
    void change(String key, Object? now) =>
        _plan.change(file, [key], was: there[key], now: now);

    final before = AgentImport.lookIn200(agent.legacy, _trial.files);
    if (there['name'] == before.name && before.name != agent.name) {
      change('name', agent.name);
    }
    if (there['emoji'] == before.emoji && before.emoji != agent.emoji) {
      change('emoji', agent.emoji);
    }
    final LegacyAgent(
      :model,
      :temperature,
      :maxOutputTokens,
      :turns,
      :maxTurns,
    ) = agent.legacy;
    final wanted = model == null ? null : _trial.providers.refOf(model);
    if (model != null && wanted != null) {
      final isWrong =
          there['model'] != '$wanted' &&
          there['model'] == _before(model) &&
          _isThere(wanted);
      if (isWrong || there['model'] == '$wanted') {
        // Without one of its own it follows the default. 2.0.0 had written that
        // into every agent.
        final own = wanted == shared && _isDefaultAsBefore ? null : '$wanted';
        if (there['model'] != own) change('model', own);
        final isOpen =
            there['fallbacks'] != noFallbacks &&
            fallbacksInFile(there['fallbacks']) == null;
        final others = wanted == shared ? null : _othersThan(wanted);
        if (isOpen && others != null) change('fallbacks', others);
      }
      if (isWrong) {
        _plan.settle(MigrationNoticeKind.modelUnknown, 'agent', agent.id);
      }
    }
    if (temperature != null && there['temperature'] == null) {
      change('temperature', temperature);
    }
    if (maxOutputTokens != null && there['max_output_tokens'] == null) {
      change('max_output_tokens', maxOutputTokens);
    }
    // 2.0.0 forgot that version 1 began again when these were used up.
    if (turns != null && maxTurns != turns && there['max_turns'] == turns) {
      change('max_turns', maxTurns);
    }
    if (!_plan.changes(file)) return;
    change('revision', (there.integer('revision') ?? 1) + 1);
  }

  /// Conversations can have a model of their own. 2.0.0 said nothing about those
  /// whose model it did not know.
  void _chats() {
    String? nowOf(String name) => switch (_trial.providers.refOf(name)) {
      final ref? when _isThere(ref) => '$ref',
      _ => null,
    };
    // A name that no server knew can also be in conversations that began since.
    // With an account that the user had picked, 2.0.0 may have been right.
    final wrong = {
      for (final LegacyModel(:name, :picked) in _trial.config.models)
        if (picked == null) ?_before(name): ?nowOf(name),
    };
    for (final row in _home.db.select('SELECT id, model FROM sessions')) {
      final id = row.str('id');
      final there = row.strOrNull('model');
      final name = _trial.modelsOfChats[id];
      final model = name != null && there == _before(name)
          ? nowOf(name)
          : wrong[there];
      if (model != null && model != there) {
        _plan.chats.add((id: id, columns: {'model': model}));
      }
    }
  }

  /// What was put aside for the user, which 2.0.0 left out.
  void _actionCenter(PlannedAgent agent) {
    final workspace = p.join('agents', agent.id, 'workspace');
    for (final notice in _trial.journal.notices) {
      if (notice.kind != MigrationNoticeKind.actionCenterKept ||
          notice.values['agent'] != agent.id) {
        continue;
      }
      final text = readRegularText(
        p.join(_trial.home.path, workspace, '${notice.values['file']}'),
      );
      final name = LeftoverImport.names
          .where((name) => _home.isFree(p.join(workspace, name)))
          .firstOrNull;
      if (text == null || name == null) continue;
      _plan
        ..documents[p.join(workspace, name)] = text
        ..notices.add(
          MigrationNotice(notice.kind, {...notice.values, 'file': name}),
        );
    }
  }
}
