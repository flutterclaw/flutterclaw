import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../mail_failure.dart';
import '../message/mail_headers.dart';
import '../net/mail_network.dart';
import '../net/mail_server.dart';
import '../net/xoauth2.dart';
import '../sign_in_failure.dart';
import 'imap_connection.dart';
import 'imap_values.dart';
import 'mail_folder.dart';
import 'mail_head.dart';
import 'mail_query.dart';

/// An open folder.
final class OpenFolder {
  const OpenFolder(
    this.folder, {
    required this.count,
    required this.validity,
    required this.nextUid,
  });

  final MailFolder folder;
  final int count;

  /// The numbers of messages mean something only together with this one. When
  /// it changes, the server has numbered them anew.
  final int validity;

  /// The number the next message gets, if the server says so.
  final int? nextUid;
}

/// The text of a message as it was asked for.
typedef MailSource = ({MailHead head, Uint8List bytes});

/// Mail on a server, for somebody who is signed in.
///
/// Every method throws a [MailFailure] or a [CancelledException].
final class ImapSession {
  ImapSession._(this._connection, this._cancel) {
    _stopListening = _cancel.onCancel((_) => _connection.destroy());
  }

  final ImapConnection _connection;
  final CancelToken _cancel;
  late final void Function() _stopListening;
  OpenFolder? _open;
  bool _mayWrite = false;

  static const int _maxFound = 500000;

  static Future<ImapSession> open(
    MailServer server, {
    required String user,
    required String password,
    bool isToken = false,
    required CancelToken cancel,
    MailNetwork network = const MailNetwork(),
  }) async {
    final connection = await ImapConnection.open(
      server,
      network: network,
      cancel: cancel,
    );
    final session = ImapSession._(connection, cancel);
    try {
      await session._do(
        () => session._signIn(user, password, isToken: isToken),
      );
      return session;
    } on Object {
      session._stopListening();
      connection.destroy();
      rethrow;
    }
  }

  /// Runs [body]. When the token closed the connection in the middle of it, that
  /// is why it failed.
  Future<T> _do<T>(Future<T> Function() body) async {
    try {
      _cancel.throwIfCancelled();
      return await body();
    } on MailFailure catch (failure) {
      if (!failure.isUnknown) _cancel.throwIfCancelled();
      rethrow;
    }
  }

  Future<void> _signIn(
    String user,
    String password, {
    required bool isToken,
  }) async {
    final can = await _connection.abilities();
    final name = imapQuoted(user);
    final secret = imapQuoted(password);
    final mayPlain = can.contains('AUTH=PLAIN');
    final ImapReply reply;
    if (isToken) {
      final token = xoauth2(user, password);
      // A refusal is explained in a challenge first, which wants an empty line.
      var isSent = can.contains('SASL-IR');
      reply = await _connection.run(
        [isSent ? 'AUTHENTICATE XOAUTH2 $token' : 'AUTHENTICATE XOAUTH2'],
        answer: (_) async {
          if (isSent) return '';
          isSent = true;
          return token;
        },
      );
    } else if (!can.contains('LOGINDISABLED') &&
        name != null &&
        secret != null) {
      reply = await _connection.run(['LOGIN', name, secret]);
    } else if (mayPlain) {
      final token = base64.encode(utf8.encode('\u0000$user\u0000$password'));
      reply = can.contains('SASL-IR')
          ? await _connection.run(['AUTHENTICATE PLAIN', token])
          : await _connection.run([
              'AUTHENTICATE PLAIN',
            ], answer: (_) async => token);
    } else if (can.contains('LOGINDISABLED')) {
      throw MailFailure(MailProblem.passwordsRefused);
    } else {
      reply = await _connection.run([
        'LOGIN',
        name ?? utf8.encode(user),
        secret ?? utf8.encode(password),
      ]);
    }
    if (!reply.isOk) {
      // Some servers explain it in a line of its own in front.
      final hints = [
        for (final answer in reply.answers)
          if (answer.name == 'NO' || answer.name == 'BYE') ?answer.text,
      ];
      throw signInFailure([reply.text, ...hints].join(' '));
    }
    if (ImapAnswer.codeIn(reply.text).isEmpty) _connection.forgetAbilities();
    // Chinese services let nobody read who does not say which program it is.
    if ((await _connection.abilities()).contains('ID')) {
      await _connection.run(['ID ("name" "FlutterClaw" "version" "2")']);
    }
  }

