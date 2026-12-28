import 'dart:async';

import 'package:fc_client/fc_client.dart' show phoneMachineId;

import '../../app/agent_look.dart';
import '../../app/state/preferences.dart';
import '../../local/this_phone.dart';

/// Writes down which colors the agents of this phone have. After a start the
/// first page is there before the agents, which would have other colors for a
/// moment.
final class KeptHues {
  KeptHues(this._agents, this._preferences);

  final PhoneAgents _agents;
  final Preferences _preferences;
  late final StreamSubscription<Object?> _news;

  void start() {
    _news = _agents.all.changes.listen(_keep);
    _keep(_agents.all.value);
  }

  void _keep(List<AgentProfile> agents) {
    for (final agent in agents) {
      _of(agent.id).value = hueIn(agent).name;
    }
  }

  /// After the agent with [id] was deleted.
  void forget(String id) => _of(id).value = null;

  Preference<String?> _of(String id) =>
      _preferences.text(hueSetting(phoneMachineId, id));

  Future<void> close() => _news.cancel();
}
