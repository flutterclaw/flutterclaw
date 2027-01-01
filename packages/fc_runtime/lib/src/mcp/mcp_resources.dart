import 'package:fc_core/fc_core.dart';

import '../tools/text_window.dart';
import 'mcp_client.dart';
import 'mcp_protocol.dart';
import 'mcp_tool.dart';

/// Reads what a server offers besides its tools: documents, tables, notes. Few
/// agents need more than one tool for that, so it also lists them.
///
/// It is described as the server would describe a tool of its own, and so goes
/// through the same rules, limits and permissions.
const McpToolDefinition readResource = McpToolDefinition({
  'name': 'read_resource',
  'description':
      'Reads a file or a document that this service offers or has linked to. '
      'Without a uri it lists what there is.',
  'inputSchema': {
    'type': 'object',
    'properties': {
      'uri': {
        'type': 'string',
        'description': 'Exactly as the service has named it.',
      },
    },
  },
  'annotations': {'readOnlyHint': true},
});

const int _maxPages = 10;
const int _maxListed = 500;

/// Whether a server with [capabilities] has anything for [readResource].
bool offersResources(JsonMap? capabilities) =>
    capabilities?['resources'] is Map;

/// Runs [readResource]. The result has the form of that of a tool.
Future<JsonMap> readResources(
  McpClient client,
  JsonMap arguments, {
  required CancelToken cancel,
  required Duration timeout,
}) async {
  final uri = arguments.text('uri');
  if (uri == null) return _listed(client, cancel);
  final result = await client.request(
    'resources/read',
    {'uri': uri},
    headers: {'Mcp-Name': encodeHeaderValue(uri)},
    cancel: cancel,
    timeout: timeout,
  );
  return {
    'content': [
      for (final resource in result.objects('contents'))
        {'type': 'resource', 'resource': resource},
    ],
  };
}

Future<JsonMap> _listed(McpClient client, CancelToken cancel) async {
  final found = <JsonMap>[];
  String? cursor;
  for (var page = 0; page < _maxPages && found.length < _maxListed; page++) {
    final result = await client.request('resources/list', {
      'cursor': ?cursor,
    }, cancel: cancel);
    found.addAll(result.objects('resources'));
    final next = result.text('nextCursor');
    if (next == null || next == cursor) {
      cursor = null;
      break;
    }
    cursor = next;
  }
  final hasMore = cursor != null || found.length > _maxListed;
  return {
    'content': [
      {
        'type': 'text',
        'text': canonicalJson({
          'resources': [
            for (final item in found.take(_maxListed))
              withoutNulls({
                'uri': item.str('uri'),
                'name': item.str('title') ?? item.str('name'),
                'description': switch (item.text('description')) {
                  final text? => oneLine(text, 200),
                  null => null,
                },
                'mimeType': item.str('mimeType'),
                'size': item.integer('size'),
              }),
          ],
          if (hasMore) 'more': 'There are more than these.',
        }),
      },
    ],
  };
}
