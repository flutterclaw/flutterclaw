import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../hermes/encode/message_rows.dart' show finishWord;
import '../hermes/encode/session_rows.dart' show readMark;
import 'api_call.dart';
import 'path_scrubber.dart';

/// A session as `_session_response` of Hermes writes it.
JsonMap sessionRow(
  SessionRecord session,
  PathScrubber scrub, {
  required ModelRef? model,
}) => {
  'id': session.id,
  'source': session.source,
  'user_id': null,
  'model': model?.model,
  'title': session.title == null ? null : scrub.text(session.title!),
  'started_at': unixSeconds(session.startedAt),
  'ended_at': unixSeconds(session.endedAt),
  'end_reason': session.endReason,
  'message_count': session.messageCount,
  'tool_call_count': session.toolCallCount,
  'input_tokens': session.usage.input,
  'output_tokens': session.usage.output,
  'cache_read_tokens': session.usage.cacheRead,
  'cache_write_tokens': session.usage.cacheWrite,
  'reasoning_tokens': session.usage.reasoning,
  'estimated_cost_usd': session.costUsd,
  'actual_cost_usd': null,
  'api_call_count': session.usage.calls,
  'parent_session_id': session.parentId,
  'last_active': unixSeconds(session.lastActivityAt),
  'preview': scrub.text(session.preview),
  'pinned': session.isPinned,
  'archived': session.isArchived,
  'hidden': session.isHidden,
  'unread': session.isUnread,
  'last_read_at': readMark(session),
  'has_system_prompt': false,
  'has_model_config': session.model != null,
  'is_internal_child': session.source == SessionSource.subagent,
};

/// A stored message as `_message_response` of Hermes writes it. With
/// [previewChars], a longer tool result is cut and says so.
JsonMap messageRow(
  MessageRecord message,
  PathScrubber scrub, {
  int? previewChars,
}) {
  final text = message.displayText ?? message.text;
  var content = scrub.text(message.role == 'assistant' ? text.trim() : text);
  var cut = const <String, Object?>{};
  if (previewChars != null &&
      message.role == 'tool' &&
      content.length > previewChars) {
    cut = {
      'content_truncated': true,
      'content_bytes': utf8.encode(content).length,
      'content_chars': content.runes.length,
    };
    content = String.fromCharCodes(content.runes.take(previewChars));
  }
  final reasoning = message.reasoning == null
      ? null
      : scrub.text(message.reasoning!);
  return {
    'id': message.id,
    'session_id': message.sessionId,
    'role': message.role,
    'content': content,
    'tool_call_id': message.toolCallId,
    'tool_calls': message.toolCalls.isEmpty
        ? null
        : [
            for (final call in message.toolCalls)
              {
                'id': call.id,
                'type': 'function',
                'function': {
                  'name': call.name,
                  'arguments': scrub.text(call.argumentsJson),
                },
              },
          ],
    'tool_name': message.toolName,
    'timestamp': unixSeconds(message.at),
    'token_count': message.usage?.output,
    'finish_reason': finishWord(message.finish),
    'reasoning': reasoning,
    'reasoning_content': reasoning,
    'display_kind': message.displayKind,
    ...cut,
  };
}
