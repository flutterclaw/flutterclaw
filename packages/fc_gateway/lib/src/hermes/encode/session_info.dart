import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'admission_rows.dart';
import 'names.dart';
import 'outside_chat.dart';
import 'session_rows.dart';
import 'usage.dart';

/// The protocol a client must speak, sent with the state of every session.
const String hermesProtocol = 'hermes-gateway-v1';

/// The part of `session.info` that says what the session is doing. It is sent
/// whenever the queue or the running turn changes.
JsonMap sessionState(
  SessionRecord session, {
  required List<Admission> pending,
  required bool queueHeld,
  required int authorityEpoch,
  required String profile,
}) => {
  'stored_session_id': session.id,
  'pending': [
    for (final admission in pending) pendingRow(admission, profile: profile),
  ],
  'authority_epoch': authorityEpoch,
  'queue_held': queueHeld,
  'desktop_protocol': hermesProtocol,
  'running': session.isRunning,
  'turn_started_at': epochOrNull(session.turnStartedAt),
  'execution_generation': session.generation,
  'revision': session.revision,
};

/// The part of `session.info` that says how the session is set up. The answers
/// to `session.create` and `session.resume` carry the same object.
///
/// [isComplete] adds what only those two need: the lists that do not change
/// during a conversation.
JsonMap sessionSettings(
  ClawRuntime runtime,
  SessionRecord session, {
  bool isComplete = false,
}) {
  final agent = runtime.agents.find(session.agentId);
  final profile = session.agentId;
  final model = modelOfSession(runtime, session);
  final info = model == null ? null : runtime.models.info(model);
  final window = info?.contextWindow;
  final effort = effortNames(info, session.effort ?? agent?.effort);
  final tools = agent == null
      ? const <ToolView>[]
      : _enabledTools(runtime, agent);
  final folder = sessionFolder(session, agent);
  return {
    'provider': model?.provider,
    'model': model?.model,
    'context_length': window,
    // Ours: the tokens at which older messages are summarized.
    'context_summary_at': window == null
        ? null
        : summaryPoint(runtime.config, window),
    'source': session.source,
    if (session.chatId != null) 'deliver_to': outsideChatRow(runtime, session),
    'lazy': false,
    'profile_id': profile,
    'profile_name': profile,
    'desktop_protocol': hermesProtocol,
    'cwd': folder,
    'terminal_backend': 'local',
    'reasoning_effort': effort.chosen,
    'reasoning_effort_wire': effort.used,
    'service_tier': '',
    'fast': false,
    'title': session.title,
    'archived': session.isArchived,
    'started_at': session.startedAt.epochSeconds,
    'last_active_at': session.lastActivityAt.epochSeconds,
    'turn_started_at': epochOrNull(session.turnStartedAt),
    'yolo': agent?.approvalMode == ApprovalMode.off,
    'approval_mode': (agent?.approvalMode ?? ApprovalMode.manual).name,
    'tool_count': tools.length,
    if (isComplete) ...{
      'tools': _byToolset(tools),
      'skills': agent == null
          ? const <String, Object?>{}
          : _skills(runtime, agent),
      'mcp_servers': [
        for (final server in runtime.mcp.servers)
          if (_isFor(server, session.agentId)) mcpServerStatus(server),
      ],
      'enabled_toolsets': [..._byToolset(tools).keys],
      'version': runtime.identity.version,
      'release_date': null,
      'update_behind': null,
      'update_command': null,
      'branch': '',
      'project': null,
      'launch_request': {'cwd': folder, 'source': session.source},
      'usage': usageRow(
        usage: session.usage,
        model: model,
        contextTokens: session.contextTokens,
        contextWindow: window,
        costUsd: session.costUsd,
      ),
    },
  };
}

/// A tool server, as `session.info` and `mcp.servers.status` show it.
JsonMap mcpServerStatus(McpServer server) => {
  'name': server.name,
  'status': switch (server.state) {
    _ when !server.isEnabled => 'disabled',
    McpConnectionState.off ||
    McpConnectionState.needsConsent ||
    McpConnectionState.needsLinux => 'configured',
    McpConnectionState.connecting => 'connecting',
    McpConnectionState.ready => 'connected',
    McpConnectionState.needsLogin => 'failed',
    McpConnectionState.failed => 'failed',
  },
  'tool_count': server.toolCount,
  'error': server.error,
};

bool _isFor(McpServer server, String agentId) =>
    server.agentIds?.contains(agentId) ?? true;

List<ToolView> _enabledTools(ClawRuntime runtime, AgentProfile agent) => [
  for (final tool in runtime.tools.toolsOf(agent.id))
    if (tool.isEnabled && tool.isAvailable) tool,
];

Map<String, List<String>> _byToolset(List<ToolView> tools) {
  final groups = <String, List<String>>{};
  for (final tool in tools) {
    (groups[tool.descriptor.toolset] ??= []).add(tool.descriptor.name);
  }
  return groups;
}

JsonMap _skills(ClawRuntime runtime, AgentProfile agent) {
  final groups = <String, List<String>>{};
  for (final skill in runtime.skills.installed(agent.id)) {
    if (!skill.isEnabled || skill.unavailableReason != null) continue;
    final category = skill.category.isEmpty ? 'general' : skill.category;
    (groups[category] ??= []).add(skill.name);
  }
  return groups;
}
