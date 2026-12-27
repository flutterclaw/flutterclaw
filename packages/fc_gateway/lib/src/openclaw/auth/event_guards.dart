import 'scopes.dart';

/// Scopes of which an operator needs one to receive an event. An event that is
/// not listed is sent to nobody.
const Map<String, List<String>> eventGuards = {
  'health': [],
  'shutdown': [],
  'tick': [],
  'gateway.suspension': [],
  'update.available': [],
  'agent': [Scope.sessionsRead],
  'chat': [Scope.sessionsRead],
  'chat.metadata.changed': [Scope.sessionsRead],
  'chat.side_result': [Scope.sessionsRead],
  'presence': [Scope.sessionsRead],
  'session.message': [Scope.sessionsRead],
  'session.tool': [Scope.sessionsRead],
  'session.typing': [Scope.sessionsRead],
  'sessions.changed': [Scope.sessionsRead],
  'users.prefs.changed': [Scope.sessionsRead],
  'session.operation': [Scope.read],
  'agent.identity.changed': [Scope.read],
  'config.changed': [Scope.read],
  'cron': [Scope.read],
  'cron.inventory.changed': [Scope.read],
  'heartbeat': [Scope.read],
  'node.presence': [Scope.read],
  'node.hostStats': [Scope.read],
  'node.runnerInventory.changed': [Scope.read],
  'skills.changed': [Scope.read],
  'task': [Scope.read],
  'voicewake.changed': [Scope.read],
  'voicewake.routing.changed': [Scope.read],
  'talk.mode': [Scope.talk],
  'exec.approval.requested': [Scope.approvals],
  'exec.approval.resolved': [Scope.approvals],
  'plugin.approval.requested': [Scope.approvals],
  'plugin.approval.resolved': [Scope.approvals],
  'session.approval': [Scope.approvals],
  'question.requested': [Scope.questions],
  'question.resolved': [Scope.questions],
  'device.pair.changed': [Scope.pairing],
  'device.pair.requested': [Scope.pairing],
  'device.pair.resolved': [Scope.pairing],
  'device.pair.setup.completed': [Scope.pairing],
  'node.pair.requested': [Scope.pairing],
  'node.pair.resolved': [Scope.pairing],
};

/// Whether an operator with [scopes] may receive [event].
bool mayReceive(String event, ScopeSet scopes) {
  final guard = eventGuards[event];
  if (guard == null) return false;
  return guard.isEmpty || guard.any(scopes.allows);
}
