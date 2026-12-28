import 'package:fc_core/fc_core.dart';

import 'side_book.dart';

/// What was asked beside the chats of one machine. It is still there when a
/// chat is closed and opened again.
final class SideBooks {
  SideBooks(this._clock);

  final Clock _clock;
  final Map<String, SideBook> _books = {};

  bool get isWaiting => _books.values.any((book) => book.isWaiting);

  /// The chats in which something is waited for.
  Iterable<String> get waiting => [
    for (final MapEntry(key: chatId, value: book) in _books.entries)
      if (book.isWaiting) chatId,
  ];

  /// Null if nothing was ever asked beside [chatId].
  SideBook? known(String chatId) => _books[chatId];

  SideBook of(String chatId) => _books[chatId] ??= SideBook(_clock);

  void close() {
    for (final book in _books.values) {
      book.close();
    }
  }
}
