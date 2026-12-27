import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'path_scrubber.dart';
import 'session_access.dart';
import 'session_rows.dart';

/// The messages of a session of `/api/sessions`.
final class SessionHistoryRoutes {
  SessionHistoryRoutes(this._runtime, this._access)
    : _scrub = PathScrubber(_runtime);

  final ClawRuntime _runtime;
  final SessionAccess _access;
  final PathScrubber _scrub;

  void register(ApiRoutes routes) {
    routes
      ..get('/api/sessions/{id}/messages', _messages)
      ..get('/api/sessions/{id}/messages/{message}', _message);
  }

  SessionRecord _require(ApiCall call) =>
      _access.require(call.arg('id'), by: call.by, agentId: call.agent.id);

  HttpReply _messages(ApiCall call) {
    final session = _require(call);
    final query = call.request.query;
    final limit = _nonNegative(query['limit'], otherwise: 500).clamp(1, 500);
    final offset = _nonNegative(query['offset'], otherwise: 0);
    final order = (query['order'] ?? '').isEmpty ? 'latest' : query['order']!;
    if (order != 'oldest' && order != 'latest') {
      throw const ApiError(
        400,
        'order must be one of: oldest, latest',
        code: 'invalid_pagination',
      );
    }
    final preview = _previewChars(query['tool_preview_chars']);
    final cursor = query['before_cursor'];
    int? before;
    if (cursor != null) {
      before = int.tryParse(cursor);
      if (before == null || order == 'oldest' || offset > 0) {
        throw const ApiError(
          400,
          'before_cursor cannot be used with this request',
          code: 'invalid_pagination',
        );
      }
    }
    final page = _runtime.sessions.messages(
      _runtime.sessions.resolve(session.id),
      MessageQuery(
        limit: limit,
        offset: offset,
        beforeId: before,
        newestFirstPage: order == 'latest',
        includeCompacted: coerceBool(query['include_compacted']),
      ),
    );
    final rows = [
      for (final message in page.messages)
        if (message.displayKind != 'hidden')
          messageRow(message, _scrub, previewChars: preview),
    ];
    return HttpReply.json({
      'object': 'list',
      'session_id': session.id,
      'data': rows,
      'pagination': {
        'limit': limit,
        'offset': offset,
        'order': order,
        'returned': rows.length,
        'has_more': page.hasMore,
        if (order == 'latest')
          'next_cursor': page.hasMore && page.messages.isNotEmpty
              ? '${page.messages.first.id}'
              : null,
      },
    });
  }

  HttpReply _message(ApiCall call) {
    final session = _require(call);
    final id = int.tryParse(call.arg('message'));
    final message = id == null
        ? null
        : _runtime.sessions.message(_runtime.sessions.resolve(session.id), id);
    if (message == null || message.displayKind == 'hidden') {
      throw const ApiError(404, 'Message not found', code: 'message_not_found');
    }
    return HttpReply.json({
      'object': 'hermes.message',
      'session_id': session.id,
      'data': messageRow(message, _scrub),
    });
  }

  /// A page parameter of the messages, where a negative one is an error.
  static int _nonNegative(String? text, {required int otherwise}) {
    if (text == null || text.isEmpty) return otherwise;
    final value = int.tryParse(text);
    if (value == null || value < 0) {
      throw const ApiError(
        400,
        'limit and offset must be non-negative integers',
        code: 'invalid_pagination',
      );
    }
    return value;
  }

  static int? _previewChars(String? text) {
    if (text == null) return null;
    final value = int.tryParse(text);
    if (value == null || value < 1 || value > 65536) {
      throw const ApiError(
        400,
        'tool_preview_chars must be an integer between 1 and 65536',
        code: 'invalid_pagination',
      );
    }
    return value;
  }
}
