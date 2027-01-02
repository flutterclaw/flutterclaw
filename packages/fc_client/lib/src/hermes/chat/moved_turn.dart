import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';

/// Where the machine answers what was said here last, if that is another chat.
///
/// Somebody can answer what a routine has written. The routine has its chat for
/// itself, so a Hermes server goes on in a new one. Only the app in which that
/// was typed follows, and not every other one that shows the chat.
final class MovedTurn {
  final Set<String> _said = {};
  bool _isOwn = false;

  /// See [ChatDetails.continuesIn].
  ChatRef? target;

  /// The message [id] was said here.
  void said(String id) {
    _said.add(id);
    target = null;
  }

  /// Takes [event] of the chat [from]. Returns whether [target] is another one.
  bool take(HermesEvent event, ChatRef from) {
    switch (event) {
      case MessageStartEvent(:final submissionId):
        _isOwn = _said.remove(submissionId);
      case MessageCompleteEvent(:final continuedSessionId):
        final isOwn = _isOwn;
        _isOwn = false;
        if (!isOwn || continuedSessionId == null) return false;
        target = ChatRef(
          machineId: from.machineId,
          agentId: from.agentId,
          chatId: continuedSessionId,
        );
        return true;
      default:
    }
    return false;
  }
}
