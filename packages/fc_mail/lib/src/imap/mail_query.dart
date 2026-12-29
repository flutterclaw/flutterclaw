import 'dart:convert';

import '../message/mail_date.dart';
import 'imap_values.dart';

/// Which messages of a folder to look for. All of it has to fit.
final class MailQuery {
  const MailQuery({
    this.from,
    this.to,
    this.text,
    this.since,
    this.onlyUnread = false,
    this.firstUid,
  });

  /// A part of an address or a name.
  final String? from;
  final String? to;

  /// Words anywhere in the message.
  final String? text;

  /// The day it arrived, or later.
  final DateTime? since;
  final bool onlyUnread;

  /// Messages that arrived before this one are left out.
  final int? firstUid;

  bool get isEverything =>
      from == null &&
      to == null &&
      text == null &&
      since == null &&
      !onlyUnread &&
      firstUid == null;

  /// The command, as the parts of `ImapConnection.run`.
  List<Object> get command {
    final keys = <Object>[
      if (firstUid case final uid?) 'UID $uid:*',
      if (onlyUnread) 'UNSEEN',
      if (since case final day?) 'SINCE ${formatSearchDay(day)}',
      if (from case final text?) ...['FROM', _written(text)],
      if (to case final text?) ...['TO', _written(text)],
      if (text case final text?) ...['TEXT', _written(text)],
      if (isEverything) 'ALL',
    ];
    return [
      'UID SEARCH',
      if (keys.any((key) => key is List<int>)) 'CHARSET UTF-8',
      ...keys,
    ];
  }

  static Object _written(String text) =>
      imapQuoted(text) ?? utf8.encode(text.replaceAll('\u0000', ''));
}
