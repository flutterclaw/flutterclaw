import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show
        Ask,
        ChatMessage,
        ChatRef,
        LinkBlocked,
        Machine,
        NotSent,
        Queued,
        Sent,
        Uncertain,
        UserMessage;

import '../../app/state/joined_drafts.dart';

/// Brings what was chosen or typed in a notification to a machine, which often
/// has to be reached first.
final class AnswerDelivery {
  /// Nothing waits any longer once [closed] completes.
  const AnswerDelivery({required this._closed});

  /// How long a machine may take to be reached.
  static const Duration patience = Duration(seconds: 20);

  /// A machine that was just reached tells right away what is open.
  static const Duration grace = Duration(seconds: 4);

  final Future<void> _closed;

  /// The request as the machine knows it now. Null when it does not say in time
  /// that it has it.
  Future<Ask?> find(Machine machine, String askId) async {
    Ask? look() {
      for (final ask in machine.asks.value) {
        if (ask.id == askId) return ask;
      }
      return null;
    }

    if (look() case final ask?) {
      if (machine.link.value.isUp) return ask;
    }
    final done = Completer<Ask?>();
    void finish(Ask? ask) {
      if (!done.isCompleted) done.complete(ask);
    }

    Timer? soon;
    void check() {
      final link = machine.link.value;
      if (link is LinkBlocked) return finish(null);
      if (!link.isUp) return;
      if (look() case final ask?) return finish(ask);
      soon ??= Timer(grace, () => finish(look()));
    }

    final late = Timer(patience, () => finish(null));
    final watching = [
      machine.asks.changes.listen((_) => check()),
      machine.link.changes.listen((_) => check()),
    ];
    unawaited(_closed.then((_) => finish(null)));
    if (!machine.link.value.isUp) machine.retry();
    check();
    try {
      return await done.future;
    } finally {
      soon?.cancel();
      late.cancel();
      for (final subscription in watching) {
        unawaited(subscription.cancel());
      }
    }
  }

  /// Sends [text] to [chat], and says whether it has arrived. The message is on
  /// disk as soon as it is given to the chat, and is sent even when this process
  /// dies. Waiting only helps it on its way. [onKept] runs before that.
  Future<bool> send(
    Machine machine,
    ChatRef chat,
    String text, {
    required Future<void> Function() onKept,
  }) async {
    if (!machine.link.value.isUp) machine.retry();
    final handle = machine.openChat(chat.agentId, chat.chatId);
    final done = Completer<bool>();
    final late = Timer(patience, () {
      if (!done.isCompleted) done.complete(false);
    });
    unawaited(
      _closed.then((_) {
        if (!done.isCompleted) done.complete(true);
      }),
    );
    try {
      final id = handle.send(ChatMessage(text: text));
      await onKept();
      void check() {
        if (done.isCompleted) return;
        for (final item in handle.timeline.value.items.reversed) {
          if (item is! UserMessage || item.id != id) continue;
          switch (item.send) {
            case Sent() || Queued():
              done.complete(true);
            case NotSent(:final trouble):
              done.completeError(trouble);
            case Uncertain():
              done.complete(false);
            default:
          }
          return;
        }
      }

      final watching = handle.timeline.changes.listen((_) => check());
      check();
      try {
        return await done.future;
      } finally {
        unawaited(watching.cancel());
      }
    } finally {
      late.cancel();
      handle.close();
    }
  }

  /// Puts [text] under what is in the composer of [chat] already. The user sends
  /// it.
  void keep(Machine machine, ChatRef chat, String text) {
    final handle = machine.openChat(chat.agentId, chat.chatId);
    handle
      ..saveDraft(handle.draft.value.followedBy(ChatMessage(text: text)))
      ..close();
  }
}
