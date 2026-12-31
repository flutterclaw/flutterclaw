import 'dart:convert';
import 'dart:typed_data';

import '../imap/imap_session.dart' show uidSet;
import '../imap/imap_values.dart';
import '../message/mail_message.dart';
import 'fake_mail_server.dart';
import 'mail_peer.dart';

/// One client that reads mail at [FakeMailServer].
final class FakeImap {
  FakeImap(this._mail, this._peer);

  final FakeMailServer _mail;
  final MailPeer _peer;
  FakeMailFolder? _open;

  static final RegExp _announced = RegExp(r'\{(\d+)\}$');

  Future<void> serve() async {
    _peer.say('* OK IMAP4rev1 ready');
    while (true) {
      final pieces = await _command();
      if (pieces == null) return;
      final values = ImapValues(pieces);
      final tag = values.word() ?? '';
      var verb = (values.word() ?? '').toUpperCase();
      if (verb == 'UID') verb = 'UID ${(values.word() ?? '').toUpperCase()}';
      final shown = verb == 'LOGIN' || verb == 'AUTHENTICATE'
          ? verb
          : utf8.decode(pieces.first).substring(tag.length + 1);
      _mail.commands.add(shown);
      if (_mail.hangsUpAt != null && shown.startsWith(_mail.hangsUpAt!)) return;
      if (_mail.neverEndsAt case final slow? when shown.startsWith(slow)) {
        while (_peer.isOpen) {
          _peer.say('* OK Still working');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        return;
      }
      if (verb == 'STARTTLS') {
        _peer.say('$tag OK Begin');
        await _peer.encrypt();
        continue;
      }
      final rest = values.rest();
      final end =
          verb == 'AUTHENTICATE' &&
              imapText(rest.first)!.toUpperCase() == 'XOAUTH2'
          ? await _enterWithToken(rest)
          : _answer(verb, rest, utf8.decode(pieces.first));
      _peer.say('$tag $end');
      if (verb == 'LOGOUT') return;
    }
  }

  Future<List<Uint8List>?> _command() async {
    final pieces = <Uint8List>[];
    while (true) {
      final line = await _peer.readLine();
      if (line == null) return null;
      pieces.add(utf8.encode(line));
      final count = _announced.firstMatch(line)?[1];
      if (count == null) return pieces;
      _peer.say('+ Go on');
      final bytes = await _peer.readBytes(int.parse(count));
      if (bytes == null) return null;
      pieces.add(bytes);
    }
  }

  String _answer(String verb, List<Object?> values, String line) {
    switch (verb) {
      case 'CAPABILITY':
        _peer.say('* CAPABILITY ${_mail.abilities.join(' ')}');
      case 'LOGIN':
        return _enter(imapText(values[0]), imapText(values[1]));
      case 'AUTHENTICATE':
        final given = utf8.decode(base64.decode(imapText(values.last)!));
        final [_, user, password] = given.split('\u0000');
        return _enter(user, password);
      case 'ID' || 'LOGOUT' || 'NOOP':
        break;
      case 'LIST' || 'XLIST':
        for (final MapEntry(:key, :value) in _mail.folders.entries) {
          _peer.say(
            '* LIST (\\HasNoChildren${value.role == null ? '' : ' ${value.role}'}) '
            '"/" "$key"',
          );
        }
      case 'SELECT' || 'EXAMINE':
        final folder = _mail.folders[imapText(values.first)];
        if (folder == null) return 'NO [NONEXISTENT] Unknown mailbox';
        _open = folder;
        _peer
          ..say('* ${folder.mails.length} EXISTS')
          ..say('* OK [UIDVALIDITY ${folder.validity}] Ok')
          ..say('* OK [UIDNEXT ${folder.nextUid}] Ok');
      case 'UID SEARCH':
        final found = _open!.mails.where((mail) => _fits(mail, [...values]));
        _peer.say('* SEARCH ${found.map((mail) => mail.uid).join(' ')}');
      case 'FETCH' || 'UID FETCH':
        _fetch(imapText(values.first)!, line, byUid: verb == 'UID FETCH');
      case 'UID STORE':
        final flags = [
          for (final flag in values[2]! as List<Object?>)
            imapText(flag)!.toLowerCase(),
        ];
        for (final mail in _named(imapText(values[0]))) {
          if (imapText(values[1])!.startsWith('+')) {
            mail.flags.addAll(flags);
          } else {
            mail.flags.removeAll(flags);
          }
        }
      case 'UID COPY' || 'UID MOVE':
        return _copy(values, moves: verb == 'UID MOVE');
      case 'UID EXPUNGE':
        final gone = uidSet(imapText(values.first)).toSet();
        _open!.mails.removeWhere(
          (mail) => gone.contains(mail.uid) && mail.flags.contains(r'\deleted'),
        );
      case 'EXPUNGE':
        _open!.mails.removeWhere((mail) => mail.flags.contains(r'\deleted'));
      case 'APPEND':
        final folder = _mail.folders[imapText(values.first)];
        if (folder == null) return 'NO [TRYCREATE] Unknown mailbox';
        folder.add(values.last! as Uint8List, {r'\seen'});
      default:
        return 'BAD Unknown command';
    }
    return 'OK Done';
  }

  /// As Google does it: a wrong token is explained in a challenge, and the
  /// refusal comes after the empty answer.
  Future<String> _enterWithToken(List<Object?> values) async {
    var sent = values.length > 1 ? imapText(values[1]) : null;
    if (sent == null) {
      _peer.say('+ ');
      sent = await _peer.readLine();
    }
    if (_mail.takesToken(sent ?? '')) {
      return 'OK [CAPABILITY ${_mail.abilities.join(' ')}] Welcome';
    }
    _peer.say('+ ${base64.encode(utf8.encode('{"status":"400"}'))}');
    await _peer.readLine();
    return 'NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)';
  }

  String _enter(String? user, String? password) =>
      _mail.users.contains(user) && password == _mail.password
      ? 'OK [CAPABILITY ${_mail.abilities.join(' ')}] Welcome'
      : 'NO ${_mail.imapRefusal}';

  List<FakeMail> _named(String? set) {
    final uids = uidSet(set).toSet();
    return _open!.mails.where((mail) => uids.contains(mail.uid)).toList();
  }

  String _copy(List<Object?> values, {required bool moves}) {
    final target = _mail.folders[imapText(values[1])];
    if (target == null) return 'NO [TRYCREATE] Unknown mailbox';
    final mails = _named(imapText(values.first));
    final copies = [
      for (final mail in mails) target.add(mail.source, mail.flags),
    ];
    if (moves) mails.forEach(_open!.mails.remove);
    if (mails.isEmpty || !_mail.abilities.contains('UIDPLUS')) return 'OK Done';
    return 'OK [COPYUID ${target.validity} '
        '${mails.map((mail) => mail.uid).join(',')} '
        '${copies.map((mail) => mail.uid).join(',')}] Done';
  }

  bool _fits(FakeMail mail, List<Object?> keys) {
    final message = mail.message;
    String next() => imapText(keys.removeAt(0)) ?? '';
    bool names(String header) => message.headers
        .addresses(header)
        .join(' ')
        .toLowerCase()
        .contains(next().toLowerCase());
    while (keys.isNotEmpty) {
      final fits = switch (next().toUpperCase()) {
        'CHARSET' => next() == 'UTF-8',
        'ALL' => true,
        'UNSEEN' => !mail.flags.contains(r'\seen'),
        'DELETED' => mail.flags.contains(r'\deleted'),
        'SINCE' => next().isNotEmpty,
        'UID' => mail.uid >= int.parse(next().split(':').first),
        'FROM' => names('from'),
        'TO' => names('to'),
        'HEADER' => next().isNotEmpty && message.headers.messageId == next(),
        'TEXT' =>
          '${message.headers.subject} ${message.headers['from']} '
                  '${message.texts.map((text) => text.text).join(' ')}'
              .toLowerCase()
              .contains(next().toLowerCase()),
        _ => throw StateError('A search nobody knows'),
      };
      if (!fits) return false;
    }
    return true;
  }

  void _fetch(String set, String line, {required bool byUid}) {
    final mails = byUid
        ? _named(set)
        : [
            for (final number in uidSet(set))
              ?_open!.mails.elementAtOrNull(number - 1),
          ];
    final partial = RegExp(r'BODY\.PEEK\[\]<0\.(\d+)>').firstMatch(line);
    for (final mail in mails) {
      final bytes = partial == null
          ? splitHeaders(mail.source).$1
          : mail.source.sublist(
              0,
              int.parse(partial[1]!).clamp(0, mail.source.length),
            );
      final name = partial == null
          ? 'BODY[HEADER.FIELDS (DATE FROM TO)]'
          : 'BODY[]<0>';
      _peer
        ..sayBytes(
          utf8.encode(
            '* ${_open!.mails.indexOf(mail) + 1} FETCH (UID ${mail.uid} '
            'FLAGS (${mail.flags.join(' ')}) RFC822.SIZE ${mail.source.length} '
            '$name {${bytes.length}}\r\n',
          ),
        )
        ..sayBytes(bytes)
        ..say(')');
    }
  }
}
