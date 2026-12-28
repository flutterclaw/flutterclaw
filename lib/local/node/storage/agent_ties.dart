import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Which messengers and MCP servers of the settings name an agent.
///
/// When an agent is deleted, the runtime leaves its messengers to nobody and
/// takes it off the lists of the servers. An agent that is taken back would be
/// silent in them.
JsonMap tiesOf(ClawRuntime runtime, String agentId) {
  final values = runtime.config.snapshot.values;
  return {
    'servers': [
      for (final (name, server) in _entriesOf(values['mcp_servers']))
        if (server.strings('agents').contains(agentId)) name,
    ],
    'channels': [
      for (final (id, channel) in _entriesOf(values['channels']))
        if (channel['agent'] == agentId) id,
    ],
    'groups': {
      for (final (id, channel) in _entriesOf(values['channels']))
        id: [
          for (final (chat, group) in _entriesOf(channel['groups']))
            if (group['agent'] == agentId) chat,
        ],
    },
  };
}

/// Gives [agentId] back what [ties] says, except for what is gone and for
/// messengers the user has given to another agent since.
Future<void> tieAgain(ClawRuntime runtime, String agentId, JsonMap ties) async {
  final values = runtime.config.snapshot.values;
  bool isNobodys(JsonMap place) => place['agent'] == '';
  final servers = {
    for (final (name, server) in _entriesOf(values['mcp_servers']))
      if (ties.strings('servers').contains(name) &&
          server.containsKey('agents') &&
          !server.strings('agents').contains(agentId))
        name: {
          'agents': [...server.strings('agents'), agentId],
        },
  };
  final channels = {
    for (final (id, channel) in _entriesOf(values['channels']))
      id: {
        if (ties.strings('channels').contains(id) && isNobodys(channel))
          'agent': agentId,
        'groups': {
          for (final (chat, group) in _entriesOf(channel['groups']))
            if ((ties.object('groups')?.strings(id) ?? const []).contains(
                  chat,
                ) &&
                isNobodys(group))
              chat: {'agent': agentId},
        },
      },
  };
  final patch = _withoutEmpty({'mcp_servers': servers, 'channels': channels});
  if (patch.isNotEmpty) await runtime.config.patch(patch);
}

Iterable<(String, JsonMap)> _entriesOf(Object? section) sync* {
  for (final MapEntry(:key, :value)
      in (asJsonMap(section) ?? const {}).entries) {
    if (asJsonMap(value) case final entry?) yield (key, entry);
  }
}

/// [map] without objects that say nothing.
JsonMap _withoutEmpty(JsonMap map) {
  final result = <String, Object?>{};
  for (final MapEntry(:key, :value) in map.entries) {
    final inner = asJsonMap(value);
    final kept = inner == null ? value : _withoutEmpty(inner);
    if (kept is! Map || kept.isNotEmpty) result[key] = kept;
  }
  return result;
}
