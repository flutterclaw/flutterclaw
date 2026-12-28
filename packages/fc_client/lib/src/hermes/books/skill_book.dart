import 'dart:async';

import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/live.dart';
import '../../api/skills.dart';
import '../../listened_value.dart';
import '../line.dart';

/// The skills of the profiles of a Hermes server.
final class HermesSkillBook implements SkillBook {
  HermesSkillBook(this._line);

  static final Logger _log = Logger('fc.client.hermes.skills');

  final HermesLine _line;
  final Map<String, ListenedValue<List<SkillSummary>>> _lists = {};

  /// Which lists have to be read before they are shown again.
  final Set<String> _stale = {};

  /// What the server needs to name a skill, by profile and name.
  final Map<(String, String), HermesSkill> _known = {};

  @override
  bool get isForAllAgents => false;

  @override
  Live<List<SkillSummary>> of(String agentId) => _listOf(agentId);

  ListenedValue<List<SkillSummary>> _listOf(String agentId) =>
      _lists.putIfAbsent(agentId, () {
        _stale.add(agentId);
        return ListenedValue(
          const [],
          onListen: () {
            if (_stale.contains(agentId)) unawaited(_quietly(agentId));
          },
        );
      });

  /// Skills were installed or removed on the server.
  void changed() {
    _stale.addAll(_lists.keys);
    for (final MapEntry(:key, :value) in _lists.entries) {
      if (value.hasListener) unawaited(_quietly(key));
    }
  }

  Future<void> _quietly(String agentId) =>
      refresh(agentId).catchError((Object error) {
        _log.info('Could not read the skills: ${error.runtimeType}');
      });

  @override
  Future<void> refresh(String agentId) => _line.attempt(() async {
    final list = _listOf(agentId);
    final skills = await _line.api.settings.skills(profile: agentId);
    for (final skill in skills) {
      _known[(agentId, skill.name)] = skill;
    }
    _stale.remove(agentId);
    final next = [for (final skill in skills) _summaryOf(skill)]
      ..sort((a, b) => a.name.compareTo(b.name));
    if (!_isSame(next, list.value)) list.value = List.unmodifiable(next);
  });

  @override
  Future<void> setEnabled(
    String agentId,
    String skillId, {
    required bool enabled,
  }) => _line.attempt(() async {
    final skill = _known[(agentId, skillId)] ?? HermesSkill(name: skillId);
    final list = _listOf(agentId);
    void show(bool value) => list.value = [
      for (final item in list.value)
        item.id == skillId ? _with(item, isEnabled: value) : item,
    ];
    final before = list.value
        .where((item) => item.id == skillId)
        .firstOrNull
        ?.isEnabled;
    show(enabled);
    try {
      await _line.api.settings.setSkillEnabled(
        skill,
        isEnabled: enabled,
        profile: agentId,
      );
    } on Object {
      if (before != null) show(before);
      rethrow;
    }
  });

  @override
  Future<String?> read(String agentId, String skillId) => _line.attempt(
    () async {
      try {
        return await _line.api.settings.skillContent(skillId, profile: agentId);
      } on HermesUnsupported {
        return null;
      } on HermesApiError catch (error) {
        if (error.status == 403 || error.isNotFound) return null;
        rethrow;
      }
    },
  );

  static SkillSummary _summaryOf(HermesSkill skill) => SkillSummary(
    id: skill.name,
    name: skill.name,
    description: skill.description,
    category: skill.category,
    isEnabled: skill.isEnabled,
  );

  static SkillSummary _with(SkillSummary skill, {required bool isEnabled}) =>
      SkillSummary(
        id: skill.id,
        name: skill.name,
        description: skill.description,
        emoji: skill.emoji,
        category: skill.category,
        isEnabled: isEnabled,
        missing: skill.missing,
      );

  /// [SkillSummary] has no equality of its own.
  static bool _isSame(List<SkillSummary> a, List<SkillSummary> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.isEnabled != y.isEnabled ||
          x.description != y.description ||
          x.category != y.category) {
        return false;
      }
    }
    return true;
  }

  void close() {
    for (final list in _lists.values) {
      list.close();
    }
    _lists.clear();
  }
}
