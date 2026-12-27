import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/session_keys.dart';
import 'method_table.dart';

String _sourceOf(String toolset) =>
    toolset.startsWith('mcp-') ? 'plugin' : 'core';

String _title(String id) =>
    id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}';

/// The answer of `tools.catalog`: every tool of an agent, by toolset.
JsonMap toolCatalog(String agentId, List<ToolView> tools) {
  final groups = <String, List<ToolView>>{};
  for (final tool in tools) {
    (groups[tool.descriptor.toolset] ??= []).add(tool);
  }
  return {
    'agentId': agentId,
    // Tool profiles are a setting of the reference that is not kept here.
    'profiles': <Object?>[],
    'groups': [
      for (final MapEntry(key: id, value: members) in groups.entries)
        {
          'id': id,
          'label': _title(id),
          'source': _sourceOf(id),
          'tools': [
            for (final tool in members)
              {
                'id': tool.descriptor.name,
                'label': tool.descriptor.name,
                'description': tool.descriptor.description,
                'source': _sourceOf(id),
                'defaultProfiles': <Object?>[],
              },
          ],
        },
    ],
  };
}

/// The answer of `tools.effective`: what a turn of this agent can call now.
JsonMap effectiveTools(String agentId, List<ToolView> tools, Phrases say) {
  List<JsonMap> rows(String source) => [
    for (final tool in tools)
      if (tool.isEnabled &&
          tool.isAvailable &&
          _sourceOf(tool.descriptor.toolset) == source)
        {
          'id': tool.descriptor.name,
          'label': tool.descriptor.name,
          'description': tool.descriptor.description,
          'rawDescription': tool.descriptor.description,
          'source': source,
        },
  ];
  final core = rows('core');
  final plugin = rows('plugin');
  return {
    'agentId': agentId,
    'profile': 'full',
    'groups': [
      if (core.isNotEmpty)
        {
          'id': 'core',
          'label': say('Built-in tools'),
          'source': 'core',
          'tools': core,
        },
      if (plugin.isNotEmpty)
        {
          'id': 'plugin',
          'label': say('Connected tools'),
          'source': 'plugin',
          'tools': plugin,
        },
    ],
  };
}

/// The agent a request is about: the one it names, or the one in its session
/// key.
String _agentId(MethodCall call) {
  final named = call.params.str('agentId', min: 1);
  final key = call.params.str('sessionKey', min: 1);
  String? keyed;
  if (key != null) {
    final parts = key.split(':');
    keyed = parts.length > 2 && parts.first == 'agent'
        ? parts[1]
        : call.runtime.sessions.findByKey(key)?.agentId;
    if (keyed == null && key != 'main') {
      throw OpenClawError.invalid('unknown session key "$key"');
    }
  }
  final id = named ?? keyed ?? call.runtime.agents.defaultAgent.id;
  return agentCalled(call.runtime, id)?.id ??
      (throw OpenClawError.invalid('unknown agent id "$id"'));
}

Future<Object?> _invoke(MethodCall call) async {
  final params = call.params;
  final name = params.requireStr('name').trim();
  final arguments = params.has('args')
      ? asJsonMap(params.raw('args')) ?? params.refuse('args', 'must be object')
      : const <String, Object?>{};
  final agentId = _agentId(call);
  final known = call.runtime.tools
      .toolsOf(agentId, by: call.principal)
      .any(
        (tool) =>
            tool.descriptor.name == name && tool.isEnabled && tool.isAvailable,
      );
  if (!known) {
    return {
      'ok': false,
      'toolName': name,
      'error': {'code': 'not_found', 'message': 'Tool not available: $name'},
    };
  }
  // The rules and approvals of a turn apply: the owner is asked where a turn
  // would ask.
  final result = await call.runtime.tools.invoke(
    name,
    arguments,
    agentId: agentId,
    by: call.principal,
  );
  if (result.isError) {
    return {
      'ok': false,
      'toolName': name,
      'error': {
        'code': result.wasExecuted ? 'internal_error' : 'forbidden',
        'message': result.text,
      },
    };
  }
  return {
    'ok': true,
    'toolName': name,
    'output': {
      'content': [
        {'type': 'text', 'text': result.text},
      ],
    },
    'source': 'core',
  };
}

/// Adds `tools.*`.
void registerTools(MethodTable table) {
  table
    ..add('tools.catalog', (call) {
      final agentId = _agentId(call);
      return toolCatalog(
        agentId,
        call.runtime.tools.toolsOf(agentId, by: call.principal),
      );
    }, scope: Scope.read)
    ..add('tools.effective', (call) {
      call.params.require(const ['sessionKey']);
      final agentId = _agentId(call);
      return effectiveTools(
        agentId,
        call.runtime.tools.toolsOf(agentId, by: call.principal),
        call.runtime.say,
      );
    }, scope: Scope.read)
    ..add('tools.invoke', _invoke, scope: Scope.write);
}
