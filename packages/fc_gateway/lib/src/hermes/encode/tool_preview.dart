import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'message_rows.dart';

/// Results that clients draw as something else than text, so they need all of
/// it. The names are those that Hermes keeps whole.
const Set<String> _cards = {
  'edit_file',
  'patch',
  'write_file',
  'clarify',
  'todo',
  'todo_list',
  'image_generate',
  'delegate_task',
  'manage_connections',
  'setup_mcp',
  'manage_catalog',
  'set_theme',
  'setup_beat',
  'tool_call',
  'message_agent',
  'text_to_speech',
  'browser_take_screenshot',
  'vision_analyze',
  'web_search',
};

/// What its row has instead when a client asked for only the first [chars]
/// characters of long results: these, and how much there is. The client reads
/// the message by its number when somebody wants to see all of it. Null when
/// [message] stays whole.
JsonMap? toolPreview(MessageRecord message, int chars) {
  final content = messageText(message);
  final isLongResult =
      message.role == 'tool' &&
      content.length > chars &&
      message.media.isEmpty &&
      !_cards.contains(message.toolName ?? 'tool_call') &&
      !content.contains('MEDIA:');
  if (!isLongResult) return null;
  final count = content.runes.length;
  if (count <= chars) return null;
  return {
    'content': String.fromCharCodes(content.runes.take(chars)),
    'content_truncated': true,
    'content_bytes': utf8.encode(content).length,
    'content_chars': count,
  };
}
