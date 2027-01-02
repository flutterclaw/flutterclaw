import 'package:fc_llm/fc_llm.dart';

import '../api/session.dart';
import '../store/message_store.dart';
import 'texts.dart';

/// Where a turn stood, read from the rows it stored.
final class TurnTrace {
  TurnTrace(List<HistoryRow> rows)
    : userMessageId = _userMessageOf(rows)?.id,
      request = _userMessageOf(rows)?.text ?? '',
      latestUserRowId = _latestUserRowOf(rows),
      segments = rows.where(_isSegment).length,
      modelCalls = rows
          .where(
            (row) =>
                row.message.role == 'assistant' && row.message.usage != null,
          )
          .length,
      openCalls = _openCallsOf(rows),
      isRequestInSight = rows.any(_quotesRequest),
      _pieces = _piecesOf(rows);

  final int? userMessageId;

  /// What the user wrote. Can be more than the prompt that is claimed, see
  /// `joined_prompts.dart`. Empty without words.
  final String request;

  /// The last thing the turn told the model in the role of the user: the request
  /// itself, a note or a reminder.
  final int? latestUserRowId;

  /// Number of text segments that are complete.
  final int segments;
  final int modelCalls;

  /// Calls of the latest answer that have no result.
  final List<ToolCallPart> openCalls;

  /// Whether the model still reads the request the turn answers: as the message
  /// it was, or in a summary the turn made. The user can compact a conversation
  /// while a turn waits to go on.
  final bool isRequestInSight;
  final List<HistoryRow> _pieces;

  /// The answer that was being written in pieces, as far as it got.
  String get shown => [for (final row in _pieces) row.message.text].join();

  String get shownReasoning =>
      [for (final row in _pieces) row.message.reasoning ?? ''].join();

  int? get fragmentId => _pieces.lastOrNull?.message.id;

  String get fragmentText => _pieces.lastOrNull?.modelText ?? '';

  /// See `Turn.wasCut`.
  bool get wasCut => _pieces.lastOrNull?.message.finish == 'interrupted';

  static MessageRecord? _userMessageOf(List<HistoryRow> rows) {
    for (final row in rows) {
      if (row.message.role == 'user' && row.message.submissionId != null) {
        return row.message;
      }
    }
    return null;
  }

  /// By its number and not by its place: a summary stands before the messages it
  /// was made after.
  static int? _latestUserRowOf(List<HistoryRow> rows) {
    int? latest;
    for (final row in rows) {
      final id = row.message.id;
      if (row.message.role == 'user' && id > (latest ?? 0)) latest = id;
    }
    return latest;
  }

  static bool _quotesRequest(HistoryRow row) =>
      row.message.isActive &&
      row.message.role == 'user' &&
      (row.message.submissionId != null ||
          row.message.displayKind == DisplayKind.compaction);

  /// Whether another turn had its say in [history] since turn [turnId], which
  /// this trace is of, had its own. Every turn begins with a message in the role
  /// of the user, and so does one that goes on after it was overtaken.
  bool wasOvertaken(List<HistoryRow> history, String turnId) {
    final latest = latestUserRowId ?? 0;
    return history.any(
      (row) =>
          row.message.id > latest &&
          row.message.role == 'user' &&
          row.turnId != null &&
          row.turnId != turnId,
    );
  }

  static bool _isSegment(HistoryRow row) =>
      row.message.role == 'assistant' &&
      (row.message.text.isNotEmpty || row.message.reasoning != null) &&
      (row.message.displayKind == null ||
          row.message.displayKind == DisplayKind.redirected);

  static List<ToolCallPart> _openCallsOf(List<HistoryRow> rows) {
    final last = rows.lastIndexWhere((row) => row.message.toolCalls.isNotEmpty);
    // The model would not see the result of a call that a summary has replaced.
    if (last < 0 || !rows[last].message.isActive) return const [];
    final answered = {
      for (final row in rows.skip(last + 1)) ?row.message.toolCallId,
    };
    return [
      for (final call in rows[last].message.toolCalls)
        if (!answered.contains(call.id)) call,
    ];
  }

  static List<HistoryRow> _piecesOf(List<HistoryRow> rows) {
    final pieces = <HistoryRow>[];
    for (final row in rows.reversed) {
      if (row.message.displayKind != DisplayKind.hidden ||
          row.message.submissionId != null) {
        break;
      }
      if (row.message.role == 'assistant') pieces.insert(0, row);
    }
    return pieces;
  }
}
