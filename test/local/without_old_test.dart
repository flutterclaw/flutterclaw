import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// The data of version 1 cannot be moved in, for now or for good.
void main() {
  /// The keychain does not answer until [TestPhone.readOldSecret] is changed.
  TestPhone blocked() {
    final test = TestPhone.empty()
      ..config = null
      ..readOldSecret = (_) async => throw Exception('The keychain is locked');
    Directory('${test.root.path}/old').createSync(recursive: true);
    File('${test.root.path}/old/config.json').writeAsStringSync(r'''
      {"agent_profiles": [{"id": "a1", "name": "Lobster"}],
       "provider_credentials": {
         "openai": {"api_key": "{\"$ref\": \"secrets/openai\"}"}},
       "gateway": {"enabled": false, "port": 0}}''');
    return test;
  }

  Set<String> names(ThisPhone phone) => {
    for (final agent in phone.agents.all.value) agent.name,
  };

  test('the user can begin without it, and it stays', () async {
    final test = blocked();
    final phone = await test.open();
    expect(
      phone.state.value,
      isA<PhoneBroken>().having(
        (state) => state.canStartWithoutOld,
        'canStartWithoutOld',
        isTrue,
      ),
    );

    test.config = const {};
    await phone.startWithoutOldVersion();
    expect(phone.state.value, isA<PhoneReady>());
    expect(names(phone), isNot(contains('Lobster')));
    await phone.accounts.connect('fake', key: 'sk-secret');
    expect(await phone.say('Hello'), 'ok');
    expect(File('${test.root.path}/old/config.json').existsSync(), isTrue);

    // The next start does not ask again.
    test.readOldSecret = null;
    final again = await test.reopen();
    expect(names(again), isNot(contains('Lobster')));
    final facts = await again.storage.facts();
    expect(facts.oldVersion, greaterThan(0));
    expect(facts.isOldVersionWaiting, isTrue);
    expect(phone.storage.oldVersionKeptUntil.value, isNull);
  });

  test('a second try that fails changes nothing', () async {
    final test = blocked()..config = const {};
    await test.make().startWithoutOldVersion();
    final phone = test.now;
    final before = names(phone);
    await expectLater(
      phone.storage.moveInOldVersion().drain<void>(),
      throwsA(isA<Trouble>()),
    );
    expect(phone.state.value, isA<PhoneReady>());
    expect(names(phone), before);
    expect(Directory(test.files.incoming).existsSync(), isFalse);
    expect((await phone.storage.facts()).isOldVersionWaiting, isTrue);
  });

  test('a second try that works brings it over, with its keys', () async {
    final test = blocked()..config = const {};
    await test.make().startWithoutOldVersion();
    await test.close();
    test.readOldSecret = (key) async => null;
    final phone = await test.open();
    final steps = await phone.storage.moveInOldVersion().toList();
    expect(steps.last.done, 1);
    expect(names(phone), contains('Lobster'));
    expect((phone.state.value as PhoneReady).movedIn, isNotNull);
    expect((await phone.storage.facts()).isOldVersionWaiting, isFalse);
    await phone.accounts.connect('fake', key: 'sk-secret');
    expect(await phone.say('Hello'), 'ok');
    expect(names(await test.reopen()), contains('Lobster'));
  });

  test('an agent that fails for another reason has no such way', () async {
    final phone = TestPhone.empty().make(
      start: (_) async => throw const FileSystemException('broken'),
    );
    await phone.restart();
    expect((phone.state.value as PhoneBroken).canStartWithoutOld, isFalse);
  });
}
