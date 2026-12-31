import 'dart:convert';

import 'fake_mail_server.dart';
import 'mail_peer.dart';

/// One client that hands in mail at [FakeMailServer].
final class FakeSmtp {
  FakeSmtp(this._mail, this._peer);

  final FakeMailServer _mail;
  final MailPeer _peer;
  String _from = '';
  final List<String> _to = [];

  static final RegExp _address = RegExp('<([^>]*)>');

  Future<void> serve() async {
    _peer.say('220 mail.example.com ESMTP');
    while (true) {
      final line = await _peer.readLine();
      if (line == null) return;
      final verb = line.split(' ').first.toUpperCase();
      _mail.commands.add(verb == 'AUTH' ? 'AUTH' : line);
      if (_hangsUp(line)) return;
      switch (verb) {
        case 'EHLO':
          _peer
            ..say('250-mail.example.com at your service')
            ..say('250-SIZE 36700160');
          if (!_peer.isEncrypted) _peer.say('250-STARTTLS');
          _peer.say(
            _peer.isEncrypted ? '250 AUTH LOGIN PLAIN XOAUTH2' : '250 8BITMIME',
          );
        case 'STARTTLS':
          _peer.say('220 Go ahead');
          await _peer.encrypt();
        case 'AUTH' when line.split(' ')[1].toUpperCase() == 'XOAUTH2':
          if (_mail.takesToken(line.split(' ').last)) {
            _peer.say('235 2.7.0 Accepted');
          } else {
            _peer.say('334 ${base64.encode(utf8.encode('{"status":"400"}'))}');
            await _peer.readLine();
            _peer.say('535 5.7.8 Username and Password not accepted');
          }
        case 'AUTH':
          final given = utf8.decode(base64.decode(line.split(' ').last));
          final [_, user, password] = given.split('\u0000');
          final isRight =
              _mail.users.contains(user) && password == _mail.password;
          _peer.say(isRight ? '235 2.7.0 Accepted' : _mail.smtpRefusal);
        case 'MAIL':
          _from = _address.firstMatch(line)![1]!;
          _to.clear();
          _peer.say('250 OK');
        case 'RCPT':
          final to = _address.firstMatch(line)![1]!;
          if (_mail.unknownRecipients.contains(to)) {
            _peer.say('550 5.1.1 No such user here');
          } else {
            _to.add(to);
            _peer.say('250 OK');
          }
        case 'DATA':
          _peer.say('354 Go on');
          if (!await _receive()) return;
        case 'QUIT':
          _peer.say('221 Bye');
          return;
        default:
          _peer.say('502 Unknown');
      }
    }
  }

  bool _hangsUp(String line) =>
      _mail.hangsUpAt != null && line.startsWith(_mail.hangsUpAt!);

  Future<bool> _receive() async {
    final lines = <String>[];
    while (true) {
      final line = await _peer.readLine();
      if (line == null) return false;
      if (line == '.') break;
      lines.add(line.startsWith('.') ? line.substring(1) : line);
    }
    final source = utf8.encode('${lines.join('\r\n')}\r\n');
    _mail.sent.add((from: _from, to: [..._to], mail: FakeMail(0, source, {})));
    if (_mail.keepsSent) {
      _mail.folders.values
          .where((folder) => folder.role == r'\Sent')
          .firstOrNull
          ?.add(source, {r'\seen'});
    }
    if (_hangsUp('.')) return false;
    _peer.say('250 2.0.0 OK queued');
    return true;
  }
}
