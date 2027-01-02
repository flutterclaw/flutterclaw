import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../encode/session_rows.dart';
import '../rest/views/mcp_view.dart';
import '../rest/views/profile_view.dart';
import '../rest/views/toolset_view.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';

/// `profiles.list` and `profiles.describe`: the agents of the phone.
void addProfileMethods(MethodTable table) {
  table
    ..add(
      'profiles.list',
      optional: {'include_sessions': Param.flag},
      handler: _list,
    )
    ..add(
      'profiles.describe',
      family: MethodFamily.shared,
      optional: {'name': Param.text},
      handler: (call) => _describe(call, namedProfile(call)),
    );
}

/// The agent that `name` means.
AgentProfile namedProfile(HermesCall call) {
  final name = call.optText('name')?.trim() ?? '';
  if (name.isEmpty) throw const RpcError(4063, 'name required');
  return agentNamed(call.runtime, name) ??
      (throw RpcError(4064, "profile '$name' not found"));
}

/// The title of the one chat a client may keep open with each agent.
const String _botChat = 'Bot Chat';

/// Sources whose sessions are work of the agent rather than conversations.
const Set<String> _workers = {
  SessionSource.cron,
  SessionSource.subagent,
  SessionSource.tool,
};

JsonMap _list(HermesCall call) {
  final runtime = call.runtime;
  final withSessions = call.flag('include_sessions', orElse: true);
  return {
    'profiles': [
      for (final agent in runtime.agents.all)
        {
          ..._row(runtime, agent),
          if (withSessions) ..._sessions(runtime, agent),
        },
    ],
    // Desktop writes rules for a computer into the soul of every agent unless
    // the server says that it teaches its agents itself.
    'bot_mode_protocol': true,
    'install_id': runtime.identity.installId,
  };
}

JsonMap _row(ClawRuntime runtime, AgentProfile agent) {
  final view = profileView(runtime, agent);
  return {
    for (final key in const [
      'name',
      'path',
      'is_default',
      'model',
      'provider',
      'description',
      'display_name',
      'skill_count',
      'has_avatar',
      'ui_meta_revisions',
    ])
      key: view[key],
    if (view['ui_meta'] case final JsonMap notes when notes.isNotEmpty)
      'ui_meta': notes,
  };
}

JsonMap _sessions(ClawRuntime runtime, AgentProfile agent) {
  final recent = runtime.sessions
      .list(
        SessionQuery(
          agentId: agent.id,
          order: SessionOrder.recentActivity,
          limit: 100,
        ),
      )
      .sessions;
  final human = recent
      .where((session) => !_workers.contains(session.source))
      .firstOrNull;
  final worker = recent
      .where((session) => _workers.contains(session.source))
      .firstOrNull;
  final chat = recent.where((session) => session.title == _botChat).firstOrNull;
  return {
    'last_session': human == null ? null : _summary(runtime, human),
    'worker_session': worker == null
        ? null
        : {
            'id': worker.id,
            'source': worker.source,
            'title': worker.title ?? '',
            'last_active': worker.lastActivityAt.epochSeconds,
          },
    'canonical_session': chat == null
        ? null
        : {..._summary(runtime, chat), 'root_title': _botChat},
  };
}

JsonMap _summary(ClawRuntime runtime, SessionRecord session) => {
  'id': session.id,
  'resolved_id': runtime.sessions.resolve(session.id),
  'title': session.title ?? '',
  'preview': session.preview,
  'started_at': session.startedAt.epochSeconds,
  'last_active': session.lastActivityAt.epochSeconds,
  'message_count': session.messageCount,
  'earlier_ids': runtime.sessions.earlierIds(session.id),
  'unread': session.isUnread,
  'last_read_at': readMark(session),
};

/// What the editor of a profile starts from.
Future<JsonMap> _describe(HermesCall call, AgentProfile agent) async {
  final runtime = call.runtime;
  final model = runtime.models.modelOf(agent);
  return {
    'name': agent.id,
    'description': agent.description,
    'soul': await runtime.agents.readDocument(agent.id, AgentDocument.soul),
    'model': {'provider': model?.provider ?? '', 'default': model?.model ?? ''},
    'skills': [
      for (final skill in runtime.skills.installed(agent.id))
        {'name': skill.name, 'enabled': skill.isEnabled},
    ],
    'toolsets': [
      for (final set in toolsetsOf(runtime, agent, by: call.principal))
        {
          'name': set.id,
          'label': set.label,
          'description': set.description,
          'enabled': set.isEnabled,
          'tool_count': set.tools.length,
        },
    ],
    'toolsets_pinned': agent.disabledToolsets.isNotEmpty,
    'takes_offered_toolsets': true,
    'mcp_servers': [
      for (final server in runtime.mcp.servers)
        {
          'name': server.name,
          'enabled':
              server.isEnabled && (server.agentIds?.contains(agent.id) ?? true),
          'transport': mcpTransport(server),
        },
    ],
  };
}
