import 'package:fc_core/fc_core.dart';

import '../rest/views/toolset_view.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import 'misc_common.dart';

/// `toolsets.list` and `tools.*`.
void addToolMethods(MethodTable table) {
  const session = {'session_id': Param.text};
  table
    ..add(
      'toolsets.list',
      family: MethodFamily.shared,
      optional: session,
      handler: (call) => {'toolsets': _rows(call, withTools: false)},
    )
    ..add(
      'tools.list',
      family: MethodFamily.shared,
      optional: session,
      handler: (call) => {'toolsets': _rows(call, withTools: true)},
    )
    ..add(
      'tools.show',
      family: MethodFamily.shared,
      optional: session,
      handler: _show,
    )
    ..add(
      'tools.configure',
      family: MethodFamily.shared,
      required: {'action': Param.text, 'names': Param.list},
      optional: session,
      needsAdmin: true,
      handler: _configure,
    );
}

List<ToolsetState> _sets(HermesCall call) =>
    toolsetsOf(call.runtime, agentOfCall(call), by: call.principal);

List<JsonMap> _rows(HermesCall call, {required bool withTools}) => [
  for (final set in _sets(call))
    {
      'name': set.id,
      'description': set.description,
      'tool_count': set.tools.length,
      'enabled': set.isEnabled,
      if (withTools) 'tools': set.toolNames,
    },
];

/// The tools the agent can use right now, by toolset.
JsonMap _show(HermesCall call) {
  var total = 0;
  final sections = <JsonMap>[];
  for (final set in _sets(call)) {
    if (!set.isEnabled) continue;
    final tools = [
      for (final tool in set.tools)
        if (tool.isAvailable)
          {
            'name': tool.descriptor.name,
            'description': _firstSentence(tool.descriptor.description),
          },
    ];
    if (tools.isEmpty) continue;
    total += tools.length;
    sections.add({'name': set.id, 'tools': tools});
  }
  return {'sections': sections, 'total': total};
}

String _firstSentence(String text) {
  final line = text.split('\n').first;
  final stop = line.indexOf('. ');
  return stop < 0 ? line : line.substring(0, stop + 1);
}

Future<JsonMap> _configure(HermesCall call) async {
  final action = call.text('action').trim().toLowerCase();
  if (action != 'enable' && action != 'disable') {
    throw RpcError(4017, 'unknown tools action: $action');
  }
  final names = [
    for (final name in call.optTexts('names') ?? const <String>[])
      if (name.trim().isNotEmpty) name.trim(),
  ];
  if (names.isEmpty) throw const RpcError(4018, 'names required');
  final runtime = call.runtime;
  var agent = agentOfCall(call);
  final changed = <String>[];
  final unknown = <String>[];
  for (final name in names) {
    final saved = await setToolset(
      runtime,
      agent,
      name,
      enabled: action == 'enable',
    );
    if (saved == null) {
      unknown.add(name);
    } else {
      agent = saved;
      changed.add(name);
    }
  }
  return {
    'changed': changed,
    'enabled_toolsets': [
      for (final set in toolsetsOf(runtime, agent))
        if (set.isEnabled) set.id,
    ]..sort(),
    'info': null,
    'missing_servers': <String>[],
    // A running conversation takes the change at its next turn.
    'reset': false,
    'unknown': unknown,
  };
}
