import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../../app/services/lending_desk.dart';
import 'chat_line.dart';

/// Turns the timeline of a chat into the lines on the screen, again and again.
///
/// A line that says the same as before stays the same object. The words of a reply
/// that is being written do not pass through here at all.
final class ChatLines {
  /// [openedAt] is when the user came here. A chat from before then says when it
  /// was.
  ChatLines({required this.openedAt});

  final DateTime openedAt;

  static const _pause = Duration(hours: 1);

  Map<String, ChatLine> _lines = {};
  List<String> _ids = const [];

  /// The items of the time before, to tell new ones from old ones.
  Set<String> _known = {};

  /// Work or a reply that took the place of a [StartLine], by the id of the item.
  /// It keeps the id of that line, so that one becomes the other in place.
  final Map<String, String> _placeOf = {};
  String? _startId;
  int _starts = 0;

  /// The line with the [id], which [update] has returned.
  ChatLine operator [](String id) => _lines[id]!;

  /// Space between the lines [above] and [below]: small between things that
  /// belong together.
  LineGap gapOf(String above, String below) =>
      switch ((_lines[above], _lines[below])) {
        (WorkLine() || StartLine(), ReplyLine() || MadeLine()) => LineGap.small,
        (ReplyLine(), MadeLine() || WorkLine() || StartLine()) => LineGap.small,
        (MadeLine(), ReplyLine() || MadeLine()) => LineGap.small,
        (NoticeLine(), NoticeLine()) => LineGap.small,
        (AskLine(:final item), AskLine() || WorkLine() || ReplyLine())
            when item.state is AskAnswered =>
          LineGap.small,
        (WorkLine(), AskLine() || LendLine() || TodoLine()) => LineGap.medium,
        (SaidLine(), SaidLine() || HearingLine()) => LineGap.small,
        (SaidLine(), WorkLine() || StartLine()) => LineGap.medium,
        (ReplyLine(), NextLine()) => LineGap.medium,
        (TimeLine(), _) => LineGap.medium,
        _ => LineGap.usual,
      };

