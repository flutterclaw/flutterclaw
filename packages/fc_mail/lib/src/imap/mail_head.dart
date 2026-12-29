import 'dart:typed_data';

import '../message/mail_headers.dart';
import 'imap_connection.dart';
import 'imap_values.dart';

/// A message of a folder, as lists show it.
final class MailHead {
  const MailHead({
    required this.uid,
    required this.flags,
    required this.size,
    required this.headers,
  });

  final int uid;

  /// In lower case, such as `\seen`.
  final Set<String> flags;

  /// In bytes, with everything that is attached.
  final int size;
  final MailHeaders headers;

  bool get isRead => flags.contains(r'\seen');
  bool get isFlagged => flags.contains(r'\flagged');
  bool get isAnswered => flags.contains(r'\answered');

  /// A guess from its kind, made without reading the message.
  bool get hasFiles =>
      HeaderValue.parse(headers['content-type']).value == 'multipart/mixed';
}

/// What `FETCH` says about one message.
final class FetchedItems {
  FetchedItems._(this._items);

  /// Null for something else than the answer to a `FETCH`.
  static FetchedItems? of(ImapAnswer answer) {
    if (answer.name != 'FETCH') return null;
    final list = answer.values.firstOrNull;
    if (list is! List<Object?>) return null;
    return FetchedItems._({
      for (var i = 0; i + 1 < list.length; i += 2)
        (imapText(list[i]) ?? '').toUpperCase(): list[i + 1],
    });
  }

  final Map<String, Object?> _items;

  int? get uid => imapNumber(_items['UID']);
  int get size => imapNumber(_items['RFC822.SIZE']) ?? 0;

  Set<String> get flags => {
    if (_items['FLAGS'] case final List<Object?> flags)
      for (final flag in flags) ?imapText(flag)?.toLowerCase(),
  };

  /// The text that was asked for, whichever part it is.
  Uint8List? get body {
    for (final MapEntry(:key, :value) in _items.entries) {
      if (key.startsWith('BODY[') && value is Uint8List) return value;
    }
    return null;
  }

  bool get hasBody => _items.keys.any((key) => key.startsWith('BODY['));
}
