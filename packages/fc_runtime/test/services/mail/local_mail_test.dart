import 'dart:async';

import 'package:fc_mail/testing.dart';
import 'package:fc_runtime/src/services/mail/local_mail.dart';
import 'package:fc_runtime/src/services/mail/mail_settings.dart';

import '../../tools/support/tool_fixture.dart';

const String _published =
    '<clientConfig version="1.1"><emailProvider id="example.com">'
    '<incomingServer type="imap"><hostname>imap.example.com</hostname>'
    '<port>993</port><socketType>SSL</socketType>'
    '<username>%EMAILLOCALPART%</username></incomingServer>'
    '<outgoingServer type="smtp"><hostname>smtp.example.com</hostname>'
    '<port>465</port><socketType>SSL</socketType>'
    '<username>%EMAILADDRESS%</username></outgoingServer>'
    '</emailProvider></clientConfig>';

void main() {
  late FakeMailServer server;
  late ToolFixture fixture;
  setUp(() async {
    server = await FakeMailServer.start(tearDown: addTearDown);
    fixture = ToolFixture.create(network: server.network);
  });

  MailService mail() => fixture.kernel.mail;
  Map<String, String> keychain() => fixture.host.secrets.values;

  Matcher refusedWith(MailProblem problem, {bool? isSending}) => throwsA(
    isA<RuntimeRefusal>()
        .having((refusal) => MailFault.of(refusal)?.problem, 'why', problem)
        .having(
          (refusal) => MailFault.of(refusal)?.isSending,
          'sending',
          isSending ?? anything,
        ),
  );

  const servers = (
    imap: MailServer('imap.example.com', 993, startsPlain: false),
    smtp: MailServer('smtp.example.com', 587, startsPlain: true),
  );

  MailSignUp byHand({
    String address = 'me@example.com',
    String? password = 'test-password',
    MailServer? imap,
  }) => MailSignUp(
    address: address,
    password: password,
    name: 'Me',
    imap: imap ?? servers.imap,
    smtp: servers.smtp,
  );

  test('an account is stored when both servers let it in', () async {
    final account = await mail().connect(byHand());

    expect(account.id, 'me-example-com');
    expect(account.hasPassword, isTrue);
    expect(mail().accounts.single.smtp, servers.smtp);
    expect(mail().accounts.single.name, 'Me');
    expect(keychain()[MailSettings.secretOf(account.id)], 'test-password');
    expect(
      '${fixture.kernel.config.value(MailSettings.section)}',
      isNot(contains('test-password')),
    );
    expect(server.dialed, ['imap.example.com:993', 'smtp.example.com:587']);
  });

  test('nothing is stored when one of them does not', () async {
    await expectLater(
      mail().connect(byHand(password: 'wrong')),
      refusedWith(MailProblem.signInRefused, isSending: false),
    );
    server.unreachable.add('smtp.example.com');
    await expectLater(
      mail().connect(byHand()),
      refusedWith(MailProblem.unreachable, isSending: true),
    );
    expect(mail().accounts, isEmpty);
    expect(keychain(), isEmpty);
    expect(
      fixture.kernel.config.value(MailSettings.section),
      anyOf(isNull, isEmpty),
    );
  });

  test('the servers of a known service need nobody to enter them', () async {
    server.users = {'me@gmail.com'};
    await mail().connect(
      const MailSignUp(address: 'me@gmail.com', password: ' test-password '),
    );
    expect(server.dialed.first, 'imap.gmail.com:993');
  });

  test('spaces in a password for apps do not count', () async {
    server
      ..users = {'me@gmail.com'}
      ..password = 'abcdefghijklmnop';
    await mail().connect(
      const MailSignUp(
        address: 'me@gmail.com',
        password: 'abcd efgh\u00a0ijkl mnop',
      ),
    );
    expect(keychain().values, ['abcdefghijklmnop']);
  });

  test('a service that knows people by half of their address', () async {
    server.users = {'me', 'me@icloud.com'};
    await mail().connect(
      const MailSignUp(address: 'me@icloud.com', password: 'test-password'),
    );
    expect(mail().accounts.single.imapUser, 'me');
    expect(mail().accounts.single.smtpUser, isNull);

    server.users = {'me@icloud.com'};
    await mail().connect(
      const MailSignUp(address: 'me@icloud.com', password: 'test-password'),
    );
    expect(mail().accounts.single.imapUser, isNull);
  });

  test('a domain can say where its servers are', () async {
    server.users = {'me', 'me@example.com'};
    fixture.published['https://autoconfig.example.com/mail/config-v1.1.xml'
            '?emailaddress=me%40example.com'] =
        _published;
    fixture.published['https://example.com/.well-known/autoconfig/mail/'
            'config-v1.1.xml'] =
        _published;
    await mail().connect(
      const MailSignUp(address: 'me@example.com', password: 'test-password'),
    );
    final account = mail().accounts.single;
    expect(account.imapUser, 'me');
    server.password = 'another';
    await mail().connect(
      MailSignUp(
        address: account.address,
        password: 'another',
        imap: account.imap,
        smtp: account.smtp,
      ),
    );
    expect(mail().accounts.single.imapUser, 'me');
  });

  test('without servers it says so', () async {
    await expectLater(
      mail().connect(
        const MailSignUp(address: 'me@unknown.example', password: 'x'),
      ),
      refusedWith(MailProblem.notFound),
    );
    expect(server.dialed, isEmpty);
  });

  test('Microsoft is not even tried, whatever was entered', () async {
    for (final entered in [
      const MailSignUp(address: 'me@outlook.com', password: 'x'),
      byHand(
        address: 'me@company.example',
        imap: const MailServer(
          'outlook.office365.com',
          993,
          startsPlain: false,
        ),
      ),
    ]) {
      await expectLater(
        mail().connect(entered),
        refusedWith(MailProblem.passwordsRefused),
      );
    }
    expect(server.dialed, isEmpty);
  });

  test('offline nothing is asked', () async {
    fixture.host.status = const DeviceStatus(isOnline: false);
    await expectLater(
      mail().connect(byHand()),
      refusedWith(MailProblem.unreachable),
    );
    expect(server.dialed, isEmpty);
  });

  test('a password never goes to other servers than those it is for', () async {
    final account = await mail().connect(byHand());
    // Somebody changes the file.
    await fixture.configure({
      MailSettings.section: {
        account.id: {
          'imap': {'host': 'mail.example.com'},
        },
      },
    });
    expect(mail().accounts.single.hasPassword, isFalse);
    server.dialed.clear();
    await expectLater(mail().check(account.id), throwsA(isA<RuntimeRefusal>()));
    await expectLater(
      mail().connect(
        byHand(
          password: null,
          imap: const MailServer('mail.example.com', 993, startsPlain: false),
        ),
      ),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(server.dialed, isEmpty);
  });

  test('changes that leave the servers alone need no password', () async {
    final account = await mail().connect(byHand());
    await mail().connect(byHand(password: null));
    expect(mail().accounts.single.hasPassword, isTrue);
    await mail().rename(account.id, 'Ana');
    expect(mail().accounts.single.name, 'Ana');
    await mail().rename(account.id, ' ');
    expect(mail().accounts.single.name, isEmpty);
    expect(mail().accounts.single.hasPassword, isTrue);
  });

  test('what goes wrong is told until it works again', () async {
    final account = await mail().connect(byHand());
    server.password = 'another';
    await expectLater(
      mail().check(account.id),
      refusedWith(MailProblem.signInRefused),
    );
    expect(mail().accounts.single.fault?.problem, MailProblem.signInRefused);
    server.password = 'test-password';
    expect((await mail().check(account.id)).fault, isNull);
  });

  test('a server that never gets to the point does not answer', () async {
    void Function()? runOut;
    final mail = LocalMail(
      fixture.kernel,
      network: server.network,
      timers: (after, onFire) {
        expect(after, const Duration(minutes: 1));
        runOut = onFire;
        return Timer(Duration.zero, () {});
      },
    );
    addTearDown(mail.stop);
    Future<void> runsOut() async {
      while (!server.commands.any((line) => line.startsWith('LIST'))) {
        await Future<void>.delayed(Duration.zero);
      }
      runOut!();
    }

    final account = await mail.connect(byHand());
    server
      ..commands.clear()
      ..neverEndsAt = 'LIST';
    unawaited(runsOut());
    await expectLater(
      mail.check(account.id),
      refusedWith(MailProblem.noAnswer),
    );
    expect(mail.accounts.single.fault?.problem, MailProblem.noAnswer);
    server.commands.clear();
    unawaited(runsOut());
    await expectLater(
      mail.connect(byHand()),
      refusedWith(MailProblem.noAnswer),
    );
  });

  test('a removed account leaves nothing behind', () async {
    final account = await mail().connect(byHand());
    await mail().connect(
      MailSignUp(
        address: 'me@work.example',
        password: 'test-password',
        imap: servers.imap,
        smtp: servers.smtp,
        user: 'me@example.com',
      ),
    );
    expect(mail().accounts.map((account) => account.address), [
      'me@example.com',
      'me@work.example',
    ]);
    await mail().remove(account.id);
    expect(mail().accounts.single.address, 'me@work.example');
    expect(keychain().keys, [MailSettings.secretOf(mail().accounts.single.id)]);
  });
}