  /// Every folder, with its role.
  Future<List<MailFolder>> folders() => _do(() async {
    final can = await _connection.abilities();
    final command = can.contains('SPECIAL-USE') && can.contains('LIST-EXTENDED')
        ? 'LIST "" "*" RETURN (SPECIAL-USE)'
        : can.contains('XLIST') && !can.contains('SPECIAL-USE')
        ? 'XLIST "" "*"'
        : 'LIST "" "*"';
    var reply = await _connection.run([command]);
    if (!reply.isOk) reply = await _connection.run(['LIST "" "*"']);
    if (!reply.isOk) throw failureOf(reply);
    return foldersOf([
      for (final answer in reply.answers)
        if (answer.name == 'LIST' || answer.name == 'XLIST') answer.values,
    ]);
  });

  /// Opens [folder], only for reading unless [toChange].
  Future<OpenFolder> select(MailFolder folder, {bool toChange = false}) =>
      _do(() async {
        final open = _open;
        if (open != null &&
            open.folder.wireName == folder.wireName &&
            (_mayWrite || !toChange)) {
          return open;
        }
        _open = null;
        final reply = await _connection.run([
          toChange ? 'SELECT' : 'EXAMINE',
          _folderName(folder),
        ]);
        if (!reply.isOk) {
          throw MailFailure(MailProblem.notFound, says: reply.text);
        }
        _mayWrite = toChange;
        return _open = OpenFolder(
          folder,
          count: reply.named('EXISTS').lastOrNull?.number ?? 0,
          validity:
              imapNumber(reply.code('UIDVALIDITY')?.elementAtOrNull(1)) ?? 0,
          nextUid: imapNumber(reply.code('UIDNEXT')?.elementAtOrNull(1)),
        );
      });

  static Object _folderName(MailFolder folder) =>
      imapQuoted(folder.wireName) ?? utf8.encode(folder.wireName);

  /// The numbers of the messages that fit [query], the newest first.
  Future<List<int>> search(MailQuery query) => _do(() async {
    final reply = await _connection.run(query.command);
    if (!reply.isOk) throw failureOf(reply);
    final first = query.firstUid ?? 0;
    final found = <int>{
      for (final answer in reply.named('SEARCH'))
        for (final value in answer.values)
          // Asked for those from one number on, servers also name the last one.
          if (imapNumber(value) case final uid? when uid >= first) uid,
    };
    if (found.length > _maxFound) throw MailFailure(MailProblem.tooLarge);
    return found.toList()..sort((a, b) => b.compareTo(a));
  });

  static const String _headItems =
      'UID FLAGS RFC822.SIZE BODY.PEEK[HEADER.FIELDS (DATE FROM TO CC REPLY-TO '
      'SUBJECT MESSAGE-ID REFERENCES CONTENT-TYPE)]';

  /// The heads of the messages [uids], in that order. Those that are gone are
  /// missing.
  Future<List<MailHead>> heads(List<int> uids) => _do(() async {
    if (uids.isEmpty) return const [];
    final found = await _fetchHeads('UID FETCH ${uids.join(',')}');
    return [for (final uid in uids) ?found[uid]];
  });

  /// The heads of the [count] messages that came last, after leaving out
  /// [skip] of them. The newest first.
  Future<List<MailHead>> newest(int count, {int skip = 0}) => _do(() async {
    final last = _opened.count - skip;
    if (last < 1) return const [];
    final first = last - count + 1 < 1 ? 1 : last - count + 1;
    final found = await _fetchHeads('FETCH $first:$last');
    return found.values.toList()..sort((a, b) => b.uid.compareTo(a.uid));
  });

  Future<Map<int, MailHead>> _fetchHeads(String command) async {
    final reply = await _connection.run([
      '$command ($_headItems)',
    ], maxLiteral: 256 * 1024);
    if (!reply.isOk) throw failureOf(reply);
    return {
      for (final head in reply.answers.map(_headIn).nonNulls) head.uid: head,
    };
  }

  static MailHead? _headIn(ImapAnswer answer) {
    final items = FetchedItems.of(answer);
    return items == null || !items.hasBody ? null : _headOf(items);
  }

  static MailHead? _headOf(FetchedItems items) {
    final uid = items.uid;
    if (uid == null) return null;
    return MailHead(
      uid: uid,
      flags: items.flags,
      size: items.size,
      headers: MailHeaders.parse(items.body ?? Uint8List(0)),
    );
  }

