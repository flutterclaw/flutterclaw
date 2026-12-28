/// Where one part of a chat ends and the next one begins, read from its rows.
///
/// The gateway of this app says of each row which turn stored it. A Hermes
/// server does not, so there it follows from what a turn can look like: it
/// begins with something that was said or happened, and has nothing more to say
/// after its answer.
library;

import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'row_facts.dart';
import 'tool_facts.dart';

/// Rows that make one stretch, from old to new.
typedef RowGroup = ({
  List<HermesMessage> rows,

  /// Something can be missing before them.
  bool isCutOff,
});

/// Parts [rows] where something begins.
List<RowGroup> groupsOf(List<HermesMessage> rows, {bool isStart = true}) {
  final result = <RowGroup>[];
  var group = <HermesMessage>[];
  var isCutOff = !isStart;
  var hasEnding = false;
  var hasFailed = false;
  // Said before tools that only tidy up, which makes it the answer when
  // nothing follows.
  var hasAnswer = false;
  final calls = <String>{};
  final open = <String>{};
  // The turn that the group is of, if the machine says that.
  String? turn;

  void close({bool isInside = false}) {
    if (group.isEmpty) return;
    result.add((rows: group, isCutOff: isCutOff));
    // A summary does not tell what the turn behind it began with.
    isCutOff = isCutOff && group.last.part == RowRole.summary;
    group = [];
    hasEnding = false;
    hasFailed = false;
    hasAnswer = false;
    if (isInside) return;
    turn = null;
    calls.clear();
    open.clear();
  }

  for (final (index, row) in rows.indexed) {
    final part = row.part;
    if (part == RowRole.nothing) continue;
    if (part == RowRole.summary && _isInside(rows, index, isStart: isStart)) {
      continue;
    }
    final own = row.turnId;
    final isBehindSummary = group.lastOrNull?.part == RowRole.summary;
    final isOther = turn == null ? isBehindSummary : own != turn;
    if (own != null && isOther) close();
    final isToldApart = own != null && own == turn;
    turn = own ?? turn;
    switch (part) {
      case RowRole.nothing:
      case RowRole.steering:
        close(isInside: true);
        // Only what the agent does now can still be of this turn.
        hasEnding = true;
      case RowRole.user || RowRole.wakeUp || RowRole.notice || RowRole.summary:
        close();
      case RowRole.hiddenPrompt:
        // In the middle of a turn it is a nudge that belongs to the turn.
        // After an answer it starts something new.
        if (hasEnding && !isToldApart) close();
      case RowRole.failure:
        hasEnding = true;
        hasFailed = true;
      case RowRole.agent:
        if (hasFailed && !isToldApart) close();
        final hasText = row.storedText.trim().isNotEmpty;
        hasEnding =
            row.toolCalls.isEmpty &&
            (row.wasInterrupted || hasText && row.finishReason != 'length');
        hasAnswer = _hasOnlyChores(row) && (hasText || hasAnswer);
        for (final known in [calls, open]) {
          known
            ..clear()
            ..addAll(row.toolCalls.map((call) => call.id));
        }
      case RowRole.toolResult:
        // The machine was started again and reports what became of a call in
        // an older turn, before it goes on with that.
        if (hasEnding && !isToldApart && !calls.contains(row.toolCallId)) {
          close();
        }
        open.remove(row.toolCallId);
        hasEnding = hasAnswer && open.isEmpty;
    }
    group.add(row);
  }
  close();
  return result;
}

/// Whether the summary at [index] stands in the middle of a turn, where its
/// pause was told while it was made. A hidden prompt can begin a turn or be a
/// nudge in it: that is known when the row before it is.
bool _isInside(List<HermesMessage> rows, int index, {required bool isStart}) {
  final after = rows.skip(index + 1).firstWhereOrNull(_isOfTurn);
  if (after?.turnId == null) return false;
  final before = rows.take(index).lastWhereOrNull(_isOfTurn);
  if (before != null) return before.turnId == after!.turnId;
  return switch (after!.part) {
    RowRole.steering => true,
    RowRole.hiddenPrompt => !isStart,
    final part => part.isWork,
  };
}

bool _isOfTurn(HermesMessage row) =>
    row.part != RowRole.summary && row.part != RowRole.nothing;

bool _hasOnlyChores(HermesMessage row) =>
    row.toolCalls.isNotEmpty &&
    row.toolCalls.every(
      (call) => isChore(unwrapCall(call.name, call.arguments).name),
    );
