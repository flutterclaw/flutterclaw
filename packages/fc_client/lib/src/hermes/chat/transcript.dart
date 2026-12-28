import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../timeline/row_facts.dart';
import '../line.dart';

/// A part of a stored conversation, from old to new.
final class RowPage {
  const RowPage(this.rows, {this.older});

  final List<HermesMessage> rows;

  /// Leads to the page before this one. Null at the start of the chat.
  final String? older;

  bool get isStart => older == null;

  /// The number of the first row that says something about its place.
  int? get firstRow =>
      rows.where((row) => row.part.hasPlace).firstOrNull?.rowId;

  bool has(int row) => rows.any((other) => other.rowId == row);

  /// This page and [before], which was read with [older].
  RowPage behind(RowPage before) =>
      RowPage([...before.rows, ...rows], older: before.older);
}

/// Reads the stored conversation of a session, its end first.
final class Transcript {
  Transcript(this._line, {required this.sessionId, required this._profile});

  static const int pageSize = 100;

  /// Nobody looks for something in more rows than these.
  static const int _maxRows = 1000;

  /// How much of the output of a tool comes with its row, as much as the apps of
  /// Hermes ask for. Few people open a step, and then the rest is read.
  static const int _outputChars = 2048;

  final HermesLine _line;
  final String sessionId;
  final String _profile;

  /// The last [limit] rows, or those before the page that named [before].
  Future<RowPage> read({String? before, int limit = pageSize}) async {
    final JsonMap answer;
    try {
      answer = await _line.read(
        '/api/sessions/${Uri.encodeComponent(sessionId)}/messages',
        query: {
          'profile': _profile,
          'limit': limit,
          if (before == null) 'order': 'latest' else 'before_cursor': before,
          'include_compacted': true,
          'inline_images': false,
          'tool_preview_chars': _outputChars,
        },
      );
    } on HermesApiError catch (error) {
      // A chat without messages may not be stored yet.
      if (error.isNotFound && before == null) return const RowPage([]);
      rethrow;
    }
    // Older servers send everything at once.
    final paging = answer.object('pagination');
    return RowPage(
      [
        for (final row in answer.objects('messages'))
          HermesMessage.fromJson(row),
      ],
      older: paging != null && paging.flag('has_more')
          ? paging.text('next_cursor')
          : null,
    );
  }

  /// Reads the last [limit] rows and goes on backwards until [isEnough].
  Future<RowPage> readBack(
    bool Function(List<HermesMessage> rows) isEnough, {
    int limit = pageSize,
  }) async {
    var page = await read(limit: limit);
    while (!page.isStart &&
        page.rows.length < _maxRows &&
        !isEnough(page.rows)) {
      page = page.behind(await read(before: page.older));
    }
    return page;
  }
}
