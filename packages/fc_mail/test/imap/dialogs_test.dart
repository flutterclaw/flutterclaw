import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/testing.dart';
import 'package:test/test.dart';

/// What the big services answer, from their documentation, the examples of the
/// standards and what others have published.
void main() {
  Future<ImapSession> signIn(
    DialogServer server, {
    String user = 'me@example.com',
    String password = 'secret',
    bool startsPlain = false,
    CancelToken? cancel,
  }) async {
    addTearDown(server.close);
    final session = await ImapSession.open(
      MailServer('mail.example.com', 993, startsPlain: startsPlain),
      user: user,
      password: password,
      cancel: cancel ?? CancelToken.never,
      network: server.network(),
    );
    addTearDown(session.close);
    return session;
  }

  Future<MailFailure> refusal(Future<Object?> body) async {
    try {
      await body;
    } on MailFailure catch (failure) {
      return failure;
    }
    fail('It worked');
  }

  test('the example of RFC 3501', () async {
    final server = await DialogServer.start(r'''
      S: * OK IMAP4rev1 Service Ready
      C: a1 CAPABILITY
      S: * CAPABILITY IMAP4rev1 AUTH=PLAIN
      S: a1 OK CAPABILITY completed
      C: a2 LOGIN "mrc" "secret"
      S: a2 OK LOGIN completed
      C: a3 CAPABILITY
      S: * CAPABILITY IMAP4rev1
      S: a3 OK CAPABILITY completed
      C: a4 LIST "" "*"
      S: * LIST () "/" blurdybloop
      S: * LIST (\Noselect) "/" foo
      S: * LIST () "/" foo/bar
      S: * LIST () "/" INBOX
      S: a4 OK LIST completed
      C: a5 SELECT "INBOX"
      S: * 18 EXISTS
      S: * FLAGS (\Answered \Flagged \Deleted \Seen \Draft)
      S: * 2 RECENT
      S: * OK [UNSEEN 17] Message 17 is the first unseen message
      S: * OK [UIDVALIDITY 3857529045] UIDs valid
      S: * OK [UIDNEXT 4392] Predicted next UID
      S: a5 OK [READ-WRITE] SELECT completed
      C: a6 UID STORE 12 +FLAGS.SILENT (\Deleted)
      S: a6 OK +FLAGS completed
    ''');
    final session = await signIn(server, user: 'mrc');
    final folders = await session.folders();
    expect(folders.map((folder) => folder.path), [
      'blurdybloop', 'foo', 'foo/bar', 'INBOX', //
    ]);
    expect(folders[1].holdsMail, isFalse);
    final inbox = await session.select(folders.last, toChange: true);
    expect(inbox.count, 18);
    expect(inbox.validity, 3857529045);
    expect(inbox.nextUid, 4392);
    await session.mark([12], r'\Deleted', isSet: true);
    expect(server.surprises, isEmpty);
  });

  test('Gmail: folders in German, and a message with a text in it', () async {
    final server = await DialogServer.start(r'''
      S: * OK Gimap ready for requests from 192.0.2.1 a1mb1
      C: a1 CAPABILITY
      S: * CAPABILITY IMAP4rev1 UNSELECT IDLE NAMESPACE QUOTA ID XLIST CHILDREN X-GM-EXT-1 XYZZY SASL-IR AUTH=XOAUTH2 AUTH=PLAIN AUTH=PLAIN-CLIENTTOKEN AUTH=OAUTHBEARER
      S: a1 OK Thats all she wrote! a1mb1
      C: a2 LOGIN "me@gmail.com" "abcdefghijklmnop"
      S: * CAPABILITY IMAP4rev1 UNSELECT IDLE NAMESPACE QUOTA ID XLIST CHILDREN X-GM-EXT-1 UIDPLUS COMPRESS=DEFLATE ENABLE MOVE CONDSTORE ESEARCH UTF8=ACCEPT LIST-EXTENDED LIST-STATUS LITERAL- SPECIAL-USE APPENDLIMIT=35651584
      S: a2 OK me@gmail.com authenticated (Success)
      C: a3 CAPABILITY
      S: * CAPABILITY IMAP4rev1 UNSELECT IDLE NAMESPACE QUOTA ID XLIST CHILDREN X-GM-EXT-1 UIDPLUS MOVE LIST-EXTENDED SPECIAL-USE
      S: a3 OK Success
      C: a4 ID ("name" "FlutterClaw" "version" "2")
      S: * ID ("name" "GImap" "vendor" "Google, Inc.")
      S: a4 OK Success
      C: a5 LIST "" "*" RETURN (SPECIAL-USE)
      S: * LIST (\HasNoChildren) "/" "INBOX"
      S: * LIST (\HasChildren \Noselect) "/" "[Gmail]"
      S: * LIST (\All \HasNoChildren) "/" "[Gmail]/Alle Nachrichten"
      S: * LIST (\Drafts \HasNoChildren) "/" "[Gmail]/Entw&APw-rfe"
      S: * LIST (\HasNoChildren \Sent) "/" "[Gmail]/Gesendet"
      S: * LIST (\HasNoChildren \Junk) "/" "[Gmail]/Spam"
      S: * LIST (\HasNoChildren \Trash) "/" "[Gmail]/Papierkorb"
      S: a5 OK Success
      C: a6 EXAMINE "INBOX"
      S: * FLAGS (\Answered \Flagged \Draft \Deleted \Seen $NotPhishing $Phishing)
      S: * OK [PERMANENTFLAGS ()] Flags permitted.
      S: * OK [UIDVALIDITY 1] UIDs valid.
      S: * 2 EXISTS
      S: * 0 RECENT
      S: * OK [UIDNEXT 8] Predicted next UID.
      S: a6 OK [READ-ONLY] INBOX selected. (Success)
      C: a7 UID SEARCH UNSEEN FROM "ana"
      S: * SEARCH 7 5
      S: a7 OK SEARCH completed (Success)
      C: a8 UID FETCH 7 (UID FLAGS RFC822.SIZE BODY.PEEK[]<0.1000>)
      S: * 2 FETCH (UID 7 RFC822.SIZE 40 FLAGS ($NotPhishing) BODY[]<0> {40}
      S: Subject: Hi
      S: From: ana@example.com
      S:
      S: Hi)
      S: a8 OK Success
    ''');
    final session = await signIn(
      server,
      user: 'me@gmail.com',
      password: 'abcdefghijklmnop',
    );
    final folders = await session.folders();
    final drafts = folders.singleWhere(
      (folder) => folder.role == FolderRole.drafts,
    );
    expect(drafts.path, '[Gmail]/Entwürfe');
    expect(
      folders.singleWhere((folder) => folder.role == FolderRole.trash).path,
      '[Gmail]/Papierkorb',
    );
    await session.select(folders.first);
    final found = await session.search(
      const MailQuery(from: 'ana', onlyUnread: true),
    );
    expect(found, [7, 5]);
    final mail = await session.fetch(7, maxBytes: 1000);
    expect(server.surprises, isEmpty);
    expect(mail!.head.headers.subject, 'Hi');
    expect(mail.head.isRead, isFalse);
  });

  group('who is not let in', () {
    Future<MailFailure> refused(String reply, {String before = ''}) async {
      final server = await DialogServer.start('''
        S: * OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] ready
        C: a1 LOGIN "me@example.com" "secret"
        $before
        S: a1 $reply
      ''');
      return refusal(signIn(server));
    }

    test('hears why', () async {
      for (final (reply, problem) in const [
        // Gmail
        (
          'NO [ALERT] Application-specific password required: '
              'https://support.google.com/accounts/answer/185833 (Failure)',
          MailProblem.appPasswordNeeded,
        ),
        (
          'NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)',
          MailProblem.signInRefused,
        ),
        (
          'NO [ALERT] Your account is not enabled for IMAP use. Please visit '
              'your Gmail settings page and enable your account for IMAP access.'
              ' (Failure)',
          MailProblem.accessOff,
        ),
        ('NO [ALERT] Too many simultaneous connections.', MailProblem.tryLater),
        // iCloud, Yahoo
        (
          'NO [AUTHENTICATIONFAILED] Authentication Failed',
          MailProblem.signInRefused,
        ),
        (
          'NO [AUTHENTICATIONFAILED] LOGIN Invalid credentials',
          MailProblem.signInRefused,
        ),
        ('NO [LIMIT] LOGIN Rate limit hit.', MailProblem.tryLater),
        // Microsoft 365
        ('NO LOGIN failed: BasicAuthBlocked', MailProblem.passwordsRefused),
        // QQ
        (
          'NO Login fail. Please using authorized code to login.',
          MailProblem.appPasswordNeeded,
        ),
        // Dovecot
        (
          'NO [UNAVAILABLE] Temporary authentication failure.',
          MailProblem.tryLater,
        ),
      ]) {
        final failure = await refused(reply);
        expect(failure.problem, problem, reason: reply);
        expect('$failure', isNot(contains('secret')));
      }
    });

    test('also when it stands in a line of its own', () async {
      final failure = await refused(
        'NO [AUTHENTICATIONFAILED] Failure',
        before:
            'S: * NO [WEBALERT https://example.com] Your account is not enabled '
            'for IMAP use',
      );
      expect(failure.problem, MailProblem.accessOff);
    });
  });

  test('NetEase: says which program it is before it reads', () async {
    final server = await DialogServer.start('''
      S: * OK Coremail System IMap Server Ready(163com[10774b260cc7a37d26d71b52404dcf5c])
      C: a1 CAPABILITY
      S: * CAPABILITY IMAP4rev1 XLIST SPECIAL-USE ID LITERAL+ STARTTLS XAPPLEPUSHSERVICE UIDPLUS X-CM-EXT-1
      S: a1 OK CAPABILITY completed
      C: a2 LOGIN "me@163.com" "secret"
      S: a2 OK LOGIN completed
      C: a3 CAPABILITY
      S: * CAPABILITY IMAP4rev1 XLIST SPECIAL-USE ID UIDPLUS
      S: a3 OK CAPABILITY completed
      C: a4 ID ("name" "FlutterClaw" "version" "2")
      S: * ID NIL
      S: a4 OK ID completed
      C: a5 LIST "" "*"
      S: * LIST () "/" "INBOX"
      S: * LIST (\\Drafts) "/" "&g0l6P3ux-"
      S: * LIST (\\Sent) "/" "&XfJT0ZAB-"
      S: * LIST (\\Trash) "/" "&XfJSIJZk-"
      S: a5 OK LIST Completed
    ''');
    final session = await signIn(server, user: 'me@163.com');
    expect((await session.folders()).map((folder) => folder.path), [
      'INBOX', '草稿箱', '已发送', '已删除', //
    ]);
    expect(server.surprises, isEmpty);
  });

  test('a server with STARTTLS says nothing of worth before it', () async {
    final server = await DialogServer.start('''
      S: * OK [CAPABILITY IMAP4rev1 STARTTLS LOGINDISABLED] Dovecot ready.
      C: a1 STARTTLS
      S: a1 OK Begin TLS negotiation now.
      TLS
      C: a2 CAPABILITY
      S: * CAPABILITY IMAP4rev1 SASL-IR AUTH=PLAIN
      S: a2 OK Pre-login capabilities listed, post-login capabilities have more.
      C: a3 LOGIN "me@example.com" "secret"
      S: a3 OK [CAPABILITY IMAP4rev1 UIDPLUS] Logged in
    ''', startsPlain: true);
    await signIn(server, startsPlain: true);
    expect(server.surprises, isEmpty);
  });

  test('without STARTTLS the password never leaves the phone', () async {
    final server = await DialogServer.start('''
      S: * OK ready
      C: a1 STARTTLS
      S: a1 BAD Unknown command
      C: nothing
    ''', startsPlain: true);
    final failure = await refusal(signIn(server, startsPlain: true));
    expect(failure.problem, MailProblem.noEncryption);
    expect(server.surprises, isEmpty);
  });

  test('words smuggled in before the encryption end the connection', () async {
    final server = await DialogServer.start('''
      S: * OK ready
      C: a1 STARTTLS
      S: a1 OK Begin\r\n* CAPABILITY IMAP4rev1 AUTH=PLAIN
      TLS
    ''', startsPlain: true);
    final failure = await refusal(signIn(server, startsPlain: true));
    expect(failure.problem, MailProblem.noEncryption);
  });

  test('a password with other letters goes another way', () async {
    final server = await DialogServer.start('''
      S: * OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] ready
      C: a1 AUTHENTICATE PLAIN
      S: +
      C: AG1lQGV4YW1wbGUuY29tAHDDpHNz
      S: a1 OK [CAPABILITY IMAP4rev1] Logged in
    ''');
    await signIn(server, password: 'päss');
    expect(server.surprises, isEmpty);
  });

  test('a search for other letters is sent as UTF-8', () async {
    final server = await DialogServer.start('''
      S: * OK [CAPABILITY IMAP4rev1] ready
      C: a1 LOGIN "me@example.com" "secret"
      S: a1 OK [CAPABILITY IMAP4rev1] in
      C: a2 UID SEARCH CHARSET UTF-8 SINCE 4-Jan-2027 FROM "a\\"b" TEXT {5}
      S: + go
      C: grün
      S: * SEARCH
      S: a2 OK done
    ''');
    final session = await signIn(server);
    final found = await session.search(
      MailQuery(from: 'a"b', text: 'grün', since: DateTime(2027, 1, 4)),
    );
    expect(found, isEmpty);
    expect(server.surprises, isEmpty);
  });

  group('moving', () {
    Future<ImapSession> opened(String abilities, String rest) async {
      final server = await DialogServer.start('''
        S: * OK [CAPABILITY IMAP4rev1] ready
        C: a1 LOGIN "me@example.com" "secret"
        S: a1 OK [CAPABILITY IMAP4rev1 $abilities] in
        C: a2 SELECT "INBOX"
        S: * 2 EXISTS
        S: a2 OK open
        $rest
      ''');
      addTearDown(() => expect(server.surprises, isEmpty));
      final session = await signIn(server);
      await session.select(
        const MailFolder(path: 'INBOX', wireName: 'INBOX'),
        toChange: true,
      );
      return session;
    }

    const target = MailFolder(path: 'foo', wireName: 'foo');

    test('with MOVE, as in RFC 6851', () async {
      final session = await opened('MOVE UIDPLUS', '''
        C: a3 UID MOVE 42,43 "foo"
        S: * OK [COPYUID 432432 42:43 1202:1203]
        S: * 22 EXPUNGE
        S: a3 OK Done
      ''');
      expect(await session.move([42, 43], target), {42: 1202, 43: 1203});
    });

    test('without it copies, marks and removes only these', () async {
      final session = await opened('UIDPLUS', r'''
        C: a3 UID COPY 42 "foo"
        S: a3 OK [COPYUID 1 42 9] Done
        C: a4 UID STORE 42 +FLAGS.SILENT (\Deleted)
        S: a4 OK Done
        C: a5 UID EXPUNGE 42
        S: * 1 EXPUNGE
        S: a5 OK Done
      ''');
      expect(await session.move([42], target), {42: 9});
    });

    test('on an old server deletes nothing that others have marked', () async {
      final session = await opened('', r'''
        C: a3 UID COPY 42 "foo"
        S: a3 OK Done
        C: a4 UID STORE 42 +FLAGS.SILENT (\Deleted)
        S: a4 OK Done
        C: a5 UID SEARCH DELETED
        S: * SEARCH 41 42
        S: a5 OK Done
      ''');
      expect(await session.move([42], target), isEmpty);
    });

    test('that was cut off is not known, one that was refused is', () async {
      final cut = await opened('MOVE', '''
        C: a3 UID MOVE 42 "foo"
        END
      ''');
      expect((await refusal(cut.move([42], target))).isUnknown, isTrue);
      final refused = await opened('MOVE', '''
        C: a3 UID MOVE 42 "foo"
        S: a3 NO [TRYCREATE] No such mailbox
      ''');
      final failure = await refusal(refused.move([42], target));
      expect(failure.isUnknown, isFalse);
      expect(failure.problem, MailProblem.notFound);
    });
  });
}
