import 'dart:math';

import '../../api/runtime.dart';
import '../../api/session.dart';
import '../../tools/pipeline/untrusted.dart';
import '../../tools/text_window.dart';

/// A side question should stay cheap, so it does not get a long conversation
/// whole. What tools returned may not crowd out what was said.
const int _room = 24000;
const int _roomForResults = _room ~/ 2;
const int _maxResult = 2000;
const int _maxMessages = 200;

/// Less than this of a message helps nobody.
const int _least = 400;

/// What a question on the side of [sessionId] is asked with: the end of the
/// conversation, and what to say when the answer is not in it.
///
/// What the tools of the agent returned is in it, so it is for somebody who has
/// this chat with the agent, and not for everybody in a group.
String sideContext(SessionService sessions, String sessionId) {
  final page = sessions.messages(
    sessionId,
    const MessageQuery(limit: _maxMessages),
  );
  final said = <String>[];
  var isWhole = !page.hasMore;
  var room = _room;
  var roomForResults = _roomForResults;
  for (final message in page.messages.reversed) {
    final isResult = message.role == 'tool';
    final text = _textOf(message);
    // What an agent asked of its tools, and files, are not shown.
    if (message.toolCalls.isNotEmpty || message.media.isNotEmpty) {
      isWhole = false;
    }
    if (text.isEmpty) continue;
    if (isResult) {
      final result = _resultOf(message, text);
      if (result.length > min(room, roomForResults)) {
        isWhole = false;
        continue;
      }
      if (text.length > _maxResult) isWhole = false;
      said.add(result);
      room -= result.length;
      roomForResults -= result.length;
      continue;
    }
    final who = message.role == 'user' ? 'User' : 'You';
    if (text.length <= room) {
      said.add('$who: $text');
      room -= text.length;
      continue;
    }
    isWhole = false;
    if (room >= _least) said.add('$who: ${middleCut(text, room)}');
    break;
  }
  final conversation = said.isEmpty
      ? '(nothing yet)'
      : said.reversed.join('\n\n');
  return '<conversation>\n$conversation\n</conversation>\n\n'
      '${isWhole ? _ifWhole : _ifPart}';
}

const String _ifWhole =
    'If the conversation does not say it, tell the user so.';
const String _ifPart =
    'You see only a part of the conversation. If the answer is not in it, do '
    'not say that it was never said: say that you do not see it here, and that '
    'the user can ask in the chat itself.';

/// What [message] adds to the conversation, or nothing for what is no part of
/// it.
String _textOf(MessageRecord message) => switch (message.role) {
  'tool' => message.text.trim(),
  'user' || 'assistant'
      when const {null, 'steer'}.contains(message.displayKind) =>
    (message.displayText ?? message.text).trim(),
  _ => '',
};

/// A result is the text of others here, whatever tool it came from.
String _resultOf(MessageRecord message, String text) => wrapUntrusted(
  middleCut(text, _maxResult),
  source: message.toolName ?? 'tool',
);
