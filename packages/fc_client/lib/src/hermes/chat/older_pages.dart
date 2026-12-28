import 'package:fc_hermes/fc_hermes.dart';

import '../../timeline/timeline_book.dart';
import 'transcript.dart';

/// Goes back in a chat page by page, from the first row that is shown.
final class OlderPages {
  OlderPages(this._transcript, this._book);

  final Transcript _transcript;
  final TimelineBook _book;

  /// The oldest page that was read without a hole after it.
  RowPage? _oldest;

  /// Nothing is before the first row that is shown.
  bool isAtStart = true;

  /// The end of the chat was read as far back as [page] goes, and is shown.
  void noteEnd(RowPage page) {
    final first = _book.stretches.firstRow;
    if (first == null || first == page.firstRow) isAtStart = page.isStart;
    final known = _oldest?.firstRow;
    final isUsable = known != null && first != null && known >= first;
    if (isUsable && known <= (page.firstRow ?? known)) return;
    _oldest = page;
  }

  /// Shows the rows before those that are shown.
  Future<void> showNext() async {
    var page = _oldest ?? await _transcript.read();
    while (true) {
      final rows = _before(page.rows, _book.stretches.firstRow);
      if (rows.isNotEmpty) _book.showOlder(rows, isStart: page.isStart);
      if (rows.isNotEmpty || page.isStart) {
        isAtStart = page.isStart;
        _oldest = page;
        return;
      }
      page = await _pageBefore(page);
    }
  }

  /// The part of [rows] before the row [first]. A summary has a higher number
  /// than the rows behind it.
  static List<HermesMessage> _before(List<HermesMessage> rows, int? first) {
    if (first == null) return rows;
    final place = rows.indexWhere((row) => row.rowId == first);
    if (place >= 0) return rows.sublist(0, place);
    return rows.any((row) => (row.rowId ?? first) < first) ? rows : const [];
  }

  Future<RowPage> _pageBefore(RowPage page) async {
    try {
      return await _transcript.read(before: page.older);
    } on HermesApiError catch (error) {
      if (error.status != 400 || _oldest == null) rethrow;
      // The chat was rewritten, and the place does not exist any more.
      _oldest = null;
      return _transcript.read();
    }
  }
}
