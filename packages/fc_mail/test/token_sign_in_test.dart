import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeMailServer server;
  setUp(() async {
    server = await FakeMailServer.start(tearDown: addTearDown);
    server.tokens = {'access-token'};
  });

  const imap = MailServer('imap.example.com', 993, startsPlain: false);
  const smtp = MailServer('smtp.example.com', 465, startsPlain: false);

  Future<void> read(String token) async {
    final session = await ImapSession.open(
      imap,
      user: 'me@example.com',
      password: token,
      isToken: true,
      cancel: CancelToken(),
      network: server.network,
    );
    await session.close();
  }

  Future<void> send(String token) async {
    final session = await SmtpSession.open(
      smtp,
      user: 'me@example.com',
      password: token,
      isToken: true,
      cancel: CancelToken(),
      network: server.network,
    );
    await session.close();
  }

  final refused = throwsA(
    isA<MailFailure>().having(
      (failure) => failure.problem,
      'problem',
      MailProblem.signInRefused,
    ),
  );

  for (final (way, abilities) in [
    ('with the answer in the command', {'IMAP4rev1', 'SASL-IR'}),
    ('with the answer after it', {'IMAP4rev1'}),
  ]) {
    test('IMAP takes a token, $way', () async {
      server.abilities = abilities;
      await read('access-token');
      await expectLater(read('stale'), refused);
    });
  }

  test('SMTP takes a token', () async {
    await send('access-token');
    await expectLater(send('stale'), refused);
  });
}
