import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/message_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

/// `session.transcript`: the bubbles of a conversation, page by page.
///
/// Read from the oldest on, a page always names where it stopped, so a client
/// polls for new messages with the last cursor. `reset` tells it to throw away
/// what it has, because the conversation was rewound behind its back.
void addTranscriptMethod(MethodTable table) => table.add(
  'session.transcript',
  required: {'session_id': Param.text},
  optional: {
    'subagent_id': Param.text,
    'cursor': Param.text,
    'limit': Param.whole,
    'order': Param.text,
    'inline_images': Param.flag,
  },
  handler: _transcript,
);

const int _maxRows = 500;
const int _maxCursor = 1024;

/// How far back the call of a tool result is looked for.
const int _callDistance = 64;

JsonMap _transcript(HermesCall call) {
  final limit = call.optWhole('limit') ?? 100;
  final order = call.optText('order') ?? 'oldest';
  if (limit < 1 ||
      limit > _maxRows ||
      !const {'oldest', 'latest'}.contains(order)) {
    throw invalidParams();
  }
  final asked = call.text('session_id');
  final subagent = call.optText('subagent_id');
  final session = subagent == null
      ? call.session()
      : _childOf(call, call.session(), subagent);
  final binding = [asked, subagent, order];
  final cursor = _Cursor.read(call.optText('cursor'), binding);
  final reader = _Reader(call.runtime, session.id, limit);
  // A rewind takes messages off the end. While the last one the client saw is
  // there, so are all before it.
  final holds = cursor?.messageId == null || reader.isShown(cursor!.messageId!);
  final isReset = cursor == null || !holds;
  final page = order == 'oldest'
      ? reader.after(isReset ? null : cursor.messageId)
      : reader.before(isReset ? null : cursor.messageId);
  return {
    'session_id': asked,
    'rows': [
      for (final row in page.rows) {...row, 'row_kind': 'message'},
    ],
    'next_cursor': page.edge == null && order == 'latest'
        ? null
        : _Cursor(page.edge).write(binding),
    'reset': isReset,
    if (subagent != null) ...{
      'subagent_id': subagent,
      'available': true,
      'running': session.isRunning,
      'child_session_id': session.id,
    },
  };
}

SessionRecord _childOf(HermesCall call, SessionRecord parent, String id) {
  final child = call.runtime.sessions.find(id);
  if (child == null || child.parentId != parent.id) throw notFound();
  return child;
}

/// The last message a client has, for a read it started.
final class _Cursor {
  const _Cursor(this.messageId);

  /// Null when there was none yet.
  final int? messageId;

  static _Cursor? read(String? text, List<String?> binding) {
    if (text == null) return null;
    if (text.length <= _maxCursor) {
      try {
        final held = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(text))),
        );
        if (held case ['f1', final a, final b, final c, final int? id]
            when a == binding[0] && b == binding[1] && c == binding[2]) {
          return _Cursor(id);
        }
      } on FormatException {
        // Refused below.
      }
    }
    throw invalidParams(field: 'cursor');
  }

  String write(List<String?> binding) => base64Url
      .encode(utf8.encode(jsonEncode(['f1', ...binding, messageId])))
      .replaceAll('=', '');
}

/// The rows of a page and the message a reader goes on from.
typedef _Page = ({List<JsonMap> rows, int? edge});

final class _Reader {
  const _Reader(this._runtime, this._sessionId, this._limit);

  final ClawRuntime _runtime;
  final String _sessionId;
  final int _limit;

  bool isShown(int messageId) {
    final message = _runtime.sessions.message(_sessionId, messageId);
    return message != null && (message.isActive || message.isCompacted);
  }

  /// Messages nobody is meant to see give no row, so it reads on until there
  /// is one or the conversation ends.
  _Page after(int? messageId) {
    var edge = messageId;
    while (true) {
      final page = _runtime.sessions.messages(
        _sessionId,
        MessageQuery(limit: _limit, afterId: edge, newestFirstPage: false),
      );
      if (page.messages.isEmpty) return (rows: const [], edge: edge);
      edge = page.messages.last.id;
      final rows = _rows(page.messages);
      if (rows.isNotEmpty || !page.hasMore) return (rows: rows, edge: edge);
    }
  }

  _Page before(int? messageId) {
    var edge = messageId;
    while (true) {
      final page = _runtime.sessions.messages(
        _sessionId,
        MessageQuery(limit: _limit, beforeId: edge),
      );
      if (page.messages.isEmpty) return (rows: const [], edge: null);
      edge = page.messages.first.id;
      final rows = _rows(page.messages);
      if (!page.hasMore) return (rows: rows, edge: null);
      if (rows.isNotEmpty) return (rows: rows, edge: edge);
    }
  }

  /// Tool results are drawn with their call, which can be on the page before.
  List<JsonMap> _rows(List<MessageRecord> messages) => displayRows(
    messages,
    earlier: messages.first.role == 'tool'
        ? _runtime.sessions
              .messages(
                _sessionId,
                MessageQuery(limit: _callDistance, beforeId: messages.first.id),
              )
              .messages
        : const [],
    providers: _runtime.models.providers,
    say: _runtime.say,
  );
}
