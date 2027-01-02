import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../api/tool.dart';
import '../tools/addresses/command_requests.dart' show addressesIn;
import '../tools/pipeline/json_limits.dart';
import '../tools/pipeline/shown_text.dart';
import '../tools/pipeline/untrusted.dart';
import '../tools/text_window.dart';
import '../tools/tool_failure.dart';
import '../tools/tool_traits.dart';
import 'mcp_protocol.dart';
import 'mcp_results.dart';

/// Calls a tool of a server by the name the server gave it.
typedef McpCall = Future<JsonMap> Function(
  JsonMap arguments, {
  required CancelToken cancel,
  void Function(JsonMap progress)? onProgress,
});

/// What a server says about one of its tools.
final class McpToolDefinition {
  const McpToolDefinition(this.json);

  final JsonMap json;

  static const int _maxNameLength = 200;
  static const int _maxLength = 60000;
  static const int _maxDepth = 40;

  String get name => json.str('name') ?? '';

  /// Whether the definition is fit for use. It goes to the model as a whole,
  /// and into requests for approval, so its size and its name have limits.
  bool get isUsable =>
      name.trim().isNotEmpty &&
      name.length <= _maxNameLength &&
      withVisibleControls(name) == name &&
      !name.contains(RegExp(r'[\n\t]')) &&
      jsonProblem(json, maxDepth: _maxDepth) == null &&
      canonicalJson(json).length <= _maxLength;

  JsonMap get schema => json.object('inputSchema') ?? const {};

  /// Changes whenever the server describes the tool differently, so that an old
  /// permission does not cover what the tool has become.
  ///
  /// The same goes for [origin], which says whose tool it is.
  String fingerprintAt(String origin) => sha256
      .convert(utf8.encode(canonicalJson([origin, json])))
      .toString()
      .substring(0, 12);
}

/// Makes a tool of a server available to the agent.
final class McpTool extends Tool
    implements UsesOwnerAccount, HasChangingDefinition, OpensAddresses {
  McpTool({
    required String name,
    required this.server,
    required this.title,
    required this.origin,
    required this.definition,
    required this._results,
    required this._call,
  }) : descriptor = _describeTool(name, server, title, definition);

  static const Duration _timeout = Duration(minutes: 5);

  /// Some services explain a language of their own there. It is read when the
  /// agent asks for this tool, and costs nothing before.
  static const int _maxDescription = 20000;

  final String server;

  /// `McpServer.title` of the server.
  final String? title;

  /// `McpSettings.originOf` the server.
  final String origin;
  final McpToolDefinition definition;
  final McpResults _results;
  final McpCall _call;

  /// The tool its results name for what they only link to.
  String? get reader => _results.reader;

  @override
  final ToolDescriptor descriptor;

  @override
  late final String definitionScope =
      'mcp:$server:${definition.name}:${definition.fingerprintAt(origin)}';

  /// What the server does with an address nobody but the server knows, so each
  /// one may be opened.
  @override
  List<WebRequest> requestsOf(JsonMap arguments) => addressesIn(arguments);

  static ToolDescriptor _describeTool(
    String name,
    String server,
    String? serverTitle,
    McpToolDefinition definition,
  ) {
    final hints = definition.json.object('annotations') ?? const {};
    final title = definition.json.str('title') ?? hints.str('title');
    final description = neutralizeMarkers(
      definition.json.str('description') ?? '',
    ).trim();
    return ToolDescriptor(
      name: name,
      description: _cut(
        [
          // The agent hears of the server by this name too.
          ?serverTitle,
          if (title != null) neutralizeMarkers(oneLine(title, 100)),
          description.isEmpty ? 'A tool of the server $server.' : description,
        ].join(': '),
      ),
      parameters: _cleanSchema(definition.schema),
      toolset: 'mcp-$server',
      // The user added the server, so its hints are believed, but without one
      // the careful answer is right.
      risk: hints['readOnlyHint'] == true
          ? ToolRisk.read
          : hints['destructiveHint'] == true
          ? ToolRisk.control
          : ToolRisk.outbound,
      hasUntrustedOutput: true,
      isParallelSafe: hints['readOnlyHint'] == true,
      timeout: _timeout,
    );
  }

  static JsonMap _cleanSchema(JsonMap schema) => {
    ...asJsonMap(_cleaned(schema, 0)) ?? const {},
    'type': 'object',
    if (schema.object('properties') == null)
      'properties': const <String, Object?>{},
  };

  static String _cut(String text) => text.length <= _maxDescription
      ? text
      : '${safeHead(text, _maxDescription)} [cut]';

  /// Descriptions inside a schema reach the model too. Only what is [prose] may
  /// be cut: half a value or a pattern is a wrong one.
  static Object? _cleaned(Object? node, int depth, {bool prose = false}) {
    if (depth > 32) return null;
    return switch (node) {
      final String text when prose => _cut(neutralizeMarkers(text)),
      final String text => neutralizeMarkers(text),
      final List<Object?> list => [
        for (final item in list) _cleaned(item, depth + 1),
      ],
      final Map<Object?, Object?> map => <String, Object?>{
        for (final MapEntry(:key, :value) in map.entries)
          '$key': _cleaned(
            value,
            depth + 1,
            prose: key == 'description' || key == 'title',
          ),
      },
      _ => node,
    };
  }

  @override
  ToolActionSummary describe(
    JsonMap arguments,
    Phrases say,
  ) => ToolActionSummary(
    action:
        '${definition.name}\n'
        '${middleCut(const JsonEncoder.withIndent('  ').convert(arguments), 6000, say: say)}',
    explanation: say('Uses a tool of the server {name}.', {
      'name': title ?? server,
    }),
    scope: definitionScope,
    scopeLabel: say('{tool} on {server}', {
      'tool': definition.name,
      'server': title ?? server,
    }),
    facts: ActionFacts(
      operation: arguments.str('action'),
      runsOn: title ?? server,
    ),
  );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final JsonMap result;
    try {
      result = await _call(
        arguments,
        cancel: context.cancel,
        onProgress: context.onProgress == null
            ? null
            : (progress) => context.onProgress!(_progressOf(progress)),
      );
    } on McpException catch (error) {
      final message = neutralizeMarkers(error.message);
      final hasEffects = descriptor.risk.hasEffects;
      throw ToolFailure(
        hasEffects && !error.wasExecuted
            ? 'The call was not carried out. $message'
            : message,
        wasExecuted: error.wasExecuted,
        // What only reads may simply be called again.
        isUnknown: hasEffects && error.isUnknown,
        quotesOthers: error.quotesServer,
      );
    }
    return _results.read(result, context);
  }

  static ToolProgress _progressOf(JsonMap progress) {
    final done = progress.number('progress');
    final total = progress.number('total');
    return ToolProgress(
      message: switch (progress.str('message')) {
        final text? => oneLine(neutralizeMarkers(text), 300),
        null => null,
      },
      fraction: done == null || total == null || total <= 0
          ? null
          : (done / total).clamp(0, 1).toDouble(),
    );
  }
}
