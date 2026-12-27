import 'package:fc_llm/fc_llm.dart';

import '../store/message_store.dart';
import 'texts.dart';

/// Where a turn stood, read from the rows it stored.
final class TurnTrace {
  TurnTrace(List<HistoryRow> rows)
    : userMessageId = _userMessageOf(rows),
      segments = rows.where(_isSegment).length,
      modelCalls = rows
          .where(
            (row) =>
                row.message.role == 'assistant' && row.message.usage != null,
          )
          .length,
      openCalls = _openCallsOf(rows),
      _pieces = _piecesOf(rows);

  final int? userMessageId;

  /// Number of text segments that are complete.
  final int segments;
  final int modelCalls;

  /// Calls of the latest answer that have no result.
  final List<ToolCallPart> openCalls;
  final List<HistoryRow> _pieces;

  /// The answer that was being written in pieces, as far as it got.
  String get shown => [for (final row in _pieces) row.message.text].join();

  String get shownReasoning =>
      [for (final row in _pieces) row.message.reasoning ?? ''].join();

  int? get fragmentId => _pieces.lastOrNull?.message.id;

  String get fragmentText => _pieces.lastOrNull?.message.text ?? '';

  static int? _userMessageOf(List<HistoryRow> rows) {
    for (final row in rows) {
      if (row.message.role == 'user' && row.message.submissionId != null) {
        return row.message.id;
      }
    }
    return null;
  }

  static bool _isSegment(HistoryRow row) =>
      row.message.role == 'assistant' &&
      (row.message.text.isNotEmpty || row.message.reasoning != null) &&
      (row.message.displayKind == null ||
          row.message.displayKind == DisplayKind.redirected);

  static List<ToolCallPart> _openCallsOf(List<HistoryRow> rows) {
    final last = rows.lastIndexWhere((row) => row.message.toolCalls.isNotEmpty);
    if (last < 0) return const [];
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
