import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/testing.dart';
import 'package:test/test.dart';

/// Both protocols against a service that keeps mail.
void main() {
  late FakeMailServer mail;

  setUp(() async => mail = await FakeMailServer.start(tearDown: addTearDown));

  Future<ImapSession> imap({int port = 993}) async {
    final session = await ImapSession.open(
      MailServer.at('imap.example.com', port),
      user: 'me@example.com',
      password: 'test-password',
      cancel: CancelToken.never,
      network: mail.network,
    );
    addTearDown(session.close);
    return session;
  }

  test('reads, marks, moves and files mail', () async {
    mail
      ..deliver(subject: 'One')
      ..deliver(subject: 'Two', from: 'Bea <bea@example.com>', text: 'Grün')
      ..deliver(subject: 'Three', flags: {r'\seen'});
    final session = await imap(port: 143);
    final folders = await session.folders();
    MailFolder of(FolderRole role) =>
        folders.singleWhere((folder) => folder.role == role);
    await session.select(of(FolderRole.inbox), toChange: true);
    final newest = await session.newest(2);
    expect(newest.map((head) => head.headers.subject), ['Three', 'Two']);
    expect((await session.newest(2, skip: 2)).single.headers.subject, 'One');
    expect(await session.newest(2, skip: 3), isEmpty);
    expect(newest.first.isRead, isTrue);

    expect(await session.search(const MailQuery(onlyUnread: true)), [2, 1]);
    expect(await session.search(const MailQuery(text: 'grün')), [2]);
    expect(await session.search(const MailQuery(firstUid: 3)), [3]);
    final heads = await session.heads([2, 9, 1]);
    expect(heads.map((head) => head.uid), [2, 1]);

    await session.mark([2], r'\Seen', isSet: true);
    expect(mail.inbox.mails[1].flags, {r'\seen'});
    await session.mark([2], r'\Seen', isSet: false);
    expect(mail.inbox.mails[1].flags, isEmpty);

    expect(await session.move([1, 2], of(FolderRole.trash)), {1: 1, 2: 2});
    expect(mail.inbox.mails.single.uid, 3);
    await session.append(
      of(FolderRole.sent),
      utf8.encode('Message-ID: <a@b>\r\n\r\nHi'),
    );
    await session.select(of(FolderRole.sent));
    expect(await session.hasMessage('<a@b>'), isTrue);
    expect(await session.hasMessage('<c@d>'), isFalse);
  });

  test('sends mail', () async {
    final session = await SmtpSession.open(
      MailServer.at('smtp.example.com', 587),
      user: 'me@example.com',
      password: 'test-password',
      cancel: CancelToken.never,
      network: mail.network,
    );
    addTearDown(session.close);
    final draft = MailDraft(
      from: const MailAddress('me@example.com', 'Me'),
      to: const [MailAddress('ana@example.com')],
      bcc: const [MailAddress('bea@example.com')],
      subject: 'Größe',
      text: '.\nHi',
      date: DateTime.utc(2027),
      messageId: '<1@example.com>',
    );
    await session.send(
      from: draft.from.address,
      recipients: draft.recipients,
      message: draft.build(),
    );
    final sent = mail.sent.single;
    expect(sent.to, ['ana@example.com', 'bea@example.com']);
    expect(sent.mail.message.headers.subject, 'Größe');
    expect(sent.mail.message.texts.single.text.trim(), '.\nHi');
  });
}
