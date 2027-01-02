import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ToolCallPart;

import '../api/tool.dart';
import '../kernel/ports.dart';
import '../mcp/mcp_tool.dart';
import 'discovery/batch_tool.dart';
import 'discovery/tool_index.dart';
import 'old_tool_names.dart';
import 'pipeline/arguments.dart';
import 'pipeline/call_entry.dart';
import 'tool_traits.dart';

typedef ResolvedCall = ({ToolMatch? match, ToolMiss? miss, String message});

/// Finds the tool a model means and checks its arguments.
///
/// [usable] lists the tools to name when the model asked for one that does not
/// exist. Whether a tool may run is decided later, with a reason.
ResolvedCall resolveCall(
  ToolCallPart call, {
  required Map<String, Tool> tools,
  required List<ToolDescriptor> Function() usable,
}) {
  final tool = _find(call.name, tools);
  if (tool == null) return _unknown(call.name, usable());
  final decoded = decodeArguments(call.argumentsJson);
  final arguments = decoded.arguments;
  if (arguments == null) return _invalid(tool.name, decoded.problem!);
  if (tool.name == 'tool_call') {
    return _unwrap(call, tool, arguments, tools: tools, usable: usable);
  }
  return _check(call, tool, arguments);
}

/// The [arguments] for [tool], checked against its schema.
CheckedArguments checkCall(Tool tool, JsonMap arguments) => checkArguments(
  tool is TakesShortCalls
      ? (tool as TakesShortCalls).wholeCall(arguments)
      : arguments,
  tool.descriptor.parameters,
);

ResolvedCall _check(ToolCallPart call, Tool tool, JsonMap arguments) {
  final checked = checkCall(tool, arguments);
  return checked.arguments == null
      ? _invalid(tool.name, checked.problem!)
      : (
          match: ToolMatch(
            call: call,
            tool: tool,
            arguments: checked.arguments!,
          ),
          miss: null,
          message: '',
        );
}

/// Replaces `tool_call` by what it calls, so that rules, approvals and the
/// transcript see the real tool.
ResolvedCall _unwrap(
  ToolCallPart whole,
  Tool wrapper,
  JsonMap arguments, {
  required Map<String, Tool> tools,
  required List<ToolDescriptor> Function() usable,
}) {
  if (arguments['calls'] case final String text) {
    if (decodeArguments('{"calls": $text}').problem case final problem?) {
      return _invalid(wrapper.name, '"calls" is broken. $problem');
    }
  }
  final calls = arguments['calls'] == null && arguments['name'] is String
      // Models often leave the list out when there is one call.
      ? [arguments]
      : _callsIn(arguments['calls']);
  if (calls == null) {
    return _invalid(
      wrapper.name,
      '"calls" must be a list of objects with "name" and "arguments".',
    );
  }
  if (calls.isEmpty) {
    return _invalid(wrapper.name, '"calls" needs at least one entry.');
  }
  if (calls.length > BatchTool.maxCalls) {
    return _invalid(
      wrapper.name,
      'At most ${BatchTool.maxCalls} calls at a time.',
    );
  }
  final matches = <ToolMatch>[];
  for (final call in calls) {
    final name = call.str('name') ?? '';
    final tool = _find(name, tools);
    if (tool == null) return _unknown(name, usable());
    if (tool.name == wrapper.name) {
      return _invalid(wrapper.name, 'tool_call cannot call itself.');
    }
    final given = argumentsOfEntry(
      call,
      // A server may refuse a whole call for one name that it does not know.
      // Our own tools ignore it, and the model is told.
      takes: (name) =>
          tool is! McpTool || takesArgument(name, tool.descriptor.parameters),
    );
    if (given.arguments == null) return _invalid(tool.name, given.problem!);
    final checked = _check(
      ToolCallPart(
        id: calls.length == 1 ? whole.id : '${whole.id}-${matches.length + 1}',
        name: tool.name,
        argumentsJson: canonicalJson(given.arguments),
      ),
      tool,
      given.arguments!,
    );
    final match = checked.match;
    if (match == null) return checked;
    matches.add(match);
  }
  return (
    match: matches.length == 1
        ? matches.single
        : ToolMatch(
            call: whole,
            tool: BatchTool(wrapper.descriptor, matches),
            arguments: arguments,
          ),
    miss: null,
    message: '',
  );
}

/// The entries of `calls`, or null when one of them is not an object. Leaving
/// that one out would tell the model that everything was done.
List<JsonMap>? _callsIn(Object? value) => switch (value) {
  final List<Object?> list => _allMaps(list),
  final Map<Object?, Object?> one => _allMaps([one]),
  final String text => _callsIn(
    decodeArguments('{"calls": $text}').arguments?['calls'],
  ),
  null => const [],
  _ => null,
};

List<JsonMap>? _allMaps(List<Object?> items) {
  final maps = [for (final item in items) ?asJsonMap(item)];
  return maps.length == items.length ? maps : null;
}

/// Models misspell names in a few typical ways: another case, other
/// separators, a namespace in front. A repair must be unambiguous.
Tool? _find(String name, Map<String, Tool> tools) {
  final exact = tools[name];
  if (exact != null) return exact;
  final wanted = _plain(
    name.trim().replaceFirst(
      RegExp(r'^(?:functions|tools|default_api)[.:]'),
      '',
    ),
  );
  if (wanted.isEmpty) return null;
  final found = [
    for (final tool in tools.values)
      if (_plain(tool.name) == wanted) tool,
  ];
  return found.length == 1 ? found.single : null;
}

String _plain(String name) =>
    name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');

ResolvedCall _unknown(String name, List<ToolDescriptor> usable) {
  final shown = name.length > 80 ? '${name.substring(0, 80)}…' : name;
  final now = newNameOf(name, [for (final tool in usable) tool.name]);
  final similar = now != null
      ? const <ToolDescriptor>[]
      : rankTools(usable, name.replaceAll('_', ' '), limit: 3);
  final eager = [
    for (final tool in usable)
      if (tool.isEager) tool.name,
  ]..sort();
  final hasSearch = eager.contains('tool_search');
  return (
    match: null,
    miss: ToolMiss.unknownTool,
    message: [
      'There is no tool "$shown".',
      if (now != null) 'It is called $now now.',
      if (similar.isNotEmpty)
        'Similar: ${similar.map((tool) => tool.name).join(', ')}.',
      if (eager.isNotEmpty) 'Your tools: ${eager.join(', ')}.',
      if (hasSearch) 'Find others with tool_search.',
    ].join(' '),
  );
}

ResolvedCall _invalid(String tool, String problem) => (
  match: null,
  miss: ToolMiss.invalidArguments,
  message: '$tool was not run. $problem',
);
