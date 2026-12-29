import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/api/mail.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

void main() {
  test('why an email account was refused reaches the screens', () async {
    final test = await TestPhone.start();
    final mail = test.now.mail;
    await expectLater(
      mail.connect(
        const MailSignUp(address: 'me@outlook.com', password: 'test-password'),
      ),
      throwsA(
        isA<Trouble>().having(
          (trouble) => trouble.mailFault?.problem,
          'problem',
          MailProblem.passwordsRefused,
        ),
      ),
    );
    expect(mail.all.value, isEmpty);
    final keychain = File('${test.root.path}/keychain');
    expect(
      keychain.existsSync() ? keychain.readAsStringSync() : '',
      isNot(contains('test-password')),
    );
  });

  test('all that is known about a refusal survives as a trouble', () {
    const fault = MailFault(
      MailProblem.signInRefused,
      says: 'Authentication failed.',
      host: 'smtp.example.com',
      isSending: true,
    );
    final back = Trouble(
      TroubleKind.refusedByMachine,
      detail: fault.says,
      reason: MailTrouble.reasonOf(fault),
      reasonDetails: MailTrouble.detailsOf(fault),
    ).mailFault!;
    expect(back.problem, fault.problem);
    expect(back.says, fault.says);
    expect(back.host, fault.host);
    expect(back.isSending, isTrue);
    expect(const Trouble(TroubleKind.offline).mailFault, isNull);
  });
}
