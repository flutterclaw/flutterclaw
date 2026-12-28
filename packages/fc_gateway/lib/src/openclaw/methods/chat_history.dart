import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/messages.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/session_book.dart';
import 'catalog_skills.dart';

/// Reads pages of transcripts.
final class ChatHistory {
  const ChatHistory(this._hub);

  final OpenClawHub _hub;

  static const int _defaultLimit = 200;
  static const int _maxLimit = 1000;
  static const int _defaultBytes = 512 << 10;
  static const int _maxBytes = 6 << 20;

  ClawRuntime get _runtime => _hub.context.runtime;

  /// The newest page and the commands [reader] may give, without which the
  /// Control UI asks for them.
  JsonMap startup(
    Params params,
    SessionTarget target, {
    required String rawKey,
    required Principal reader,
  }) => {
    ...page(params, target, rawKey: rawKey),
    'metadata': {'commands': commandRowsFor(_runtime, reader, target.agentId)},
  };

  /// The newest page, or the one that ends `offset` messages earlier. [rawKey]
  /// is the key as the client wrote it, which it compares with the answer.
  JsonMap page(Params params, SessionTarget target, {required String rawKey}) {
    final limit =
        params.integer('limit', min: 1, max: _maxLimit) ?? _defaultLimit;
    final offset = params.integer('offset', min: 0) ?? 0;
    final maxBytes = min(
      params.integer('maxBytes', min: 1024) ?? _defaultBytes,
      _maxBytes,
    );
    const usual = TextLimits();
    final limits = TextLimits(
      text: params.integer('maxChars', min: 1, max: 500000) ?? usual.text,
      toolResult:
          params.integer('toolResultMaxChars', min: 1, max: 500000) ??
          usual.toolResult,
    );
    final rows = _hub.relay.rows;
    final session = _sessionOf(params, target);
    if (session == null) {
      return {
        'sessionKey': rawKey,
        'messages': const <Object>[],
        'hasMore': false,
        'totalMessages': 0,
        'thinkingLevel': rows.emptyRow(target)['thinkingLevel'],
        'defaults': rows.defaults(target.agentId),
        'sessionInfo': {...rows.emptyRow(target), 'activeLeafEntryId': null},
      };
    }
    final page = _runtime.sessions.messages(
      session.id,
      MessageQuery(limit: limit, offset: offset),
    );
    final (messages, taken) = _fitting(
      page.messages,
      lastSeq: page.total - offset,
      maxBytes: maxBytes,
      limits: limits,
    );
    final hasMore = page.hasMore || taken < page.messages.length;
    final info = rows.row(session);
    final live = offset == 0 ? _hub.relay.liveIn(session.id) : null;
    return {
      'sessionKey': rawKey,
      'sessionId': session.id,
      'messages': messages,
      'thinkingLevel': info['thinkingLevel'],
      'hasMore': hasMore,
      if (hasMore) 'nextOffset': offset + taken,
      'totalMessages': page.total,
      'inFlightRun': ?live?.inFlight(),
      'defaults': rows.defaults(target.agentId),
      'sessionInfo': {
        ...info,
        if (offset == 0)
          'activeLeafEntryId': page.messages.isEmpty
              ? null
              : '${page.messages.last.id}',
      },
    };
  }

  /// A message in full, for clients that got it shortened.
  JsonMap message(Params params, SessionTarget target) {
    final session = _sessionOf(params, target);
    final id = int.tryParse(params.requireStr('messageId'));
    final message = session == null || id == null
        ? null
        : _runtime.sessions.message(session.id, id);
    if (message == null || !message.isActive || !isShown(message)) {
      return const {'ok': false, 'unavailableReason': 'not_found'};
    }
    final maxChars =
        params.integer('maxChars', min: 1, max: 8000000) ?? 8000000;
    final after = _runtime.sessions.messages(
      session!.id,
      MessageQuery(afterId: id, newestFirstPage: false, limit: _maxLimit),
    );
    return {
      'ok': true,
      'message': transcriptRow(
        message,
        // Far back, counting costs too much; the page the client has it from
        // said the position.
        seq: after.hasMore ? null : after.total - after.messages.length,
        runId: null,
        scrub: _hub.relay.scrub,
        limits: TextLimits(text: maxChars, toolResult: maxChars),
      ),
    };
  }

  /// The conversation under the key, or an earlier one that was reset, when the
  /// client asks for it by id.
  SessionRecord? _sessionOf(Params params, SessionTarget target) {
    final wanted = params.str('sessionId', min: 1);
    if (wanted == null || wanted == target.record?.id) return target.record;
    final other = _runtime.sessions.find(wanted);
    if (other == null || _hub.relay.book.keyOf(other) != target.key) {
      throw const OpenClawError.invalid(
        'The destination session changed. Resolve it again before sending.',
        details: {'reason': 'session-incarnation-changed'},
      );
    }
    return other;
  }

  /// As many of the newest [messages] as [maxBytes] allow, but at least one,
  /// and how many of them were used, counting those that are not shown.
  (List<JsonMap>, int) _fitting(
    List<MessageRecord> messages, {
    required int lastSeq,
    required int maxBytes,
    required TextLimits limits,
  }) {
    final runs = <String?>[];
    String? run;
    for (final message in messages) {
      if (startsRun(message)) run = message.submissionId;
      runs.add(run);
    }
    final rows = <JsonMap>[];
    var bytes = 0;
    var taken = 0;
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      if (isShown(message)) {
        final row = transcriptRow(
          message,
          seq: lastSeq - taken,
          runId: runs[i],
          scrub: _hub.relay.scrub,
          limits: limits,
        );
        bytes += jsonEncode(row).length;
        if (rows.isNotEmpty && bytes > maxBytes) break;
        rows.add(row);
      }
      taken++;
    }
    return (rows.reversed.toList(), taken);
  }
}
