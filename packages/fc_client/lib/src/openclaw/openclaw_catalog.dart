import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/agents.dart';
import '../api/live.dart';
import '../api/models.dart';
import 'openclaw_core.dart';

final _log = Logger('client.openclaw.catalog');

/// The agents of a gateway.
final class OpenClawAgents implements AgentBook {
  OpenClawAgents(this._core) : _all = LiveValue(_remembered(_core)) {
    _core.onGateway(_bind);
  }

  final OpenClawCore _core;
  final LiveValue<List<AgentSummary>> _all;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// Thinking levels of each agent, for models that list none.
  final Map<String, List<String>> efforts = {};

  @override
  Live<List<AgentSummary>> get all => _all;

  AgentSummary? get main => _all.value.where((a) => a.isDefault).firstOrNull;

  void _bind(OpenClawOperator? gateway) {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    if (gateway == null) return;
    _subscriptions.addAll([
      gateway.connection.statusChanges.listen((status) {
        if (status is ConnectionReady) unawaited(refresh());
      }),
      gateway.catalog.changes.listen((_) => unawaited(refresh())),
    ]);
    if (_core.isReady) unawaited(refresh());
  }

  @override
  Future<void> refresh() async {
    final gateway = _core.gateway;
    if (gateway == null || !_core.isReady) return;
    try {
      final list = await gateway.catalog.agents();
      if (_core.isClosed) return;
      efforts
        ..clear()
        ..addAll({
          for (final agent in list.agents)
            agent.id: [for (final level in agent.thinkingLevels) level.id],
        });
      final agents =
          [
            for (final agent in list.agents)
              AgentSummary(
                machineId: _core.id,
                id: agent.id,
                name: agent.displayName,
                emoji: agent.emoji,
                model: agent.primaryModel,
                isDefault: agent.id == list.defaultId,
              ),
          ]..sort(
            (a, b) => a.isDefault == b.isDefault ? 0 : (a.isDefault ? -1 : 1),
          );
      if (const ListEquality<AgentSummary>().equals(agents, _all.value)) return;
      _all.value = List.unmodifiable(agents);
      _core.context.memory.setFact(_core.id, 'agents', {
        'agents': [
          for (final a in agents)
            withoutNulls({
              'id': a.id,
              'name': a.name,
              'emoji': a.emoji,
              'model': a.model,
              'isDefault': a.isDefault,
            }),
        ],
      });
    } on OpenClawException catch (error) {
      _log.warning('Loading agents failed: ${error.runtimeType}');
    }
  }

  static List<AgentSummary> _remembered(OpenClawCore core) => [
    for (final json
        in core.context.memory.fact(core.id, 'agents')?.objects('agents') ??
            const <JsonMap>[])
      if (json.text('id') case final id?)
        AgentSummary(
          machineId: core.id,
          id: id,
          name: json.text('name') ?? id,
          emoji: json.text('emoji'),
          model: json.text('model'),
          isDefault: json.flag('isDefault'),
        ),
  ];

  void close() {
    _bind(null);
    _all.close();
  }
}

/// How long a menu of models counts as fresh.
const _fresh = Duration(minutes: 5);

/// The models of a gateway.
final class OpenClawModels implements ModelBook {
  OpenClawModels(this._core, this._agents);

  final OpenClawCore _core;
  final OpenClawAgents _agents;
  final LiveValue<ModelMenu> _menu = LiveValue(const ModelMenu());
  DateTime? _loadedAt;
  Future<void>? _loading;

  @override
  Live<ModelMenu> get menu => _menu;

  @override
  Future<void> refresh({String? agentId, bool force = false}) {
    final loaded = _loadedAt;
    if (!force &&
        loaded != null &&
        _core.setup.clock.now().difference(loaded) < _fresh) {
      return Future.value();
    }
    return _loading ??= _load(agentId).whenComplete(() => _loading = null);
  }

  Future<void> _load(String? agentId) async {
    final models = await _core.ask((gateway) => gateway.catalog.models());
    if (_core.isClosed) return;
    final agent = agentId ?? _agents.main?.id;
    final agentEfforts = _agents.efforts[agent] ?? const [];
    final options = [
      for (final model in models)
        if (model.isAvailable)
          ModelOption(
            id: model.ref,
            name: model.name,
            provider: model.provider,
            efforts: model.thinkingLevels.isNotEmpty
                ? [for (final level in model.thinkingLevels) level.id]
                : model.canReason
                ? agentEfforts
                : const [],
            contextWindow: model.contextWindow,
          ),
    ];
    mergeSort(options, compare: (a, b) => a.provider.compareTo(b.provider));
    _loadedAt = _core.setup.clock.now();
    _menu.value = ModelMenu(
      options: List.unmodifiable(options),
      defaultId: _agents.all.value
          .where((a) => a.id == agent)
          .firstOrNull
          ?.model,
    );
  }

  void close() => _menu.close();
}
