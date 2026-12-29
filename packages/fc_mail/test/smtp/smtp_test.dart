import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/src/smtp/smtp_session.dart' show dotStuffed;
import 'package:fc_mail/testing.dart';
import 'package:test/test.dart';

void main() {
  Future<SmtpSession> signIn(
    DialogServer server, {
    bool startsPlain = false,
    CancelToken? cancel,
  }) async {
    addTearDown(server.close);
    final session = await SmtpSession.open(
      MailServer('mail.example.com', 465, startsPlain: startsPlain),
      user: 'me@example.com',
      password: 'secret',
      cancel: cancel ?? CancelToken.never,
      network: server.network(),
    );
    addTearDown(session.close);
    return session;
  }

  Future<MailFailure> failure(Future<Object?> body) async {
    try {
      await body;
    } on MailFailure catch (failure) {
      return failure;
    }
    fail('It worked');
  }

  final message = Uint8List.fromList(
    utf8.encode('Subject: Hi\r\n\r\n.hidden\r\nBye'),
  );

  const signedIn = '''
    S: 220 mail.example.com ESMTP
    C: EHLO [127.0.0.1]
    S: 250-mail.example.com at your service, [192.0.2.1]
    S: 250-SIZE 100
    S: 250-8BITMIME
    S: 250-AUTH LOGIN PLAIN XOAUTH2 PLAIN-CLIENTTOKEN OAUTHBEARER XOAUTH
    S: 250 SMTPUTF8
    C: AUTH PLAIN AG1lQGV4YW1wbGUuY29tAHNlY3JldA==
    S: 235 2.7.0 Accepted
  ''';

  Future<void> send(SmtpSession session, {List<String>? to, Uint8List? text}) =>
      session.send(
        from: 'me@example.com',
        recipients: to ?? ['ana@example.com', 'bea@example.com'],
        message: text ?? message,
      );

  test('Gmail: signs in and hands a message in for everybody', () async {
    final server = await DialogServer.start('''
      $signedIn
      C: MAIL FROM:<me@example.com> SIZE=30
      S: 250 2.1.0 OK a1 - gsmtp
      C: RCPT TO:<ana@example.com>
      S: 250 2.1.5 OK a1 - gsmtp
      C: RCPT TO:<bea@example.com>
      S: 250 2.1.5 OK a1 - gsmtp
      C: DATA
      S: 354  Go ahead a1 - gsmtp
      C: Subject: Hi
      C:${' '}
      C: ..hidden
      C: Bye
      C: .
      S: 250 2.0.0 OK  1609750800 a1 - gsmtp
    ''');
    await send(await signIn(server));
    expect(server.surprises, isEmpty);
  });

  test('iCloud: encrypts first, and forgets what was said before', () async {
    final server = await DialogServer.start('''
      S: 220 smtp.mail.me.com iCloud SMTP
      C: EHLO [127.0.0.1]
      S: 250-smtp.mail.me.com
      S: 250-AUTH PLAIN
      S: 250 STARTTLS
      C: STARTTLS
      S: 220 2.0.0 Ready to start TLS
      TLS
      C: EHLO [127.0.0.1]
      S: 250-smtp.mail.me.com
      S: 250 AUTH LOGIN
      C: AUTH LOGIN
      S: 334 VXNlcm5hbWU6
      C: bWVAZXhhbXBsZS5jb20=
      S: 334 UGFzc3dvcmQ6
      C: c2VjcmV0
      S: 235 2.7.0 Authentication successful
    ''', startsPlain: true);
    await signIn(server, startsPlain: true);
    expect(server.surprises, isEmpty);
  });

  test('without STARTTLS the password never leaves the phone', () async {
    for (final rest in [
      'S: 250 AUTH PLAIN',
      'S: 250 STARTTLS\nC: STARTTLS\nS: 454 4.7.0 TLS not available',
    ]) {
      final server = await DialogServer.start('''
        S: 220 hello
        C: EHLO [127.0.0.1]
        S: 250-hello
        $rest
        C: nothing
      ''', startsPlain: true);
      final why = await failure(signIn(server, startsPlain: true));
      expect(why.problem, MailProblem.noEncryption);
      expect(server.surprises, isEmpty);
    }
  });

  test('says why it does not let somebody in', () async {
    for (final (reply, problem) in const [
      (
        '534-5.7.9 Application-specific password required.',
        MailProblem.appPasswordNeeded,
      ),
      (
        '535-5.7.8 Username and Password not accepted.',
        MailProblem.signInRefused,
      ),
      (
        '535-5.7.139 Authentication unsuccessful, basic authentication is '
            'disabled.',
        MailProblem.passwordsRefused,
      ),
      (
        '454-4.7.0 Too many login attempts, please try again later.',
        MailProblem.tryLater,
      ),
    ]) {
      final server = await DialogServer.start(
        '${signedIn.substring(0, signedIn.indexOf('S: 235'))}'
        'S: $reply\nS: ${reply.substring(0, 3)} more',
      );
      expect((await failure(signIn(server))).problem, problem, reason: reply);
    }
    final onlyTokens = await DialogServer.start('''
      S: 220 hello
      C: EHLO [127.0.0.1]
      S: 250-hello
      S: 250 AUTH XOAUTH2
    ''');
    expect(
      (await failure(signIn(onlyTokens))).problem,
      MailProblem.passwordsRefused,
    );
  });

  test('one address that is refused keeps everybody from getting it', () async {
    final server = await DialogServer.start('''
      $signedIn
      C: MAIL FROM:<me@example.com> SIZE=30
      S: 250 OK
      C: RCPT TO:<ana@example.com>
      S: 250 OK
      C: RCPT TO:<bea@example.com>
      S: 550 5.1.1 The email account that you tried to reach does not exist.
    ''');
    final why = await failure(send(await signIn(server)));
    expect(why.recipient, 'bea@example.com');
    expect(why.isUnknown, isFalse);
  });

  test('what is too large is not even begun', () async {
    final server = await DialogServer.start(signedIn);
    final why = await failure(send(await signIn(server), text: Uint8List(101)));
    expect(why.problem, MailProblem.tooLarge);
  });

  group('cut off', () {
    String until(String end) =>
        '''
      $signedIn
      C: MAIL FROM:<me@example.com> SIZE=30
      S: 250 OK
      C: RCPT TO:<ana@example.com>
      S: 250 OK
      C: DATA
      $end
    ''';

    test('before the end was sent, nothing was sent', () async {
      final server = await DialogServer.start(until('END'));
      final why = await failure(
        send(await signIn(server), to: ['ana@example.com']),
      );
      expect(why.isUnknown, isFalse);
    });

    test('after it, nobody knows', () async {
      final server = await DialogServer.start(until('S: 354 go\nC: ...\nEND'));
      final why = await failure(
        send(await signIn(server), to: ['ana@example.com']),
      );
      expect(why.isUnknown, isTrue);
    });

    test('by the user before the end, nothing was sent', () async {
      final cancel = CancelToken();
      final server = await DialogServer.start(until('C: nothing'));
      final session = await signIn(server, cancel: cancel);
      final sending = send(session, to: ['ana@example.com']);
      cancel.cancel();
      await expectLater(sending, throwsA(isA<CancelledException>()));
    });
  });

  test('a line with a dot does not end the message', () {
    String stuffed(String text) => utf8.decode(dotStuffed(utf8.encode(text)));
    expect(stuffed('.\r\n..\r\na.b\r\n'), '..\r\n...\r\na.b\r\n');
    expect(stuffed(''), '\r\n');
  });

  test('something else than a mail server is not understood', () async {
    for (final line in ['hello', '12', '1 2 3', 'x' * 9000]) {
      final server = await DialogServer.start('S: $line');
      final why = await failure(signIn(server));
      expect(why.problem, MailProblem.notUnderstood, reason: line);
    }
  });
}