  /// The first [maxBytes] of the message [uid], without marking it as read. Null
  /// when it is gone.
  Future<MailSource?> fetch(int uid, {required int maxBytes}) => _do(() async {
    // "BODY[]" and not "RFC822", which iCloud answers with nothing.
    final reply = await _connection.run([
      'UID FETCH $uid (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.$maxBytes>)',
    ], maxLiteral: maxBytes + 1024);
    if (!reply.isOk) throw failureOf(reply);
    for (final answer in reply.answers) {
      final items = FetchedItems.of(answer);
      if (items == null || items.uid != uid || !items.hasBody) continue;
      final head = _headOf(items);
      if (head != null) {
        return (head: head, bytes: items.body ?? Uint8List(0));
      }
    }
    return null;
  });

  /// Sets or takes away [flag], such as `\Seen`.
  Future<void> mark(List<int> uids, String flag, {required bool isSet}) =>
      _do(() async {
        final sign = isSet ? '+' : '-';
        final reply = await _connection.run([
          'UID STORE ${uids.join(',')} ${sign}FLAGS.SILENT ($flag)',
        ], changes: true);
        if (!reply.isOk) throw failureOf(reply);
      });

  /// Moves messages of the open folder to [target]. Returns their numbers there
  /// by their old ones, as far as the server tells.
  Future<Map<int, int>> move(List<int> uids, MailFolder target) =>
      _do(() async {
        final can = await _connection.abilities();
        final set = uids.join(',');
        if (can.contains('MOVE')) {
          final reply = await _connection.run([
            'UID MOVE $set',
            _folderName(target),
          ], changes: true);
          if (!reply.isOk) throw failureOf(reply);
          return _copied(reply);
        }
        final copy = await _connection.run([
          'UID COPY $set',
          _folderName(target),
        ], changes: true);
        if (!copy.isOk) throw failureOf(copy);
        await _removeCopied(uids, can);
        return _copied(copy);
      });

  /// Takes messages out of the open folder after they were copied. A failure
  /// here leaves them in both, so what happened is not known.
  Future<void> _removeCopied(List<int> uids, Set<String> can) async {
    final set = uids.join(',');
    try {
      final reply = await _connection.run([
        'UID STORE $set +FLAGS.SILENT (\\Deleted)',
      ], changes: true);
      if (!reply.isOk) throw failureOf(reply);
      if (can.contains('UIDPLUS')) {
        final gone = await _connection.run(['UID EXPUNGE $set'], changes: true);
        if (!gone.isOk) throw failureOf(gone);
        return;
      }
      // The old command deletes everything that is marked, so it is left out
      // when somebody else has marked something. Programs hide what is marked.
      final marked = await _connection.run(['UID SEARCH DELETED']);
      final all = {
        for (final answer in marked.named('SEARCH'))
          ...answer.values.map(imapNumber),
      };
      if (marked.isOk && all.difference({...uids}).isEmpty) {
        await _connection.run(['EXPUNGE'], changes: true);
      }
    } on MailFailure catch (failure) {
      throw failure.asUnknown();
    }
  }

  static Map<int, int> _copied(ImapReply reply) {
    final code = reply.code('COPYUID');
    if (code == null || code.length < 4) return const {};
    final from = uidSet(imapText(code[2]));
    final to = uidSet(imapText(code[3]));
    return from.length == to.length ? Map.fromIterables(from, to) : const {};
  }

  /// Puts [message] into [folder], as one that was read.
  Future<void> append(MailFolder folder, Uint8List message) => _do(() async {
    final reply = await _connection.run([
      'APPEND',
      _folderName(folder),
      r'(\Seen)',
      message,
    ], changes: true);
    if (!reply.isOk) throw failureOf(reply);
  });

  /// Whether the open folder has the message with this id.
  Future<bool> hasMessage(String messageId) => _do(() async {
    final reply = await _connection.run([
      'UID SEARCH HEADER Message-ID',
      imapQuoted(messageId) ?? utf8.encode(messageId),
    ]);
    if (!reply.isOk) throw failureOf(reply);
    return reply.named('SEARCH').any((answer) => answer.values.isNotEmpty);
  });

  OpenFolder get _opened => _open ?? (throw StateError('No folder is open'));

  Future<void> close() async {
    _stopListening();
    await _connection.close();
  }
}

/// The numbers in a set such as `3:5,9`. A set that is far too large is empty.
List<int> uidSet(String? text) {
  final uids = <int>[];
  for (final part in (text ?? '').split(',')) {
    final ends = part.split(':').map(int.tryParse).toList();
    final first = ends.first;
    final last = ends.last;
    if (first == null || last == null) return const [];
    final low = first < last ? first : last;
    final high = first < last ? last : first;
    if (high - low + uids.length > 10000) return const [];
    for (var uid = low; uid <= high; uid++) {
      uids.add(uid);
    }
  }
  return uids;
}
