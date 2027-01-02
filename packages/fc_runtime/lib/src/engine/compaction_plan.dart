import 'dart:math';

import 'package:fc_llm/fc_llm.dart';

import '../api/services.dart';
import '../store/message_store.dart';
import 'small_window.dart';
import 'texts.dart';
import 'tokens.dart';

/// Which messages a summary replaces.
final class CompactionPlan {
  const CompactionPlan({
    required this.replaced,
    required this.kept,
    required this.takesOpenRequest,
  });

  final List<HistoryRow> replaced;

  /// Never empty.
  final List<HistoryRow> kept;

  /// Whether the message the running turn answers is among [replaced], or was
  /// replaced before. The summary must then quote it, or the model forgets what
  /// it is doing.
  final bool takesOpenRequest;

  int get firstKeptId => kept.first.message.id;
}

/// Tokens in the context window at which a conversation is compacted.
int compactionTrigger(int window, double threshold) {
  // Half of a small window fills up after a few tool results, and compacting
  // all the time costs more than it saves.
  final share = window < 512000 ? max(threshold, 0.75) : threshold;
  return (window * share.clamp(0.1, 0.95)).floor();
}

/// The tokens at which the older messages of a chat are summarized in a context
/// window of [window] tokens. Null when the user turned that off.
int? summaryPoint(ConfigService config, int window) =>
    config.value('compression.enabled') == false
    ? null
    : compactionTrigger(window, switch (config.value('compression.threshold')) {
        final num share => share.toDouble(),
        _ => 0.5,
      });

/// Whether a row only keeps a turn going: a reminder, or a piece of an answer
/// that is stored as a whole after it.
bool isMachinery(HistoryRow row) =>
    row.message.displayKind == DisplayKind.hidden &&
    row.message.submissionId == null;

/// Whether a row says that the request before it was stopped. Who reads that
/// request has to read this as well.
bool tellsOfStop(HistoryRow row) =>
    row.message.role == 'user' &&
    isMachinery(row) &&
    row.message.text.startsWith(Nudge.stoppedOpening);

/// Decides where to cut, or returns null when there is nothing worth replacing.
///
/// A call is never separated from its results, nor a piece of an answer from the
/// rest. [openRequestId] is the message a running turn answers; without one the
/// conversation is idle. [round] counts the attempts for one request: each keeps
/// half of what the one before kept.
CompactionPlan? planCompaction(
  List<HistoryRow> rows, {
  required int window,
  required int trigger,
  required int minReplaced,
  int? openRequestId,
  int round = 0,
}) {
  final budget =
      [
        (window * 0.025).round().clamp(10000, 25000),
        // Beside it a small window has to hold the instructions as well.
        (window * (isSmallWindow(window) ? 0.1 : 0.2)).round(),
        trigger ~/ 2,
      ].reduce(min) >>
      round;
  var cut = rows.length;
  var tokens = 0;
  while (cut > 0) {
    final cost = estimateRow(rows[cut - 1]);
    final count = rows.length - cut;
    if (count > 0 && tokens + cost > (count < 8 ? budget * 2 : budget)) break;
    tokens += cost;
    cut--;
  }
  cut = _behindNotices(rows, cut);
  while (cut > 0 &&
      (rows[cut].message.role == 'tool' ||
          tellsOfStop(rows[cut]) ||
          isMachinery(rows[cut - 1]) && !tellsOfStop(rows[cut - 1]))) {
    cut--;
  }
  final request = openRequestId == null
      ? rows.lastIndexWhere(_isRequest)
      : rows.indexWhere((row) => row.message.id == openRequestId);
  if (request >= 0 && request < cut) {
    final more = estimateRows(rows.getRange(request, cut));
    if (tokens + more <= budget * 2 &&
        _isWorthIt(rows.sublist(0, request), minReplaced)) {
      cut = request;
    }
  }
  final replaced = rows.sublist(0, cut);
  if (!_isWorthIt(replaced, minReplaced)) return null;
  return CompactionPlan(
    replaced: replaced,
    kept: rows.sublist(cut),
    takesOpenRequest: openRequestId != null && request < cut,
  );
}

/// The place [cut] or one near to it, so that what only people see stays with
/// the turn it is about.
int _behindNotices(List<HistoryRow> rows, int cut) {
  bool isNotice(int index) =>
      DisplayKind.notForModel.contains(rows[index].message.displayKind);
  var place = cut;
  while (place < rows.length && isNotice(place)) {
    place++;
  }
  if (place < rows.length) return place;
  // Nothing comes after them, and something has to be kept.
  while (cut > 0 && isNotice(cut)) {
    cut--;
  }
  return cut;
}

bool _isWorthIt(List<HistoryRow> replaced, int minTokens) {
  final fresh = [
    for (final row in replaced)
      if (row.message.displayKind != DisplayKind.compaction) row,
  ];
  return fresh.length >= 2 && estimateRows(fresh) >= minTokens;
}

/// A message somebody wrote, or a prompt that started a turn.
bool _isRequest(HistoryRow row) =>
    row.message.role == 'user' &&
    (row.message.displayKind == null || row.message.submissionId != null);

/// How full the context window is once [rows] are sent. The provider's count of
/// the last call is used as long as it is still true.
int contextTokensOf(
  List<HistoryRow> rows, {
  required SystemPrompt system,
  required List<ToolSpec> tools,
  required bool isCountStale,
}) {
  final last = rows.lastIndexWhere(
    (row) => (row.message.usage?.contextTokens ?? 0) > 0,
  );
  if (last >= 0 && !isCountStale) {
    final counted = rows[last].message;
    final wasCompactedSince = rows.any(
      (row) =>
          row.message.displayKind == DisplayKind.compaction &&
          row.message.id > counted.id,
    );
    if (!wasCompactedSince) {
      final usage = counted.usage!;
      return usage.contextTokens +
          usage.output +
          estimateRows(rows.skip(last + 1));
    }
  }
  return estimateFrame(system, tools) + estimateRows(rows);
}

/// Shortened texts for old tool results, by row id. The newest six rounds of
/// tools stay whole.
Map<int, String> shortenOldResults(List<HistoryRow> rows) {
  final rounds = [
    for (final (index, row) in rows.indexed)
      if (row.message.toolCalls.isNotEmpty) index,
  ];
  if (rounds.length <= 6) return const {};
  return {
    for (final row in rows.take(rounds[rounds.length - 6]))
      if (row.message.role == 'tool' && row.modelText.length >= 1500)
        row.message.id: _shorten(row.modelText),
  };
}

String _shorten(String text) {
  const head = 600;
  const tail = 300;
  return '${cutBefore(text, head)}\n'
      '[… ${text.length - head - tail} characters of this old result were '
      'removed to save space. Run the tool again if you need them …]\n'
      '${cutAfter(text, text.length - tail)}';
}

bool _isLowSurrogate(int unit) => unit >= 0xdc00 && unit <= 0xdfff;

/// The first [length] code units of [text], without half a character at the end.
String cutBefore(String text, int length) {
  if (length >= text.length) return text;
  final end = length > 0 && _isLowSurrogate(text.codeUnitAt(length))
      ? length - 1
      : length;
  return text.substring(0, end);
}

/// [text] from [start] on, without half a character at the beginning.
String cutAfter(String text, int start) {
  if (start <= 0) return text;
  if (start >= text.length) return '';
  return text.substring(
    _isLowSurrogate(text.codeUnitAt(start)) ? start + 1 : start,
  );
}
