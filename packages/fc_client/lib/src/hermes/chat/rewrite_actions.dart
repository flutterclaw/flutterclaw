import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../line.dart';
import 'hermes_chat.dart';
import 'turn_actions.dart';

/// Goes back in a chat to say something differently, or goes on from there in
/// another one.
final class RewriteActions {
  RewriteActions(this._chat, this._turns);

  /// How long the agent may take to stop.
  static const Duration _patience = Duration(seconds: 20);

  static const Trouble _notThere = Trouble(
    TroubleKind.notFound,
    detail: 'The machine does not have this message',
  );

  static const Trouble _notReady = Trouble(TroubleKind.notReady);

  static const Trouble _unseen = Trouble(
    TroubleKind.changed,
    detail: 'Something was said that the user has not seen yet',
  );

  final HermesChat _chat;
  final TurnActions _turns;

  HermesLine get _line => _chat.around.line;
  HermesGateway get _gateway => _line.gateway;
  String get _id => _chat.ref.chatId;

  Future<void> edit(String itemId, ChatMessage message) async {
    final own = _chat.outgoingOf(itemId);
    if (own != null || _chat.book.waiting.contains(itemId)) {
      if (await _turns.takeBack(itemId) == null) throw _notThere;
      // What waited in the line of the machine must not reach the agent now.
      _chat.say(message, mode: own?.mode ?? SendMode.afterThis);
      return;
    }
    // The old words are gone before the new ones are with the machine.
    final draft = _chat.view.draft.value;
    if (draft.isEmpty) _chat.saveDraft(message);
    await _goBackTo(itemId);
    _chat.say(message);
    if (draft.isEmpty) _chat.saveDraft(draft);
  }

  Future<void> regenerate() async {
    final last = _chat.book.stretches.lastMessage;
    if (last == null) throw _notThere;
    await edit(last.id, ChatMessage(text: last.text, files: last.files));
  }

  /// Takes back the last message with everything the agent did about it, and
  /// returns what it said.
  Future<String> undo() async {
    final last = _chat.book.stretches.lastMessage;
    if (last == null) throw _notThere;
    await _goBackTo(last.id);
    return last.text;
  }

  /// Removes the message [itemId] and everything behind it, as far as the user
  /// has seen that.
  Future<void> _goBackTo(String itemId) {
    final seen = {
      for (final item in _chat.book.items.whereType<UserMessage>()) item.id,
      for (final own in _chat.around.outbox.of(_chat.ref).value) own.id,
    };
    return _chat.now(() => _removeFrom(itemId, seen: seen));
  }

  Future<void> _removeFrom(String itemId, {required Set<String> seen}) async {
    if (!_line.connection.isCanonical) throw const HermesUnsupported('rewind');
    if (!_chat.isCurrent) throw _notReady;
    await _makeIdle(seen: seen);
    // Only what the rows below show is known to the user.
    var known = _line.connection.positionOf(_id);
    // The end of the last turn may not have been read yet, and every message
    // needs the number of its row.
    if (!await _chat.readAgain()) throw _notReady;
    final row = _chat.book.messageOf(itemId)?.rowId;
    if (row == null) throw _notThere;
    // It takes a while until the agent stops, and others may say something.
    if (_saidAfter(itemId).any((said) => !seen.contains(said.id))) {
      throw _unseen;
    }
    final last = _chat.book.stretches.lastRow;
    await _chat.onNewest(
      () => _gateway.sessions.changes.rewind(_id, rowId: row, basedOn: known),
      isStill: () async {
        known = _line.connection.positionOf(_id);
        // Nobody has seen yet what would be lost with something new.
        return await _chat.readAgain() && _chat.book.stretches.lastRow == last;
      },
    );
    await _chat.readAgain();
  }

  Iterable<UserMessage> _saidAfter(String itemId) => _chat
      .book
      .stretches
      .oldestFirst
      .map((stretch) => stretch.head)
      .skipWhile((head) => head?.id != itemId)
      .whereType();

  /// The machine only goes back while it neither works on something nor has
  /// something to do. What waits is taken out if the user has [seen] it.
  Future<void> _makeIdle({required Set<String> seen}) async {
    if (_isAnyNew(seen)) throw _unseen;
    if (_chat.isRunning) await _turns.stop();
    if (_isAnyNew(seen)) throw _unseen;
    for (final own in [..._chat.around.outbox.of(_chat.ref).value]) {
      await _chat.takeOut(own.id);
    }
    final prompts = _gateway.prompts;
    for (final admission in [..._chat.facts.pending]) {
      switch (admission.status) {
        case AdmissionStatus.queued:
          await prompts.cancelQueued(_id, admission.id);
        case AdmissionStatus.unknown:
          await prompts.resolveUnknown(_id, admission);
        case _:
      }
    }
    await _chat.untilIdle().timeout(_patience);
  }

  /// Whether something waits that was said after the user had [seen] the chat.
  bool _isAnyNew(Set<String> seen) => [
    ..._chat.around.outbox.of(_chat.ref).value.map((own) => own.id),
    ..._chat.book.waiting.items.map((message) => message.id),
  ].any((id) => !seen.contains(id));

  /// A copy of the chat up to [itemId], or of all of it.
  Future<ChatRef> branch(String? itemId) async {
    final stretches = _chat.book.stretches;
    final row = itemId == null
        ? stretches.lastRow
        : stretches.lastRowOf(itemId);
    if (row == null) throw _notThere;
    final change = await _chat.now(
      () => _gateway.sessions.changes.branch(_id, throughRowId: row),
    );
    final copy = change.branchedSessionId;
    if (copy == null) {
      throw const Trouble(TroubleKind.broken, detail: 'No id of the new chat');
    }
    return ChatRef(
      machineId: _chat.ref.machineId,
      agentId: _chat.ref.agentId,
      chatId: copy,
    );
  }
}
