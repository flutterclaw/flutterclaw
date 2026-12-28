import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import 'catalog_health.dart';
import 'catalog_session_counts.dart';
import 'method_table.dart';

const int _recent = 10;

/// What the model of an agent can read at once.
JsonMap sessionDefaults(ClawRuntime runtime) {
  final model = runtime.models.defaultModel;
  return withoutNulls({
    'model': model?.model,
    'modelProvider': model?.provider,
    'contextTokens': model == null
        ? null
        : runtime.models.info(model).contextWindow,
  });
}

/// The answer of `status`.
JsonMap statusView(ClawRuntime runtime, {required DateTime now}) {
  // Only conversations that have a key of this protocol can be opened by name.
  final recent = [
    for (final session
        in runtime.sessions.list(const SessionQuery(limit: _recent)).sessions)
      if (session.key case final key? when key.startsWith('agent:'))
        {
          'agentId': session.agentId,
          'key': key,
          'kind': 'direct',
          'sessionId': session.id,
          'updatedAt': session.lastActivityAt.millisecondsSinceEpoch,
          'age': now.difference(session.lastActivityAt).inMilliseconds,
        },
  ];
  return {
    'runtimeVersion': runtime.identity.version,
    'heartbeat': {
      'defaultAgentId': runtime.agents.defaultAgent.id,
      'agents': [
        for (final agent in runtime.agents.all)
          {'agentId': agent.id, ...heartbeatOff()},
      ],
    },
    'channelSummary': <Object?>[],
    'queuedSystemEvents': <Object?>[],
    'sessions': {
      'paths': <Object?>[],
      'count': sessionCount(runtime),
      'defaults': sessionDefaults(runtime),
      'recent': recent,
      'byAgent': [
        for (final agent in runtime.agents.all)
          {
            'agentId': agent.id,
            'path': '',
            'count': sessionCount(runtime, agentId: agent.id),
            'recent': [
              for (final row in recent)
                if (row['agentId'] == agent.id) row,
            ],
          },
      ],
    },
  };
}

/// Features of the reference that this phone does not have. They are left out
/// of the greeting, so that clients hide them, and refused when called anyway.
const Map<String, ({String scope, String why})> _missing = {
  'logs.tail': (scope: Scope.read, why: 'this gateway does not publish logs'),
  'update.run': (
    scope: Scope.admin,
    why: 'the app is updated through its store',
  ),
  'doctor.memory.status': (
    scope: Scope.read,
    why: 'there is no memory index to examine',
  ),
  'exec.approvals.get': (
    scope: Scope.admin,
    why: 'What agents may do is set in FlutterClaw on the phone.',
  ),
  // Behind "Set up" of a messenger, which the Control UI always shows.
  'wizard.start': (
    scope: Scope.admin,
    why: 'Messengers and models are set up in FlutterClaw on the phone.',
  ),
  'exec.approval.grants.list': (
    scope: Scope.approvals,
    why: 'What is always allowed is listed in FlutterClaw on the phone.',
  ),
  'approval.history': (
    scope: Scope.approvals,
    why: 'The phone does not hand out what was allowed before.',
  ),
  'sessions.usage': (
    scope: Scope.read,
    why:
        'The phone counts by day and not by chat. See Usage in FlutterClaw on '
        'the phone, or run openclaw gateway usage-cost.',
  ),
  'skills.search': (
    scope: Scope.read,
    why: 'Find and add skills in FlutterClaw on the phone.',
  ),
  'skills.library.list': (
    scope: Scope.read,
    why: 'The phone has no shared library of skills.',
  ),
  'themes.list': (
    scope: Scope.read,
    why: 'The phone keeps no themes. Those of the browser work.',
  ),
};

/// Adds `health`, `status` and what else describes the gateway itself.
void registerSystem(MethodTable table) {
  table
    ..add(
      'health',
      (call) => healthView(call.runtime, now: call.context.clock.now()),
      scope: Scope.read,
      alsoForNodes: true,
    )
    // Answers without a payload.
    ..add('health.ping', (call) => null, scope: Scope.read)
    ..add(
      'status',
      (call) => statusView(call.runtime, now: call.context.clock.now()),
      scope: Scope.read,
    )
    ..add(
      'system-presence',
      (call) => call.hub.presence(),
      scope: Scope.sessionsRead,
    )
    // A page says that somebody uses it. Being connected is enough here.
    ..add(
      'presence.activity',
      (call) => const {'ok': true},
      scope: Scope.sessionsRead,
      isAdvertised: false,
    )
    // No heartbeat ever ran.
    ..add('last-heartbeat', (call) => null, scope: Scope.read)
    ..add(
      'update.status',
      (call) => {
        'sentinel': null,
        'updateAvailable': null,
        'effectiveChannel': 'stable',
        'schedule': {'channel': 'stable', 'autoEnabled': false},
      },
      scope: Scope.admin,
      isAdvertised: false,
    )
    ..announceEvents(const ['presence', 'tick', 'shutdown']);
  for (final MapEntry(:key, :value) in _missing.entries) {
    table.add(
      key,
      (call) => throw OpenClawError.unavailable(value.why),
      scope: value.scope,
      isAdvertised: false,
    );
  }
}
