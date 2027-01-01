import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'mcp_catalog.dart';
import 'mcp_client.dart';
import 'mcp_protocol.dart';
import 'mcp_tool.dart';

final Logger _log = Logger('fc.mcp');

const Duration _defaultTtl = Duration(minutes: 15);
const int _maxTools = 400;
const int _maxPages = 40;

/// Asks a server for its tools, page by page.
Future<StoredTools> listTools(
  McpClient client, {
  required String identity,
  required String name,
  required DateTime now,
  required CancelToken cancel,
}) async {
  final tools = <McpToolDefinition>[];
  final seen = <String>{};
  var ttl = _defaultTtl;
  String? cursor;
  for (var page = 0; page < _maxPages; page++) {
    final result = await client.request('tools/list', {
      'cursor': ?cursor,
    }, cancel: cancel);
    for (final json in result.objects('tools')) {
      final tool = McpToolDefinition(json);
      if (!tool.isUsable ||
          headerParameters(tool.schema) == null ||
          !seen.add(tool.name)) {
        _log.info('$name offers a tool that cannot be used');
        continue;
      }
      if (tools.length < _maxTools) tools.add(tool);
    }
    if (result.integer('ttlMs') case final milliseconds?) {
      ttl = Duration(
        milliseconds: milliseconds.clamp(
          const Duration(minutes: 1).inMilliseconds,
          const Duration(days: 1).inMilliseconds,
        ),
      );
    }
    final next = result.text('nextCursor');
    if (next == null || next == cursor || tools.length >= _maxTools) break;
    cursor = next;
  }
  return StoredTools(
    identity: identity,
    tools: tools,
    hasResources: client.hasResources,
    listedAt: now,
    ttl: ttl,
  );
}
