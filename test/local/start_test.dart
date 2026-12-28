import 'dart:async';
import 'dart:io';
import 'dart:isolate';

// The gateway keeps it to itself.
// ignore: implementation_imports
import 'package:fc_gateway/src/auth/client_store.dart' show TokenPurpose;
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show DeviceStatus, MigrationObstacle, MigrationPostponed;
import 'package:fc_runtime/testing.dart' show FakeHost;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/old_key.dart';
import 'package:flutterclaw/local/node/trouble_of.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:logging/logging.dart';

import 'support.dart';

LlmBackend _broken({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => throw const FileSystemException('Cannot open it');

LlmBackend _full({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => throw const FileSystemException(
  'Cannot write it',
  '/private/name',
  OSError('No space left on device', 28),
);

void main() {
  test('everything has a value before the agent works', () async {
    final test = TestPhone.empty();
    final phone = test.make();
    expect(phone.state.value, isA<PhoneStarting>());
    expect(phone.agents.all.value, isEmpty);
    expect(phone.accounts.models.value.model, isNull);
    expect(phone.connections.status.value.ports, isEmpty);
    expect(phone.settings['agent'], isNull);

    // Asked too early, it waits.
    final skills = phone.agents.skills('default');
    await phone.restart();
    expect(phone.state.value, isA<PhoneReady>());
    expect(phone.agents.all.value, hasLength(1));
    expect(phone.settings.all.value.hash, isNotEmpty);
    expect(await skills, isNotEmpty);
  });

  test('tells when the phone begins to save its battery', () async {
    final host = FakeHost();
    final test = TestPhone.empty()..host = host;
    final phone = await test.open();
    expect(phone.energy.value, const PhoneEnergy());
    host.status = const DeviceStatus(batteryPercent: 3);
    await phone.energy.changes.firstWhere((energy) => energy.isPaused);
    expect(phone.energy.value.reason, EnergyReason.emptyBattery);
  });

  test('says that the storage is full, and starts again', () async {
    final test = TestPhone.empty(llm: _full);
    final phone = await test.open();
    expect(
      phone.state.value,
      isA<PhoneBroken>()
          .having((state) => state.isStorageFull, 'full', isTrue)
          .having((state) => state.detail, 'detail', isNot(contains('/priv'))),
    );
    await expectLater(
      phone.agents.create(const AgentDraft(name: 'Ada')),
      throwsTrouble(TroubleKind.storageFull),
    );
  });

  test('another problem is not a full storage', () async {
    final test = TestPhone.empty(llm: _broken);
    final phone = await test.open();
    expect(
      phone.state.value,
      isA<PhoneBroken>().having((s) => s.isStorageFull, 'full', isFalse),
    );
    await expectLater(
      phone.agents.skills('default'),
      throwsTrouble(TroubleKind.notReady),
    );
  });

  test('coming back to the screen tries again', () async {
    final test = TestPhone.empty();
    var attempts = 0;
    final real = test.make();
    await real.close();
    late final TestPhone other;
    other = TestPhone.empty();
    final phone = other.make(
      start: (tell) async {
        if (attempts++ == 0) throw const FileSystemException('Locked');
        throw StateError('second');
      },
    );
    await phone.restart();
    await phone.resume();
    expect(attempts, 2);
    expect(phone.state.value, isA<PhoneBroken>());
  });

  test('two calls of restart are one start', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    await phone.agents.create(const AgentDraft(name: 'Ada'));
    final before = phone.node.value;
    await Future.wait([phone.restart(), phone.restart()]);
    expect(phone.state.value, isA<PhoneReady>());
    expect(phone.node.value, isNot(same(before)));
    expect(phone.agents.all.value, hasLength(2));
  });

  test('an agent that ends starts again once, and then waits', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    await phone.agents.create(const AgentDraft(name: 'Ada'));
    void end() => unawaited(
      phone
          .there((_) => Isolate.current.kill(priority: Isolate.immediate))
          .onError((_, _) {}),
    );
    final first = phone.node.value;
    final failure = expectLater(
      phone.there((_) => Completer<void>().future),
      throwsA(anything),
    );
    end();
    await failure;
    // What is asked meanwhile waits for the next one, and what is known stays
    // on the screen.
    await next(phone.state, (state) => state is PhoneStarting);
    expect(phone.agents.all.value, hasLength(2));
    expect(await phone.agents.skills('default'), isNotEmpty);
    expect(phone.state.value, isA<PhoneReady>());
    expect(phone.node.value, isNot(same(first)));

    final connections = phone.connections;
    await connections.setReach(GatewayReach.loopback);
    expect(connections.status.value.reach, GatewayReach.loopback);
    end();
    final broken = await next(phone.state, (state) => state is PhoneBroken);
    expect((broken as PhoneBroken).isStorageFull, isFalse);
    // Nobody listens any more, and nobody may be told so.
    expect(connections.status.value.reach, GatewayReach.off);
    await expectLater(
      phone.agents.skills('default'),
      throwsTrouble(TroubleKind.notReady),
    );
    await phone.restart();
    expect(phone.state.value, isA<PhoneReady>());
    await phone.agents.create(const AgentDraft(name: 'Bob'));
    expect(phone.agents.all.value, hasLength(3));
  });

  test('takes the data of version 1 over', () async {
    final test = TestPhone.empty()..config = null;
    Directory('${test.root.path}/old/workspace').createSync(recursive: true);
    File('${test.root.path}/old/workspace/SOUL.md').writeAsStringSync('Kind');
    File('${test.root.path}/old/config.json').writeAsStringSync('''
      {"agents": {"list": [
        {"id": "a1", "name": "Lobster", "isDefault": true}
      ]}, "gateway": {"enabled": false, "port": 0}}''');
    final phone = test.make();
    final states = <PhoneState>[];
    phone.state.changes.listen(states.add);
    await phone.restart();
    await pumpEventQueue();
    expect(states.first, isA<PhoneMovingIn>());
    final ready = phone.state.value as PhoneReady;
    expect(ready.movedIn!.counts.agents, greaterThan(0));

    // Also after the app was closed.
    final again = await test.reopen();
    expect((again.state.value as PhoneReady).movedIn, isNotNull);

    expect((await again.storage.facts()).oldVersion, greaterThan(0));
    expect(
      again.storage.oldVersionKeptUntil.value,
      ready.movedIn!.finishedAt.add(const Duration(days: 30)),
    );
    await again.storage.deleteOldVersion();
    expect(again.storage.oldVersionKeptUntil.value, isNull);
    expect((await again.storage.facts()).oldVersion, isNull);
    expect(again.agents.all.value, isNotEmpty);
  });

  test('the key of version 1 still opens the door, without power', () async {
    final test = TestPhone.empty()..config = null;
    test.readOldSecret = (key) async =>
        key == 'secret_gateway_token' ? 'token-of-the-old-gateway' : null;
    Directory('${test.root.path}/old').createSync(recursive: true);
    File('${test.root.path}/old/config.json').writeAsStringSync('''
      {"agents": {"list": [{"id": "a1", "name": "Lobster"}]},
       "gateway": {"enabled": false, "port": 0}}''');
    // An attempt that was interrupted after the key was made.
    await test.keychain.write(oldKeyName, 'token-of-the-old-gateway');
    final phone = await test.open();
    final clients = await phone.there(
      (node) => [
        for (final client in node.gateway.context.clients.clients)
          (
            client.label,
            client.canAdminister,
            node.gateway.context.clients
                    .verify(
                      'token-of-the-old-gateway',
                      purposes: {TokenPurpose.key},
                    )
                    ?.client
                    .id ==
                client.id,
          ),
      ],
    );
    expect(clients, [('Version 1', false, true)]);
    expect(await test.keychain.read(oldKeyName), isNull);
    await phone.restart();
    expect(phone.connections.clients.value, hasLength(1));
  });

  test('the log tells about the move', () async {
    final test = TestPhone.empty()..config = null;
    Directory('${test.root.path}/old').createSync(recursive: true);
    File('${test.root.path}/old/config.json').writeAsStringSync('{"agents": 1');
    final log = <LogRecord>[];
    final listening = Logger.root.onRecord.listen(log.add);
    await test.open();
    await listening.cancel();
    expect(log.map((record) => record.loggerName), contains('fc.migration'));
  });

  test('a phone that is too full says how much is missing', () {
    const postponed = MigrationPostponed(
      MigrationObstacle.storageFull,
      missingBytes: 330_100_000,
    );
    final trouble = troubleOf(postponed);
    expect(trouble.kind, TroubleKind.storageFull);
    expect(trouble.missingBytes, 330_100_000);
    // Rounded down, the next attempt would fail for a few bytes.
    expect(
      lookupWords(const Locale('en')).trouble(trouble),
      'This phone has too little space. Free up 331 MB, then try again.',
    );
  });

  test('starting says how much is missing', () async {
    final test = TestPhone.empty();
    final phone = test.make(
      start: (tell) => throw const MigrationPostponed(
        MigrationObstacle.storageFull,
        missingBytes: 5_000_000,
      ),
    );
    await phone.restart();
    expect(
      phone.state.value,
      isA<PhoneBroken>()
          .having((state) => state.isStorageFull, 'full', isTrue)
          .having((state) => state.missingBytes, 'missing', 5_000_000),
    );
  });

  test('nothing moves in on a new phone', () async {
    final test = TestPhone.empty()..config = null;
    final states = <PhoneState>[];
    Directory('${test.root.path}/old').createSync();
    Directory('${test.files.home}/agents').createSync(recursive: true);
    final phone = test.make();
    phone.state.changes.listen(states.add);
    await phone.restart();
    await pumpEventQueue();
    expect(states.single, isA<PhoneReady>());
    expect((states.single as PhoneReady).movedIn, isNull);
  });

  test('nothing waits for ever after closing', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    await test.close();
    await expectLater(
      phone.agents.create(const AgentDraft(name: 'Ada')),
      throwsTrouble(TroubleKind.notReady),
    );
  });
}
