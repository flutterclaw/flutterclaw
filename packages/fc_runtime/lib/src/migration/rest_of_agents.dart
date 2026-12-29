import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;
import 'package:path/path.dart' as p;

import '../api/agent.dart' show fallbacksInFile, noFallbacks;
import '../services/shared/atomic_file.dart';
import 'agent_import.dart';
import 'home_builder.dart';
import 'leftover_import.dart';
import 'legacy_config.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'provider_import.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The models of version 1 that stand in for others, the accounts whose company
/// 2.0.0 did not know, and what it did not know of an agent.
final class RestOfAgents {
  RestOfAgents(this._trial, this._home, this._plan);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Accounts that come with this plan.
  final Set<String> _new = {};

  /// Whether the default model is the one of version 1, at the latest with this
  /// plan. Otherwise the user has chosen another one.
  bool _isDefaultAsBefore = false;

  void run() {
    ProviderImport.leftBehind.forEach(_account);
    final name = HomeBuilder.defaultOf(_trial.config);
    final shared = name == null ? null : _trial.providers.refOf(name);
    if (name != null && shared != null) _defaultModel(name, shared);
    for (final agent in _trial.agents) {
      if (_home.settingsOf(agent) case final there?) {
        _agent(agent, there, shared: shared);
        _actionCenter(agent);
      }
    }
  }

  /// 2.0.0 wrote these accounts down without their address and without their key.
  /// When that is not there any more, the user has decided about it.
  void _account(String company) {
    final address = ProviderImport.usualAddressOf(company);
    final found = _trial.providers.settings.entries
        .where((entry) => asJsonMap(entry.value)?['base_url'] == address)
        .firstOrNull;
    if (found == null) return;
    final all = asJsonMap(_home.valueAt(['providers'])) ?? const {};
    final empty = [
      for (final MapEntry(:key, :value) in all.entries)
        if (RegExp('^$company(?:-\\d+)?\$').hasMatch(key))
          if (asJsonMap(value) case final entry?
              when entry['enabled'] == false && entry['base_url'] == null)
            key,
    ];
    final isBack = all.entries.any(
      (entry) =>
          entry.key == found.key ||
          asJsonMap(entry.value)?['base_url'] == address,
    );
    if (empty.isEmpty || isBack) return;
    for (final id in empty) {
      _plan
        ..changeConfig(['providers', id], was: all[id], now: null)
        ..settle(MigrationNoticeKind.providerOff, 'name', id);
    }
    _plan.changeConfig(['providers', found.key], now: found.value);
    _new.add(found.key);
    final secret = 'provider.${found.key}';
    if (_trial.secrets.collected[secret] case final keys?) {
      final hints = 'credentials.${found.key}';
      _plan
        ..secrets[secret] = keys
        ..meta[hints] = _trial.home.meta.read(hints)
        ..addedProviders += 1;
    }
    _plan.notices.addAll(
      _trial.journal.notices.where(
        (notice) =>
            notice.kind == MigrationNoticeKind.secretMissing &&
            notice.values['kind'] == 'provider' &&
            notice.values['name'] == found.key,
      ),
    );
  }

  /// What 2.0.0 wrote for the model called [name], which is [ref] now.
  String? _before(String name, ModelRef ref) => _new.contains(ref.provider)
      ? null
      : _trial.providers.refIn200(name)?.toString();

  bool _isThere(ModelRef ref) =>
      _new.contains(ref.provider) || _home.hasProvider(ref.provider);

  void _defaultModel(String name, ModelRef model) {
    final there = _home.valueAt(['model', 'default']);
    if (there != '$model') {
      if (there != _before(name, model) || !_isThere(model)) return;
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
        if (_new.contains(other.provider) || _home.canUse(other)) '$other',
    ];
    return others.isEmpty ? null : others;
  }

  void _agent(PlannedAgent agent, JsonMap there, {required ModelRef? shared}) {
    final file = LivedHome.agentFile(agent.id);
    void change(String key, Object? now) =>
        _plan.change(file, [key], was: there[key], now: now);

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
          there['model'] == _before(model, wanted) &&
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