  /// The ids of the lines, from the oldest to the newest. The same list as before
  /// unless a line came or went. [hearing] is what the user says in a talk.
  List<String> update({
    required Timeline timeline,
    required ChatDetails details,
    List<Ask> asks = const [],
    List<OpenLending> lendings = const [],
    List<String> suggestions = const [],
    bool couldNotLoadOlder = false,
    String hearing = '',
  }) {
    final items = timeline.items;
    final lines = <ChatLine>[if (couldNotLoadOlder) const OlderFailedLine()];

    // What waits for an answer, in the order in which it is shown.
    final shown = {
      for (final item in items)
        if (item is AskItem) item.ask.id,
    };
    final named = <String>{};
    // The request can arrive before the message it belongs to.
    final missing = [
      for (final ask in asks)
        if (!shown.contains(ask.id)) ask,
    ];
    var waiting = missing.length + lendings.length;
    for (final item in items) {
      if (item case AskItem(state: AskOpen())) waiting++;
    }
    var position = 0;

    final last = _lastOf(items);
    final canAct = !details.isReadOnly;

    final inReplies = {
      for (final item in items)
        if (item is AgentReply)
          for (final file in item.files) file.id,
    };
    var isWorking = false;
    DateTime? before;
    UserMessage? saidBefore;
    TimelineItem? fresh;
    final known = <String>{};

    for (final item in items) {
      known.add(item.id);
      // Waits above the message field and not in the conversation.
      if (item case UserMessage(send: Queued())) continue;
      if (item.at case final at?) {
        final hasMark = before == null
            ? !timeline.hasOlder && openedAt.difference(at) > _pause
            : at.difference(before) > _pause;
        if (hasMark) lines.add(TimeLine('time ${item.id}', at));
        before = at;
      }
      switch (item) {
        case UserMessage():
          lines.add(
            SaidLine(
              item.id,
              item,
              showsAuthor:
                  (item.author ?? item.origin) != null &&
                  (saidBefore?.author != item.author ||
                      saidBefore?.origin != item.origin),
            ),
          );
          saidBefore = item;
        case AgentReply():
          if (item.isLive) isWorking = true;
          if (!_known.contains(item.id)) fresh ??= item;
          lines.add(
            ReplyLine(
              _idOf(item, fresh),
              item,
              isLast:
                  canAct &&
                  identical(item, last) &&
                  !item.isLive &&
                  !details.isRunning,
            ),
          );
        case Work():
          if (item.isRunning) isWorking = true;
          if (!_known.contains(item.id)) fresh ??= item;
          if (item.isRunning || item.entries.isNotEmpty) {
            lines.add(WorkLine(_idOf(item, fresh), item));
          }
          final made = [
            for (final entry in item.entries)
              if (entry is ToolStep)
                for (final file in entry.files)
                  if (!inReplies.contains(file.id)) file,
          ];
          if (made.isNotEmpty) lines.add(MadeLine('made ${item.id}', made));
        case TodoList():
          lines.add(TodoLine(item.id, item, isAtWork: details.isRunning));
        case AskItem():
          if (item.state is AskOpen) position++;
          lines.add(
            AskLine(
              // A machine may ask the same again after it was over.
              named.add(item.ask.id) ? _idOfAsk(item.ask) : item.id,
              item,
              index: item.state is AskOpen ? position : 1,
              count: item.state is AskOpen ? waiting : 1,
            ),
          );
        case ChatFailure():
          lines.add(
            FailureLine(item.id, item, isLast: canAct && identical(item, last)),
          );
        case ChatNotice():
          lines.add(NoticeLine(item.id, item));
        case SideItem():
          lines.add(SideLine(item.id, item));
      }
    }
    for (final ask in missing) {
      lines.add(
        AskLine(
          _idOfAsk(ask),
          AskItem(id: ask.id, at: ask.askedAt, ask: ask),
          index: ++position,
          count: waiting,
        ),
      );
    }
    for (final lending in lendings) {
      lines.add(
        LendLine(lending.id, lending, index: ++position, count: waiting),
      );
    }

    final isStarting =
        details.isRunning &&
        !isWorking &&
        waiting == 0 &&
        last is! AgentReply &&
        last is! ChatFailure;
    if (isStarting) {
      // What the turn brings will stand before what was asked beside it.
      var at = lines.length;
      while (at > 0 && lines[at - 1] is SideLine) {
        at--;
      }
      lines.insert(
        at,
        StartLine(_startId ??= 'start ${++_starts}', details.runningSince),
      );
    } else {
      _startId = null;
    }
    if (suggestions.isNotEmpty && !details.isRunning && last is AgentReply) {
      lines.add(NextLine('next', suggestions));
    }

    if (hearing.isNotEmpty) lines.add(HearingLine('hearing', hearing));

    _known = known;
    _lines = {
      for (final line in lines)
        line.id: switch (_lines[line.id]) {
          final old? when old == line => old,
          _ => line,
        },
    };
    final ids = [for (final line in lines) line.id];
    return _ids = listEquals(ids, _ids) ? _ids : ids;
  }

  /// Not the id of the item, which arrives later than the request: what the user
  /// has begun to answer stays where it is.
  static String _idOfAsk(Ask ask) => 'ask ${ask.id}';

  /// The last thing that was said or went wrong. What comes later is about
  /// something new.
  static TimelineItem? _lastOf(List<TimelineItem> items) {
    for (final item in items.reversed) {
      switch (item) {
        case UserMessage(send: Queued()) ||
            TodoList() ||
            ChatNotice() ||
            SideItem():
          continue;
        case UserMessage() ||
            AgentReply() ||
            Work() ||
            AskItem() ||
            ChatFailure():
          return item;
      }
    }
    return null;
  }

  String _idOf(TimelineItem item, TimelineItem? fresh) {
    if (_placeOf[item.id] case final place?) return place;
    final start = _startId;
    if (start == null || !identical(item, fresh)) return item.id;
    _startId = null;
    return _placeOf[item.id] = start;
  }
}

enum LineGap { small, medium, usual }
