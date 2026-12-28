import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'key_book.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'step_changes.dart';
import 'step_names.dart';
import 'stretch.dart';
import 'stretch_list.dart';
import 'waiting_messages.dart';

/// Finds the place in the chat where a turn that begins is written.
final class TurnStarts {
  TurnStarts({
    required this._stretches,
    required this._waiting,
    required this._keys,
    required this._file,
    required this._clock,
  });

  final StretchList _stretches;
  final WaitingMessages _waiting;
  final KeyBook _keys;
  final FileMaker _file;
  final Clock _clock;
  int _nameless = 0;

  /// The stretch where the turn [name] that begins with [event] is written.
  ///
  /// It can be there already with a part of what the agent did: the machine was
  /// started again and goes on with a turn, or rows were faster than events.
  /// When the events tell everything from the start, that part is taken away
  /// with [empty], unless the stretch is the one that was [restarted]. The rows
  /// of the turn have the [turnId], if they say that.
  Stretch stretchFor(
    MessageStartEvent event,
    String name, {
    String? turnId,
    Stretch? restarted,
    Stretch Function(int from)? empty,
  }) {
    final sent = event.submissionId;
    final wasWaiting = sent != null && _waiting.contains(sent);
    final hasBegun = sent != null && _waiting.hasBegun(sent);
    final (:id, :head) = _headOf(event);
    final (:place, :end) = _find(
      event,
      id,
      head,
      turnId: turnId,
      restarted: restarted,
    );
    if (place == null) {
      final last = _stretches.last;
      final isInside =
          last != null && last.isCutOff && !last.hasEnding && !last.isOver;
      // The machine had begun with it before others had their say, or before the
      // first row that is here.
      final isOlder =
          _isBeforeEnd(event.userRowId) ||
          hasBegun ||
          _stretches.hasTurn(id) ||
          isInside && empty == null && sent != null && !wasWaiting;
      if (isOlder) return headless(name, turnId: turnId);
      final next = Stretch(id, head: head, at: head?.at ?? _clock.now());
      _stretches.replace(end, _stretches.length - end, [next]);
      return next;
    }
    final known = _stretches[place];
    // The machine goes on with a message that is further up.
    final isAgain =
        known.isResumed ||
        known.head == null && _stretches.messageOf(id) != null;
    if (empty == null) {
      known.head = switch (known.head) {
        final UserMessage head => head.withSend(const Sent()),
        final other => other ?? (isAgain ? null : head),
      };
      _stretches
        ..touch(known)
        ..replace(end, _stretches.length - end, const []);
      return headless(name, turnId: turnId);
    }
    final next = (identical(known, restarted) ? known : empty(place))
      ..head = isAgain ? null : head ?? known.head;
    if (known.isCutOff) {
      next
        ..isCutOff = false
        ..names = StepNames(next.key);
    }
    return next;
  }

  bool _isBeforeEnd(int? row) => row != null && row < (_stretches.lastRow ?? 0);

  /// The place of the stretch that begins with [event], and where the chat ends
  /// without blank ones.
  ({int? place, int end}) _find(
    MessageStartEvent event,
    String id,
    TimelineItem? head, {
    String? turnId,
    Stretch? restarted,
  }) {
    var end = _stretches.length;
    for (var i = end - 1; i >= 0; i--) {
      final known = _stretches[i];
      if (known.key == id ||
          known.head?.id == id ||
          turnId != null && known.turnId == turnId && !known.isNote ||
          known.isCutOff && identical(known, restarted) ||
          event.submissionId == null && _saysSame(known, head)) {
        return (place: i, end: end);
      }
      // Only its notes and what was joined without it can be behind it.
      final isOther = known.head != null || known.rows.isNotEmpty;
      if (isOther && !known.isNote) break;
      if (known.isBlank && i == end - 1) end = i;
    }
    return (place: null, end: end);
  }

  /// Older servers store nothing that says which message a turn answers.
  static bool _saysSame(Stretch known, TimelineItem? head) {
    final said = known.head;
    return said is UserMessage &&
        head is UserMessage &&
        known.rows.isNotEmpty &&
        !known.hasEnding &&
        said.text.trim() == head.text.trim();
  }

  /// What was said, and its id. The words can be missing: the machine sends
  /// long ones only with the rows.
  ({String id, TimelineItem? head}) _headOf(MessageStartEvent event) {
    final said = event.displayText ?? event.userText ?? '';
    final sent = event.submissionId;
    final taken = _waiting.take(id: sent, text: said);
    final id =
        taken?.id ??
        (sent == null
            ? 'turn:${event.turnId ?? ++_nameless}'
            : _keys.nameOf(sent));
    if (sent != null) _keys.setName(sent, id);
    if (event.isBatch) _waiting.removePartsOf(said);
    if (taken == null && isRemark(event.displayKind)) {
      return (
        id: id,
        head: ChatNotice(
          id: id,
          at: _clock.now(),
          kind: NoticeKind.message,
          text: event.displayText ?? '',
        ),
      );
    }
    final content = userText(
      said,
      anchor: id,
      file: _file,
      references: event.attachmentRefs,
    );
    final isKnown = content.text.isNotEmpty || content.files.isNotEmpty;
    if (taken == null && !isKnown) return (id: id, head: null);
    // Several that waited can have become one.
    final hasOwnWords =
        taken != null && !taken.wasSteering && !event.isBatch || !isKnown;
    return (
      id: id,
      head: UserMessage(
        id: id,
        at: taken?.at ?? _clock.now(),
        text: hasOwnWords ? taken!.text : content.text,
        files: taken != null && taken.files.isNotEmpty
            ? taken.files
            : content.files,
        origin: taken?.origin,
      ),
    );
  }

  /// Where the turn goes that answers [message], whose row is not here yet. The
  /// rows find it by their [turnId], if they say that: they can begin behind the
  /// message.
  Stretch unseen(String message, {String? turnId}) {
    final head = _waiting.take(id: message, text: '');
    if (head == null && turnId != null) return headless(turnId, turnId: turnId);
    final stretch = Stretch(message, head: head, at: head?.at ?? _clock.now());
    _stretches.add(stretch);
    return stretch;
  }

  /// Where a turn goes that begins without a message: after an answer into a
  /// stretch of its own, otherwise into the last one.
  Stretch headless(String name, {String? turnId}) {
    final last = _stretches.last;
    if (last != null && !_stretches.isOther(last, turnId: turnId)) return last;
    var key = 'turn:$name';
    for (var part = 2; _stretches.hasKey(key); part++) {
      key = 'turn:$name.$part';
    }
    final stretch = Stretch(key, at: _clock.now());
    _stretches.add(stretch);
    return stretch;
  }
}
