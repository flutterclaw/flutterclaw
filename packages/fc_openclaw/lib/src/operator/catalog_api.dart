import 'package:fc_core/fc_core.dart';

import '../connection/openclaw_connection.dart';
import '../models/catalog.dart';

/// Agents, models and skills.
final class CatalogApi {
  const CatalogApi(this._connection);

  final OpenClawConnection _connection;

  /// Fires when a list fetched here is out of date.
  Stream<void> get changes => _connection.events
      .where(
        (e) => const {
          'chat.metadata.changed',
          'models.snapshot',
          'agent.identity.changed',
          'skills.changed',
          'plugins.changed',
        }.contains(e.event.name),
      )
      .map((_) {});

  Future<AgentList> agents({CancelToken? cancel}) async => AgentList.fromJson(
    await _connection.request('agents.list', params: const {}, cancel: cancel),
  );

  Future<List<ModelInfo>> models({CancelToken? cancel}) async {
    final answer = await _connection.request(
      'models.list',
      params: const {},
      cancel: cancel,
    );
    return [
      for (final model in answer.objects('models'))
        if (model.text('id') != null) ModelInfo.fromJson(model),
    ];
  }

  /// Every skill with its state. The answer is large, about 50 KB.
  Future<List<SkillInfo>> skills({String? agentId, CancelToken? cancel}) async {
    final answer = await _connection.request(
      'skills.status',
      params: {'agentId': ?agentId},
      cancel: cancel,
    );
    return [
      for (final skill in answer.objects('skills'))
        if (skill.text('name') != null) SkillInfo.fromJson(skill),
    ];
  }

  /// Needs the scope `operator.admin`.
  Future<void> setSkillEnabled(String key, {required bool enabled}) =>
      _connection.request(
        'skills.update',
        params: {'skillKey': key, 'enabled': enabled},
      );
}
