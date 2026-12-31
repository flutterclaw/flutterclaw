import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_traits.dart';
import 'tool_index.dart';

/// The deferred tools a request may use.
typedef DeferredTools = Future<List<ToolDescriptor>> Function(
  ToolContext context,
);

/// The tools a conversation has in its list, which need no search.
typedef ListedTools = List<ToolDescriptor> Function(ToolContext context);

/// Said of a tool a model looks for and has already. Without it, a model that
/// searches for one of these finds nothing and says that there is none.
const String _inList = 'in your list already: call it directly';

/// `tool_search`: finds the tools that are not offered from the start.
final class ToolSearchTool extends Tool {
  ToolSearchTool(this._deferred, this._listed);

  static const int maxChars = 16000;

  final DeferredTools _deferred;
  final ListedTools _listed;

  /// The description names no tool, because it is part of the prompt that a
  /// provider caches: connecting a server must not change it.
  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'tool_search',
    description:
        'Find more tools. Only the most common ones are in your list; many '
        'others are loaded on demand: running shell commands in a Linux '
        'sandbox, HTTP requests, past conversations, routines, subagents, '
        'todo lists, sending messages, email, looking at images, managing '
        'skills, the functions of this phone such as calendar, contacts, '
        'location, camera and notifications, operating other apps on its '
        'screen where that is possible, and servers the user connected. '
        'Never say that you cannot do something before searching here. Send '
        'one query per capability, then load the schemas with tool_describe '
        'and run them with tool_call.',
    parameters: schema(
      {
        'queries': list(
          text(),
          'In English, one per capability: action and object, plus the app or '
          'server if you know it. An empty list shows all tools by name.',
        ),
        'limit': integer('Most matches per query (default 5).'),
      },
      required: ['queries'],
    ),
    toolset: 'discovery',
    isEager: true,
    isParallelSafe: true,
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.strings('queries').join(', '),
        explanation: say('Looks for a suitable tool.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final tools = await _deferred(context);
    final listed = _listed(context);
    if (tools.isEmpty && listed.isEmpty) {
      return const ToolResult(text: 'There are no other tools right now.');
    }
    final queries = arguments
        .strings('queries')
        .where((query) => query.trim().isNotEmpty)
        .take(10)
        .toList();
    if (queries.isEmpty) return ToolResult(text: _overview(tools));
    final limit = (arguments.integer('limit') ?? 5).clamp(1, 20);
    final out = StringBuffer();
    var isAnyMissing = false;
    for (final query in queries) {
      if (out.isNotEmpty) out.writeln();
      out.writeln('Matches for "${oneLine(query, 100)}":');
      final mine = rankTools(listed, query, limit: 3);
      final found = rankTools(tools, query, limit: limit);
      for (final tool in mine) {
        out.writeln('- ${tool.name}: $_inList.');
      }
      if (found.isEmpty) {
        isAnyMissing = true;
        if (mine.isEmpty) out.writeln('(none by these words)');
      }
      for (final tool in found) {
        out.writeln('- ${tool.name}: ${oneLine(tool.description, 300)}');
      }
    }
    if (isAnyMissing) {
      // The descriptions are English and the words of the user may not be. A
      // model that finds nothing says that it cannot do it.
      out.write(
        '\nYou may know it by another word. Look through the names before you '
        'say that there is none, or search again in English. '
        '${_overview(tools)}',
      );
    }
    out.write(
      '\nLoad the arguments with tool_describe, then run them with tool_call.',
    );
    return ToolResult(text: middleCut(out.toString(), maxChars));
  }

  static String _overview(List<ToolDescriptor> tools) {
    final byToolset = <String, List<String>>{};
    for (final tool in tools) {
      (byToolset[tool.toolset] ??= []).add(tool.name);
    }
    final out = StringBuffer('Tools that are loaded on demand:\n');
    for (final MapEntry(:key, :value) in byToolset.entries) {
      final names = safeHead(
        value.join(', '),
        max(400, 12000 ~/ byToolset.length),
      );
      out.writeln(
        '- $key (${value.length}): $names'
        '${names.length < value.join(', ').length ? ', …' : ''}',
      );
    }
    return middleCut(out.toString(), maxChars);
  }
}

/// `tool_describe`: the schemas of deferred tools.
final class ToolDescribeTool extends Tool implements PagesItsResults {
  ToolDescribeTool(this._deferred, this._listed);

  static const int _maxNames = 20;
  static const int _maxChars = 60000;

  final DeferredTools _deferred;
  final ListedTools _listed;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'tool_describe',
    description:
        'Load the full JSON schemas of tools found with tool_search. Needed '
        "before tool_call when you do not know a tool's arguments. Ask for all "
        'schemas you need in one call.',
    parameters: schema(
      {'names': list(text(), 'Exact tool names, as returned by tool_search.')},
      required: ['names'],
    ),
    toolset: 'discovery',
    isEager: true,
    isParallelSafe: true,
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.strings('names').join(', '),
        explanation: say('Reads how a tool is used.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final mine = {for (final tool in _listed(context)) tool.name: tool};
    final tools = {
      ...mine,
      for (final tool in await _deferred(context)) tool.name: tool,
    };
    final names = arguments.strings('names').toSet().take(_maxNames);
    if (names.isEmpty) {
      return const ToolResult.error(
        'Give at least one name.',
        wasExecuted: false,
      );
    }
    final found = <JsonMap>[];
    final missing = <String>[];
    final listed = <String>[];
    var size = 0;
    for (final name in names) {
      final tool = tools[name];
      if (tool == null) {
        final similar = rankTools(tools.values.toList(), name, limit: 3);
        missing.add(
          similar.isEmpty
              ? name
              : '$name (similar: ${similar.map((t) => t.name).join(', ')})',
        );
        continue;
      }
      final entry = <String, Object?>{
        'name': tool.name,
        'description': tool.description,
        'parameters': tool.parameters,
      };
      size += canonicalJson(entry).length;
      if (size > _maxChars && found.isNotEmpty) {
        missing.add('$name (too long for this answer; ask for it alone)');
        continue;
      }
      found.add(entry);
      if (mine.containsKey(name)) listed.add(name);
    }
    return ToolResult(
      text: canonicalJson({
        'tools': found,
        if (listed.isNotEmpty) 'in_your_list': listed,
        if (missing.isNotEmpty) 'not_found': missing,
      }),
      isError: found.isEmpty,
    );
  }
}

/// `tool_call`. The registry replaces a call of it by the calls it names, so
/// it never runs itself.
final class ToolCallTool extends Tool {
  const ToolCallTool();

  static final ToolDescriptor _descriptor = ToolDescriptor(
    name: 'tool_call',
    description:
        'Run tools found with tool_search. `calls` has one entry per call; put '
        'independent calls together, and the results come back in order. The '
        'arguments follow the schema from tool_describe, and approvals apply '
        'as usual.',
    parameters: schema(
      {
        'calls': list(
          object(
            {
              'name': text('Exact name of the tool.'),
              'arguments': object({}, description: 'Its arguments.'),
            },
            required: ['name', 'arguments'],
          ),
          'The calls to run.',
        ),
      },
      required: ['calls'],
    ),
    toolset: 'discovery',
    isEager: true,
  );

  @override
  ToolDescriptor get descriptor => _descriptor;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: say('Run a tool'),
        explanation: say('Runs a tool that is not in the main list.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async =>
      const ToolResult.error('No tool was named.', wasExecuted: false);
}
