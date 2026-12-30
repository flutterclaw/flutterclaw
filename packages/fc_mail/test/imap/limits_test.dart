import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/src/imap/imap_values.dart';
import 'package:fc_mail/src/imap/mailbox_name.dart';
import 'package:fc_mail/testing.dart';
import 'package:test/test.dart';

/// Servers that are broken, slow or not who they say they are.
void main() {
  Matcher fails(MailProblem problem) => throwsA(
    isA<MailFailure>().having((failure) => failure.problem, 'problem', problem),
  );

  Future<ImapSession> signIn(
    DialogServer server, {
    CancelToken? cancel,
    MailNetwork? network,
    String host = 'mail.example.com',
  }) {
    addTearDown(server.close);
    return ImapSession.open(
      MailServer(host, 993, startsPlain: false),
      user: 'me',
      password: 'secret',
      cancel: cancel ?? CancelToken.never,
      network: network ?? server.network(),
    );
  }

  const signedIn = '''
    S: * OK [CAPABILITY IMAP4rev1] ready
    C: a1 LOGIN "me" "secret"
    S: a1 OK [CAPABILITY IMAP4rev1] in
  ''';

  test('a server with the certificate of somebody else is left', () async {
    final server = await DialogServer.start(signedIn);
    await expectLater(
      signIn(server, host: 'mail.stranger.org'),
      fails(MailProblem.certificate),
    );
    await expectLater(
      signIn(server, network: server.network(trusted: SecurityContext())),
      fails(MailProblem.certificate),
    );
  });

  test('a server that is not there, silent or gone', () async {
    final silent = await DialogServer.start('C: nothing');
    await expectLater(
      signIn(
        silent,
        network: silent.network(answerTime: const Duration(milliseconds: 50)),
      ),
      fails(MailProblem.noAnswer),
    );
    final gone = await DialogServer.start('S: * OK ready\nEND');
    await expectLater(signIn(gone), fails(MailProblem.noAnswer));
    // The port of a server that has stopped can belong to another one already.
    final nobody = MailNetwork(
      dial: (_, _, _) => throw const SocketException('Connection refused'),
    );
    await expectLater(
      signIn(gone, network: nobody),
      fails(MailProblem.unreachable),
    );
  });

  test('a goodbye says why', () async {
    final server = await DialogServer.start('''
      S: * OK ready
      C: a1 CAPABILITY
      S: * BYE Too many connections from your address
      END
    ''');
    await expectLater(
      signIn(server),
      throwsA(
        isA<MailFailure>()
            .having(
              (failure) => failure.problem,
              'problem',
              MailProblem.tryLater,
            )
            .having((failure) => failure.says, 'says', contains('Too many')),
      ),
    );
  });

  test('something else than a mail server is not understood', () async {
    for (final line in [
      'HTTP/1.1 400 Bad Request',
      '* PREAUTH Signed in already',
      'x' * 70000,
    ]) {
      final server = await DialogServer.start('S: $line');
      await expectLater(
        signIn(server),
        throwsA(isA<MailFailure>()),
        reason: line,
      );
    }
  });

  test('more than was asked for is not taken', () async {
    for (final answer in [
      '* 1 FETCH (UID 1 BODY[]<0> {999999999}',
      '* 1 FETCH (UID 1 BODY[]<0> {5000}',
      '* 1 FETCH ${'(' * 100}${')' * 100}',
      '* 1 FETCH (UID 1 BODY[] "never closed',
    ]) {
      final server = await DialogServer.start('''
        $signedIn
        C: a2 UID FETCH 1 (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.10>)
        S: $answer
      ''');
      final session = await signIn(server);
      await expectLater(
        session.fetch(1, maxBytes: 10),
        throwsA(isA<MailFailure>()),
        reason: answer,
      );
    }
  });

  test('a message that is gone is none', () async {
    final server = await DialogServer.start('''
      $signedIn
      C: a2 UID FETCH 1 (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.10>)
      S: * 3 FETCH (FLAGS (\\Seen) UID 3)
      S: a2 OK done
    ''');
    final session = await signIn(server);
    addTearDown(session.close);
    expect(await session.fetch(1, maxBytes: 10), isNull);
  });

  test('stopping ends the wait', () async {
    final server = await DialogServer.start('''
      $signedIn
      C: a2 LIST "" "*"
    ''');
    final cancel = CancelToken();
    final session = await signIn(server, cancel: cancel);
    final folders = session.folders();
    cancel.cancel();
    await expectLater(folders, throwsA(isA<CancelledException>()));
    await expectLater(session.folders(), throwsA(isA<CancelledException>()));
  });

  group('values', () {
    List<Object?> read(List<String> pieces) => [
      for (final value in ImapValues(pieces.map(utf8.encode).toList()).rest())
        value is List<Object?> && value is! List<int> ? value : imapText(value),
    ];

    test('of every kind', () {
      expect(read([r'(\Seen) NIL "a \"b\" \\" 12 INBOX']), [
        [r'\Seen'], null, r'a "b" \', '12', 'INBOX', //
      ]);
      expect(read(['BODY[HEADER.FIELDS (DATE FROM)] {3}', 'a b', ' x']), [
        'BODY[HEADER.FIELDS (DATE FROM)]', 'a b', 'x', //
      ]);
      expect(read(['{3}']), ['{3}']);
      expect(read([')) a']), ['a']);
    });
  });

  test('names of folders in every language, there and back', () {
    // The example of RFC 3501.
    expect(
      decodeMailboxName('~peter/mail/&U,BTFw-/&ZeVnLIqe-'),
      '~peter/mail/台北/日本語',
    );
    expect(encodeMailboxName('台北/日本語'), '&U,BTFw-/&ZeVnLIqe-');
    for (final name in ['Müll & mehr', 'Рассылки', '📬 Post', 'a&b']) {
      expect(decodeMailboxName(encodeMailboxName(name)), name);
    }
    expect(decodeMailboxName('Müll'), 'Müll');
    expect(() => encodeMailboxName('a\r\nb'), throwsA(isA<MailFailure>()));
  });
}
