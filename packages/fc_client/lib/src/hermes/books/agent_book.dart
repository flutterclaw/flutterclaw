import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/agents.dart';
import '../../api/live.dart';
import '../../ports/memory.dart';
import '../line.dart';

/// The profiles of a Hermes server as agents.
final class HermesAgentBook implements AgentBook {
  HermesAgentBook({
    required this._line,
    required this._memory,
    required this._machineId,
    this._isOwn = false,
  }) : _all = LiveValue(_remembered(_memory, _machineId));

  static const String _fact = 'hermes.agents';

  final HermesLine _line;
  final ClientMemory _memory;
  final String _machineId;

  /// Whether it is the phone itself, where a model is always kept with its
  /// account.
  final bool _isOwn;
  final LiveValue<List<AgentSummary>> _all;
  Future<void>? _reading;
  Future<void>? _next;

  @override
  Live<List<AgentSummary>> get all => _all;

  /// A list that is on its way may not know what has just changed, so whoever
  /// asks meanwhile gets the one after it.
  @override
  Future<void> refresh() {
    final reading = _reading;
    if (reading == null) return _begin();
    return _next ??= reading.then((_) {}, onError: (_) {}).then((_) {
      _next = null;
      return _begin();
    });
  }

  Future<void> _begin() =>
      _reading = _line.attempt(_read).whenComplete(() => _reading = null);

  Future<void> _read() async {
    final profiles = await _profiles();
    final agents = [for (final profile in profiles) _summaryOf(profile)]
      ..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    if (!_isSame(agents, _all.value)) {
      _all.value = List.unmodifiable(agents);
      _memory.setFact(_machineId, _fact, {
        'agents': [for (final agent in agents) _toJson(agent)],
      });
    }
  }

  Future<List<HermesProfile>> _profiles() async {
    try {
      return await _line.gateway.catalog.profiles();
    } on RpcError catch (error) {
      if (error.code != RpcError.methodNotFoundCode &&
          error.reason != 'unknown_method') {
        rethrow;
      }
      // Older servers list their profiles over REST only.
      return _line.api.settings.profiles();
    }
  }

  AgentSummary _summaryOf(HermesProfile profile) {
    final ui = profile.raw.object('ui_meta') ?? const {};
    return AgentSummary(
      machineId: _machineId,
      id: profile.name,
      name:
          profile.displayName ??
          (profile.name == 'default' ? 'Hermes' : profile.name),
      emoji: ui.text('emoji'),
      description: profile.description,
      model: _modelOf(profile),
      isDefault: profile.isDefault,
      revision: _revisionOf(profile.raw),
    );
  }

  String? _modelOf(HermesProfile profile) {
    final model = profile.model;
    final provider = profile.provider;
    if (model == null || provider == null) return model;
    if (!_isOwn && model.contains('/')) return model;
    return '$provider/$model';
  }

  static int _revisionOf(JsonMap raw) {
    final revisions = raw.object('ui_meta_revisions') ?? const {};
    return revisions.values.whereType<int>().fold(0, (sum, n) => sum + n);
  }

  static bool _isSame(List<AgentSummary> a, List<AgentSummary> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static JsonMap _toJson(AgentSummary agent) => {
    'id': agent.id,
    'name': agent.name,
    'emoji': ?agent.emoji,
    'description': ?agent.description,
    'model': ?agent.model,
    if (agent.isDefault) 'default': true,
    'revision': agent.revision,
  };

  static List<AgentSummary> _remembered(ClientMemory memory, String machineId) {
    final fact = memory.fact(machineId, _fact);
    return List.unmodifiable([
      for (final item in fact?.objects('agents') ?? const <JsonMap>[])
        if (item.text('id') case final id?)
          AgentSummary(
            machineId: machineId,
            id: id,
            name: item.text('name') ?? id,
            emoji: item.text('emoji'),
            description: item.text('description'),
            model: item.text('model'),
            isDefault: item.flag('default'),
            revision: item.integer('revision') ?? 0,
          ),
    ]);
  }
}
