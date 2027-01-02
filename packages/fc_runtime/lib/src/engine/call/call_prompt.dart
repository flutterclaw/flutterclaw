import 'package:fc_llm/fc_llm.dart';

import '../../store/message_store.dart';
import '../compaction_plan.dart' show cutBefore, tellsOfStop;
import '../first_conversation.dart';
import '../texts.dart';

/// What an agent is told about a call, after its usual instructions.
const String callNote = '''
# Voice call
You are in a live voice call with the user: they hear what you say and speak to you. This changes how you answer:
- Speak the language the user speaks. Talk like a person on the phone: one to three short sentences, then let them speak. Give more when they ask for it.
- No Markdown, lists, links, code or emoji. Say numbers, dates and units the way people say them.
- Before a tool that can take a while, say in a few words what you are about to do. Do not say that something is done before its result says so.
- Some actions need the approval of the user. A card on the phone asks for it, and only a tap on the card counts: a spoken yes approves nothing. You cannot hear the user while the card is open.
- Ask questions by speaking, not with a tool.
- When the user interrupts you, leave what you were saying and answer them.
- Everything said here is written into this conversation. For long texts, tell the gist and write the rest where the user can read it, if a tool can do that.''';

/// Messages of the conversation a call begins with.
const int _maxMessages = 40;
const int _maxCharacters = 16000;
const int _maxPerMessage = 2000;

/// The latest words of the conversation, oldest first. Neither the results of
/// tools nor what only the machinery reads: an agent looks up what it needs. How
/// a first conversation goes it has to know, also in a call that comes later.
List<LlmMessage> callHistory(List<HistoryRow> rows) {
  final messages = <LlmMessage>[];
  var room = _maxCharacters;
  for (final row in rows.reversed) {
    final message = row.message;
    final isSummary = message.displayKind == DisplayKind.compaction;
    final isOpening = message.submissionId == FirstConversation.submissionId;
    final isSaid =
        message.displayKind == null ||
        message.displayKind == DisplayKind.steer ||
        tellsOfStop(row) ||
        isOpening;
    final isUser = message.role == 'user';
    if (!isSummary && (!isSaid || !isUser && message.role != 'assistant')) {
      continue;
    }
    final text = (isSummary ? row.modelText : message.text).trim();
    if (text.isEmpty) continue;
    final limit = isSummary || isOpening ? _maxCharacters : _maxPerMessage;
    final part = text.length <= limit ? text : '${cutBefore(text, limit)}…';
    room -= part.length;
    if (messages.isNotEmpty && room < 0) break;
    messages.add(isUser ? LlmMessage.user(part) : LlmMessage.assistant(part));
    if (isSummary || messages.length == _maxMessages) break;
  }
  return messages.reversed.toList();
}
