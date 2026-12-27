import 'dart:async';
import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Matcher refusedWith(RefusalReason reason) => throwsA(
  isA<RuntimeRefusal>().having((refusal) => refusal.reason, 'reason', reason),
);

Future<LocalRuntime> openAt(String home) => LocalRuntime.open(
  home: home,
  host: FakeHost(),
  llm: ({required providers, required credentials, required environment}) =>
      ScriptedModel(),
  version: '2.0.0',
  httpClient: MockClient((_) async => http.Response('', 503)),
);

/// Files below [directory] this process holds open.
List<String> openFilesIn(Directory directory) => [
  for (final entry in Directory('/proc/self/fd').listSync(followLinks: false))
    if (entry is Link)
      if (_targetOf(entry) case final target?
          when target.startsWith(directory.resolveSymbolicLinksSync()))
        target,
];

String? _targetOf(Link link) {
  try {
    return link.targetSync();
  } on FileSystemException {
    return null; // The handle that listed the directory.
  }
}

/// Overwrites the first page of a table or an index, as failing flash memory
/// may do.
void damagePageOf(String name, String path) {
  final db = sqlite3.open(path);
  final page =
      db.select('SELECT rootpage FROM sqlite_master WHERE name = ?', [
            name,
          ]).single['rootpage']!
          as int;
  final size = db.select('PRAGMA page_size').single.columnAt(0) as int;
  db.close();
  File(path).openSync(mode: FileMode.append)
    ..setPositionSync((page - 1) * size)
    ..writeFromSync(List.filled(size, 0xAA))
    ..closeSync();
}

