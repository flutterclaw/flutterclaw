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
    // Rows before it in a page have no place in the chat.
    final first = _book.stretches.firstRow;
    if (first == null || page.has(first)) isAtStart = page.isStart;
    final oldest = _oldest;
    final known = oldest?.firstRow;
    final isUsable =
        first != null &&
        known != null &&
        (known >= first || oldest!.has(first));
    if (isUsable && known <= (page.firstRow ?? known)) return;
    _oldest = page;
  }

  /// Shows the rows before those that are shown.
  Future<void> showNext() async {
    var page = _oldest ?? await _transcript.read();
    while (true) {
      final rows = _book.unseenBefore(page.rows);
      if (rows.isNotEmpty) _book.showOlder(rows, isStart: page.isStart);
      // What has no place in the chat stays unseen, however often it comes.
      final hasMore = _book.unseenBefore(rows).length < rows.length;
      if (page.isStart || hasMore) {
        isAtStart = page.isStart;
        _oldest = page;
        return;
      }
      page = await _goBack(RowPage(rows, older: page.older));
    }
  }

  /// [page] and the one before it, which tells where a summary stands.
  Future<RowPage> _goBack(RowPage page) async {
    try {
      return page.behind(await _transcript.read(before: page.older));
    } on HermesApiError catch (error) {
      if (error.status != 400 || _oldest == null) rethrow;
      // The chat was rewritten, and the place does not exist any more.
      _oldest = null;
      return _transcript.read();
    }
  }
}
