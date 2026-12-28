import 'dart:async';

import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/live.dart';
import '../api/skills.dart';
import '../api/trouble.dart';
import '../listened_value.dart';
import 'openclaw_core.dart';

final _log = Logger('client.openclaw.skills');

/// The skills of a gateway.
final class OpenClawSkills implements SkillBook {
  OpenClawSkills(this._core);

  final OpenClawCore _core;
  final Map<String, ListenedValue<List<SkillSummary>>> _lists = {};
  final Map<String, StreamSubscription<void>> _subscriptions = {};
  final Map<String, void Function()> _unbinds = {};

  @override
  bool get isForAllAgents => true;

  @override
  Live<List<SkillSummary>> of(String agentId) =>
      _lists[agentId] ??= ListenedValue(
        const [],
        onListen: () {
          _unbinds[agentId] = _core.onGateway(
            (gateway) => _bind(agentId, gateway),
          );
        },
        onIdle: () => _stop(agentId),
      );

  void _bind(String agentId, OpenClawOperator? gateway) {
    unawaited(_subscriptions.remove(agentId)?.cancel());
    if (gateway == null) return;
    _subscriptions[agentId] = gateway.catalog.changes.listen(
      (_) => unawaited(_quietly(agentId)),
    );
    if (_core.isReady) unawaited(_quietly(agentId));
  }

  void _stop(String agentId) {
    _unbinds.remove(agentId)?.call();
    _bind(agentId, null);
  }

  Future<void> _quietly(String agentId) async {
    try {
      await refresh(agentId);
    } on Trouble catch (trouble) {
      _log.warning('Loading skills failed: ${trouble.kind.name}');
    }
  }

  @override
  Future<void> refresh(String agentId) async {
    final skills = await _core.ask(
      (gateway) => gateway.catalog.skills(agentId: agentId),
    );
    final list = _lists[agentId];
    if (list == null || _core.isClosed) return;
    list.value = List.unmodifiable([
      for (final skill in skills)
        SkillSummary(
          id: skill.key,
          name: skill.name,
          description: skill.description.isEmpty ? null : skill.description,
          emoji: skill.emoji,
          category: skill.source,
          isEnabled: skill.isEnabled,
          missing: [
            if (!skill.isEligible)
              for (final MapEntry(:key, :value) in skill.missing.entries)
                for (final item in value) SkillLack(_lackKind(key), item),
          ],
        ),
    ]);
  }

  static SkillLackKind _lackKind(String key) => switch (key) {
    'bins' || 'anyBins' => SkillLackKind.program,
    'env' || 'config' => SkillLackKind.setting,
    'os' => SkillLackKind.system,
    _ => SkillLackKind.other,
  };

  /// [agentId] picks the list that is loaded again.
  @override
  Future<void> setEnabled(
    String agentId,
    String skillId, {
    required bool enabled,
  }) async {
    await _core.ask(
      (gateway) => gateway.catalog.setSkillEnabled(skillId, enabled: enabled),
    );
    // It is done, whether or not the list can be read again.
    await _quietly(agentId);
  }

  /// The gateway does not hand out the instructions of a skill.
  @override
  Future<String?> read(String agentId, String skillId) async => null;

  void close() {
    for (final agentId in _lists.keys.toList()) {
      _stop(agentId);
      _lists[agentId]!.close();
    }
  }
}
