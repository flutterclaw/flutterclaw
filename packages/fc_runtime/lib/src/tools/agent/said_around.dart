import '../../api/session.dart';
import '../../engine/texts.dart' show DisplayKind;
import '../../kernel/kernel.dart';
import '../text_window.dart';
import 'said_text.dart';

/// [size] messages on each side of [messageId], and itself.
List<MessageRecord> saidAround(
  Kernel kernel,
  String sessionId,
  int messageId, {
  required int size,
  required Set<String> roles,
}) {
  final center = kernel.store.messages.find(sessionId, messageId);
  if (center == null || !(center.isActive || center.isCompacted)) {
    return const [];
  }
  List<MessageRecord> next({int? beforeId, int? afterId}) => kernel.sessions
      .messages(
        sessionId,
        MessageQuery(
          beforeId: beforeId,
          afterId: afterId,
          limit: size,
          roles: roles,
          onlySaid: true,
        ),
      )
      .messages;
  return [
    ...next(beforeId: messageId),
    if (roles.contains(center.role) && center.displayKind != DisplayKind.hidden)
      center,
    ...next(afterId: messageId),
  ];
}

const int _mostLater = 6;
const int _maxChars = 300;

/// What people wrote in [session] after the message [afterId], one line each:
/// "actually, the other one" changes a decision and has none of the words by
/// which it was found. With [onlyReplaced] what the model still sees is left out.
List<String> saidLater(
  Kernel kernel,
  SaidText said,
  SessionRecord session, {
  required int afterId,
  required bool onlyReplaced,
}) {
  final page = kernel.sessions.messages(
    session.id,
    MessageQuery(
      afterId: afterId,
      // Some to spare, for the summaries among them.
      limit: 2 * _mostLater,
      roles: const {'user'},
      onlySaid: true,
    ),
  );
  final later = [
    for (final message in page.messages)
      if (message.displayKind != DisplayKind.compaction &&
          !(onlyReplaced && message.isActive))
        message,
  ];
  return [
    for (final message in later.take(_mostLater))
      '   later ${oneLine(said.lineOf(session, message), _maxChars)}',
    if (later.length > _mostLater)
      '   later more from #${later[_mostLater].id} on',
  ];
}