void main() {
  test('the first start is ready for a conversation', () async {
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      isConnected: false,
    );
    final runtime = phone.runtime;
    expect(runtime.phase, RuntimePhase.ready);
    expect(runtime.identity.version, '2.0.0');
    expect(runtime.identity.home, phone.home);
    final agent = runtime.agents.all.single;
    expect(agent.id, 'default');
    expect(agent.isDefault, isTrue);
    expect(Directory(agent.workspace).existsSync(), isTrue);
    expect(runtime.sessions.list(const SessionQuery()).sessions, isEmpty);
    expect(
      runtime.models.providers.where((provider) => provider.isConfigured),
      isEmpty,
    );
    expect(runtime.models.defaultModel, isNull);

    // Without a model it says so instead of trying.
    final end = await phone.ask('Hello');
    expect(end.status, TurnStatus.error);
    expect(end.failure, isNotNull);
    expect(phone.model.requests, isEmpty);

    await runtime.models.connect('fake', apiKey: 'test-key');
    expect('${runtime.models.defaultModel}', 'fake/fake-model');
    phone.model.says('Hi!');
    expect((await phone.ask('Hello again')).text, 'Hi!');
  });

  test('a home belongs to one runtime at a time', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    await expectLater(
      openAt(phone.home),
      refusedWith(RefusalReason.storageUnavailable),
    );
    // Another spelling is the same directory.
    await expectLater(
      openAt('${phone.home}/../home/'),
      refusedWith(RefusalReason.storageUnavailable),
    );
    phone.model.says('Still here');
    expect((await phone.ask('Hello?')).text, 'Still here');

    await phone.runtime.close();
    final next = await openAt(phone.home);
    expect(next.sessions.list(const SessionQuery()).sessions, hasLength(1));
    await next.close();
  });

  test('a home that cannot be used is refused and stays free', () async {
    final directory = Directory.systemTemp.createTempSync('fc_runtime_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final home = '${directory.path}/home';
    File(home).writeAsStringSync('a file is in the way');
    await expectLater(openAt(home), throwsA(isA<Exception>()));
    File(home).deleteSync();
    await (await openAt(home)).close();
  });

  test('a home is free again after a close that could not store '
      'anything', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.says('Noted.');
    await phone.ask('Remember the milk');
    kernelOf(phone.runtime).store.execute('PRAGMA query_only = ON');
    await phone.runtime.close();
    final next = await openAt(phone.home);
    expect(next.sessions.list(const SessionQuery()).sessions, hasLength(1));
    await next.close();
  });

  test('a listener that takes no events does not keep it from '
      'closing', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final subscription = phone.runtime.events.listen((_) {})..pause();
    addTearDown(subscription.cancel);
    phone.model.says('Noted.');
    await phone.ask('Remember the milk');
    await phone.runtime.close().timeout(const Duration(seconds: 5));
    await (await openAt(phone.home)).close();
  });

  test('a database that turns out to be damaged at the start is set '
      'aside', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.says('Noted.');
    await phone.ask('Remember the milk');
    await phone.runtime.close();
    damagePageOf('admissions_by_status', '${phone.home}/state.db');

    final next = await openAt(phone.home);
    expect(next.sessions.list(const SessionQuery()).sessions, isEmpty);
    expect(
      Directory(phone.home).listSync().map((entry) => entry.path),
      contains(contains('state.db.damaged-')),
    );
    expect(next.data.state.damagedCopy, isNotNull);
    await next.close();
    await (await openAt(phone.home)).close();
  });

  test('two runtimes one after the other share everything', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.says('Noted.');
    await phone.ask('Remember the milk');
    await phone.until(
      () => phone.runtime.sessions.find(phone.sessionId)!.title != null,
    );
    final session = phone.runtime.sessions.find(phone.sessionId)!;
    final installId = phone.runtime.identity.installId;
    final epoch = phone.runtime.identity.authorityEpoch;
    await phone.runtime.config.patch({
      'approvals': {'mode': 'smart'},
    });
    phone.runtime.storage.write('test.key', 'a');

    await phone.restart();
    final runtime = phone.runtime;
    expect(runtime.identity.installId, installId);
    expect(runtime.identity.authorityEpoch, epoch + 1);
    expect(runtime.sessions.find(session.id)!.title, session.title);
    expect(phone.transcript(), [
      'user: Remember the milk',
      'assistant: Noted.',
    ]);
    expect(runtime.agents.defaultAgent.approvalMode, ApprovalMode.smart);
    expect(runtime.storage.read('test.key'), 'a');
    phone.model.says('The milk.');
    expect((await phone.ask('What was it?')).text, 'The milk.');
    // The model saw the old conversation again.
    expect(phone.model.requests.last.messages, hasLength(3));
  });

  test('close can be called again and refuses new work', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final session = await phone.newSession();
    final runtime = phone.runtime;
    var isDone = false;
    runtime.events.listen((_) {}, onDone: () => isDone = true);
    await Future.wait([runtime.close(), runtime.close()]);
    await runtime.close();
    expect(runtime.phase, RuntimePhase.stopped);
    expect(isDone, isTrue);
    await expectLater(
      runtime.prompts.submit(
        PromptSubmission(sessionId: session.id, submissionId: 'x', text: 'x'),
        by: Principal.owner,
      ),
      throwsA(anything),
    );
  });

  test('close waits for a running answer as long as it was told to', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final gate = phone.model.waits(first: 'One ', then: 'two.');
    await phone.submit('Count');
    await gate.reached;
    final closing = phone.restart(grace: const Duration(seconds: 5));
    gate.open();
    await closing;
    expect(phone.transcript(), ['user: Count', 'assistant: One two.']);
    expect(phone.model.requests, hasLength(1));
  });

  test('an idle runtime has no timer and lets nothing run', () async {
    final time = FakeTime();
    await time.run(() async {
      final phone = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
      );
      phone.runtime.attachChannels(FakeChannels());
      phone.model
        ..calls('todo_list')
        ..says('Done.');
      await phone.ask('Do it');
      // The housekeeping belongs to the start.
      expect(time.running, [startsWith('runtime/housekeeping.dart')]);
      await time.elapse(const Duration(seconds: 20));
      time.forget();

      await time.elapse(const Duration(hours: 1));
      expect(time.wakes, isEmpty);
      expect(time.running, isEmpty);
      expect(phone.host.leases.held, isEmpty);
      expect(phone.host.wakes.at, isNull);

      // A routine sets an alarm of the phone, and one timer for the case that
      // the process is awake then.
      final at = time.clock.now().add(const Duration(days: 2));
      await phone.runtime.cron.create(
        CronDraft(agentId: 'default', prompt: 'Rain?', schedule: RunOnce(at)),
        by: Principal.owner,
      );
      await pumpEventQueue();
      expect(phone.host.wakes.at, isNotNull);
      expect(time.running, [startsWith('services/cron/cron_alarm.dart')]);

      await phone.restart();
      await time.elapse(const Duration(hours: 1));
      expect(time.wakes, isEmpty);
      expect(time.running, [startsWith('services/cron/cron_alarm.dart')]);
    });
  });

  test('nothing stays behind after close', () async {
    final time = FakeTime();
    await time.run(() async {
      final phone = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
      );
      final gate = phone.model.waits(first: 'Wait');
      await phone.submit('Hello');
      await gate.reached;
      expect(openFilesIn(phone.directory), isNotEmpty);
      await phone.runtime.close(grace: Duration.zero);
      expect(openFilesIn(phone.directory), isEmpty);
      expect(phone.host.leases.held, isEmpty);
      expect(phone.host.hasListeners, isFalse);
    });
    expect(time.running, isEmpty);
  }, testOn: 'linux');
}
