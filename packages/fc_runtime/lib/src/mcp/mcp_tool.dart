import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../tools/addresses/command_requests.dart' show addressesIn;
import '../tools/files/content_type.dart';
import '../tools/pipeline/json_limits.dart';
import '../tools/pipeline/shown_text.dart';
import '../tools/pipeline/untrusted.dart';
import '../tools/text_window.dart';
import '../tools/tool_failure.dart';
import '../tools/tool_traits.dart';
import 'mcp_protocol.dart';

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
    required this._kernel,
    required this._call,
  }) : descriptor = _describeTool(name, server, title, definition);

  static const Duration _timeout = Duration(minutes: 5);
  static const int _maxDescription = 2000;
  static const int _maxMediaBytes = 15 * 1024 * 1024;

  final String server;

  /// `McpServer.title` of the server.
  final String? title;

  /// `McpSettings.originOf` the server.
  final String origin;
  final McpToolDefinition definition;
  final Kernel _kernel;
  final McpCall _call;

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
      description: safeHead(
        [
          // The agent hears of the server by this name too.
          ?serverTitle,
          if (title != null) neutralizeMarkers(oneLine(title, 100)),
          description.isEmpty ? 'A tool of the server $server.' : description,
        ].join(': '),
        _maxDescription,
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

  /// Descriptions inside a schema reach the model too.
  static Object? _cleaned(Object? node, int depth) {
    if (depth > 32) return null;
    return switch (node) {
      final String text => safeHead(neutralizeMarkers(text), _maxDescription),
      final List<Object?> list => [
        for (final item in list) _cleaned(item, depth + 1),
      ],
      final Map<Object?, Object?> map => <String, Object?>{
        for (final MapEntry(:key, :value) in map.entries)
          '$key': _cleaned(value, depth + 1),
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
      throw ToolFailure(
        neutralizeMarkers(error.message),
        wasExecuted: error.wasExecuted,
        quotesOthers: error.quotesServer,
      );
    }
    return _convert(result, context.say);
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

  Future<ToolResult> _convert(JsonMap result, Phrases say) async {
    final texts = <String>[];
    final media = <MediaPart>[];
    for (final block in result.objects('content')) {
      final kind = block.str('type');
      final resource = block.object('resource');
      switch (kind) {
        case 'text':
          texts.add(block.str('text') ?? '');
        case 'image' || 'audio':
          final part = await _store(
            block.str('data') ?? '',
            block.str('mimeType') ?? '',
            isImage: kind == 'image',
          );
          if (part == null) {
            texts.add('[The server sent $kind data that cannot be read.]');
          } else {
            media.add(part);
          }
        case 'resource' when resource != null:
          texts.add(
            resource.str('text') ??
                '[A file: ${resource.str('uri') ?? 'unnamed'}, '
                    '${resource.str('mimeType') ?? 'unknown type'}]',
          );
        case 'resource_link':
          texts.add(
            '[A file on the server: ${block.str('name') ?? ''} '
            '${block.str('uri') ?? ''}]',
          );
        default:
          texts.add(
            '[The server sent "$kind" content, which is not supported.]',
          );
      }
    }
    final structured = result['structuredContent'];
    final text = texts.join('\n\n').trim();
    return ToolResult(
      text: text.isEmpty && structured != null ? jsonEncode(structured) : text,
      isError: result.flag('isError'),
      media: media,
      summary: result.flag('isError') ? say('Failed') : null,
      data: asJsonMap(structured) ?? const {},
    );
  }

  Future<MediaPart?> _store(
    String data,
    String mimeType, {
    required bool isImage,
  }) async {
    if (data.length > _maxMediaBytes * 4 ~/ 3) return null;
    final List<int> bytes;
    try {
      bytes = base64.decode(
        base64.normalize(data.replaceAll(RegExp(r'\s'), '')),
      );
    } on FormatException {
      return null;
    }
    // What the bytes are counts, not what the server calls them.
    final type = isImage ? sniffImage(bytes) : mimeType;
    if (type == null || (!isImage && !type.startsWith('audio/'))) return null;
    final attachment = await _kernel.media.import(
      Stream.value(bytes),
      name: '$server ${isImage ? 'image' : 'audio'}',
      mimeType: type,
    );
    return MediaPart(
      mimeType: type,
      blob: attachment.blob,
      name: attachment.name,
    );
  }
}
