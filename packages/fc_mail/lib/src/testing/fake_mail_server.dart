import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../message/mail_message.dart';
import '../net/mail_network.dart';
import 'fake_imap.dart';
import 'fake_smtp.dart';
import 'mail_peer.dart';
import 'test_certificate.dart';

/// A message in a folder of [FakeMailServer].
final class FakeMail {
  FakeMail(this.uid, this.source, this.flags);

  final int uid;
  final Uint8List source;

  /// In lower case, such as `\seen`.
  final Set<String> flags;

  MailMessage get message => MailMessage.parse(source);
}

final class FakeMailFolder {
  FakeMailFolder({this.role, this.validity = 1});

  /// Such as `\Sent`.
  final String? role;
  int validity;
  int nextUid = 1;
  final List<FakeMail> mails = [];

  FakeMail add(Uint8List source, [Set<String> flags = const {}]) {
    final mail = FakeMail(nextUid++, source, {...flags});
    mails.add(mail);
    return mail;
  }
}

/// A mail service on this machine with one account, whose [network] leads there
/// whatever server is asked for.
///
/// ```dart
/// final mail = await FakeMailServer.start(tearDown: addTearDown);
/// mail.deliver(from: 'Ana <ana@example.com>', subject: 'Dinner', text: 'At 8?');
/// ```
final class FakeMailServer {
  FakeMailServer._();

  static Future<FakeMailServer> start({
    void Function(Future<void> Function() body)? tearDown,
  }) async {
    final fake = FakeMailServer._();
    for (final port in const [993, 143, 465, 587]) {
      fake._servers[port] = await listenFor((peer) {
        fake._peers.add(peer);
        return port == 993 || port == 143
            ? FakeImap(fake, peer).serve()
            : FakeSmtp(fake, peer).serve();
      }, startsPlain: port == 143 || port == 587);
    }
    tearDown?.call(fake.close);
    return fake;
  }

  final Map<int, ServerSocket> _servers = {};
  final Set<MailPeer> _peers = {};

  /// The names that get in.
  Set<String> users = {'me@example.com'};
  String password = 'test-password';

  /// The access tokens that get in with XOAUTH2.
  Set<String> tokens = {};

  /// Whether [sent] is the XOAUTH2 answer of a user with one of the [tokens].
  bool takesToken(String sent) {
    final parts = utf8.decode(base64.decode(sent)).split('\u0001');
    return parts.length > 1 &&
        users.contains(parts[0].replaceFirst('user=', '')) &&
        tokens.contains(parts[1].replaceFirst('auth=Bearer ', ''));
  }

  /// What a wrong password is answered with, by IMAP and by SMTP.
  String imapRefusal = '[AUTHENTICATIONFAILED] Invalid credentials';
  String smtpRefusal = '535 5.7.8 Authentication failed';

  Set<String> abilities = {
    'IMAP4REV1', 'AUTH=PLAIN', 'SASL-IR', 'SPECIAL-USE', 'LIST-EXTENDED', //
    'UIDPLUS', 'MOVE', 'ID',
  };

  /// Such as `Gmail`, which puts what is sent into "Sent" by itself.
  bool keepsSent = false;

  /// Addresses that get no mail.
  final Set<String> unknownRecipients = {};

  /// The connection ends when a line begins with it, before it is answered.
  /// `.` is the end of a message that is handed in.
  String? hangsUpAt;

  /// A command of a client that begins with it is never done, though the server
  /// says something all the time.
  String? neverEndsAt;

  /// Hosts nobody can connect to.
  final Set<String> unreachable = {};

  /// The hosts that were asked for, with their ports.
  final List<String> dialed = [];

  /// Commands of clients, without what they sign in with.
  final List<String> commands = [];

  /// What was handed in to be sent.
  final List<({String from, List<String> to, FakeMail mail})> sent = [];

  final Map<String, FakeMailFolder> folders = {
    'INBOX': FakeMailFolder(),
    'Sent': FakeMailFolder(role: r'\Sent'),
    'Drafts': FakeMailFolder(role: r'\Drafts'),
    'Archive': FakeMailFolder(role: r'\Archive'),
    'Junk': FakeMailFolder(role: r'\Junk'),
    'Trash': FakeMailFolder(role: r'\Trash'),
  };

  FakeMailFolder get inbox => folders['INBOX']!;

  MailNetwork get network => MailNetwork(
    dial: (host, port, _) async {
      dialed.add('$host:$port');
      if (unreachable.contains(host)) {
        throw const SocketException('Failed host lookup');
      }
      return Socket.connect(
        InternetAddress.loopbackIPv4,
        _servers[port]?.port ?? port,
      );
    },
    trusted: TestCertificate.client(),
    answerTime: const Duration(seconds: 10),
    deliveryTime: const Duration(seconds: 10),
  );

  /// Puts a plain message into the inbox.
  FakeMail deliver({
    String from = 'Ana <ana@example.com>',
    String to = 'me@example.com',
    String subject = 'Hello',
    String text = 'Hello',
    String? id,
    String more = '',
    Set<String> flags = const {},
  }) => inbox.add(
    utf8.encode(
      'From: $from\r\nTo: $to\r\nSubject: $subject\r\n'
      'Date: Mon, 4 Jan 2027 08:00:00 +0100\r\n'
      'Message-ID: ${id ?? '<m${inbox.nextUid}@example.com>'}\r\n'
      '$more'
      'MIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n'
      '${text.replaceAll('\n', '\r\n')}\r\n',
    ),
    flags,
  );

  Future<void> close() async {
    for (final server in _servers.values) {
      await server.close();
    }
    for (final peer in _peers) {
      await peer.close();
    }
  }
}
