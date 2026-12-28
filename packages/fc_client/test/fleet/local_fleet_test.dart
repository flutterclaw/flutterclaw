import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/fleet/client_paths.dart';
import 'package:fc_client/src/fleet/local_fleet.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/api.dart';
import 'fakes.dart';

const _secret = 'secret-key-of-this-test';

const _found = FoundMachine(
  kind: MachineKind.hermes,
  address: 'http://192.168.1.5:9120',
  name: 'studio',
  secret: _secret,
);

/// Completes when [condition] is true.
Future<void> until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) fail('It never happens');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late Directory directory;
  late ManualClock clock;
  late FakeTimers timers;
  late FakeKeyStore keys;
  late List<FakeMachine> made;
  late LocalFleet fleet;

  LocalFleet open({bool hasPhone = false, bool hasHermes = true}) {
    ManagedMachine make(MachineRecord record, MachineContext context) {
      final machine = FakeMachine(record, context);
      made.add(machine);
      return machine;
    }

    return fleet = LocalFleet(
      paths: ClientPaths(
        directory: directory.path,
        passing: [p.join(directory.path, 'tmp')],
      ),
      factories: {
        if (hasPhone) MachineKind.phone: make,
        if (hasHermes) MachineKind.hermes: make,
      },
      keyStore: keys,
      deviceName: 'Phone',
      appVersion: '2.0.0',
      isAndroid: true,
      clock: clock,
      startTimer: timers.start,
    );
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_client_fleet');
    clock = ManualClock();
    timers = FakeTimers(clock);
    keys = FakeKeyStore();
    made = [];
    open();
  });
  tearDown(() async {
    await fleet.close();
    directory.deleteSync(recursive: true);
  });

  /// Signs in and returns the machine.
  Future<FakeMachine> join([FoundMachine found = _found]) async {
    fleet.signIn(found, SignInWay.key);
    final machine = made.last;
    machine.signIns.single.live.value = SignInDone(machine);
    await until(() => fleet.find(machine.id) != null);
    return machine;
  }

  /// All that the database holds, with a connection of its own.
  Map<String, int> rows() {
    final db = ClientDb.open(p.join(directory.path, 'client.db'));
    try {
      return {
        for (final row in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%'",
        ))
          if (db.selectOne('SELECT count(*) AS n FROM ${row['name']}')
              case final count?)
            if ((count['n'] as int) > 0)
              row['name'] as String: count['n'] as int,
      };
    } finally {
      db.close();
    }
  }

  void fill(FakeMachine machine) {
    final chat = ChatRef(machineId: machine.id, agentId: 'main', chatId: '1');
    final file = File(p.join(directory.path, 'tmp', 'a.txt'))
      ..createSync(recursive: true)
      ..writeAsStringSync('content');
    machine.context.memory
      ..setFact(machine.id, 'info', {'name': 'studio'})
      ..saveChats(machine.id, [ChatSummary(ref: chat, title: 'One')])
      ..savePage(
        chat,
        const RememberedPage(
          rows: [
            {'text': 'hello'},
          ],
        ),
      )
      ..saveDraft(chat, const ChatMessage(text: 'draft'));
    machine.context.outbox.add(
      chat,
      ChatMessage(
        text: 'wait for me',
        files: [
          LocalFile(
            id: 'file',
            path: file.path,
            name: 'a.txt',
            mimeType: 'text/plain',
            size: file.lengthSync(),
            read: (path) => File(path).openRead(),
          ),
        ],
      ),
      mode: SendMode.now,
    );
  }

  group('sign-in', () {
    test('adds the machine, for this and the next start', () async {
      fleet.isForeground = true;
      final signIn = fleet.signIn(_found, SignInWay.key);
      final states = <SignInState>[];
      signIn.state.changes.listen(states.add);
      final machine = made.single;
      expect(machine.signIns.single.key, _secret);
      expect(fleet.machines.value, isEmpty);
      expect(machine.isAwake, isFalse);
      await machine.context.keys.write('token', _secret);

      machine.signIns.single.live.value = const SignInWaitsForApproval();
      machine.signIns.single.live.value = SignInDone(machine);
      await until(() => states.length == 2);
      expect(states.first, isA<SignInWaitsForApproval>());
      expect((states.last as SignInDone).machine, same(machine));
      expect(fleet.machines.value, [machine]);
      expect(machine.isAwake, isTrue);
      expect(machine.calls, ['front', 'wake']);

      await fleet.close();
      expect(machine.calls.last, 'close');
      made.clear();
      open();
      final again = made.single;
      expect(fleet.machines.value, [again]);
      expect(again.record.id, machine.id);
      expect(again.record.address, _found.address);
      expect(again.record.addedAt, clock.now());
      expect(await again.context.keys.read('token'), _secret);
      expect(again.isAwake, isFalse);
    });

    test('that succeeds behind the browser connects for a while', () async {
      final machine = await join();
      expect(machine.isAwake, isTrue);
      expect(timers.active, 1);
      timers.pass(const Duration(minutes: 1));
      expect(machine.isAwake, isFalse);
      expect(timers.active, 0);
    });

    test('that fails or is given up leaves nothing', () async {
      for (final isCancelled in [true, false]) {
        final signIn = fleet.signIn(_found, SignInWay.key);
        final machine = made.last;
        await machine.context.keys.write('token', _secret);
        fill(machine);
        if (isCancelled) {
          signIn.cancel();
          expect(machine.signIns.single.isCancelled, isTrue);
        } else {
          machine.signIns.single.live.value = const SignInFailed(
            Trouble(TroubleKind.rejected),
          );
          await until(() => signIn.state.value is SignInFailed);
        }
        await until(() => keys.entries.isEmpty);
        await until(() => rows().isEmpty);
        expect(machine.calls, containsAllInOrder(['signOut', 'close']));
        expect(fleet.machines.value, isEmpty);
      }
    });

    test('that ends with the app is forgotten at the next start', () async {
      fleet.signIn(_found, SignInWay.browser);
      await made.single.context.keys.write('token', _secret);
      // As if the system had ended the app: nothing is closed.
      final copy = Directory(p.join(directory.path, 'copy'))..createSync();
      for (final file in directory.listSync().whereType<File>()) {
        file.copySync(p.join(copy.path, p.basename(file.path)));
      }
      await fleet.close();
      final original = directory;
      directory = copy;
      keys.entries['machine.${made.single.id}.token'] = _secret;
      made.clear();
      open();
      expect(made, isEmpty);
      expect(fleet.machines.value, isEmpty);
      await until(() => keys.entries.isEmpty);
      await until(() => rows().isEmpty);
      await fleet.close();
      directory = original;
      open();
    });

    test('to a known address renews the sign-in there', () async {
      final machine = await join();
      final signIn = fleet.signIn(_found, SignInWay.key, key: 'new');
      expect(made, hasLength(1));
      expect(machine.signIns.last.key, 'new');
      signIn.cancel();
      await until(() => machine.signIns.last.isCancelled);
      expect(fleet.machines.value, [machine]);
      expect(machine.calls, isNot(contains('signOut')));
    });

    test('a second try ends the first', () async {
      fleet.signIn(_found, SignInWay.browser);
      final first = made.single;
      fleet.signIn(_found, SignInWay.key);
      expect(first.signIns.single.isCancelled, isTrue);
      // Too late.
      first.signIns.single.live.value = SignInDone(first);
      final second = made.last;
      second.signIns.single.live.value = SignInDone(second);
      await until(() => fleet.machines.value.isNotEmpty);
      expect(fleet.machines.value, [second]);
      await until(() => rows()['machines'] == 1);
    });

    test('to a kind this app does not know fails', () async {
      final signIn = fleet.signIn(
        const FoundMachine(
          kind: MachineKind.openClaw,
          address: 'ws://a.local:18789',
          name: 'a',
        ),
        SignInWay.key,
      );
      final failed = signIn.state.value as SignInFailed;
      expect(failed.trouble.kind, TroubleKind.unsupported);
      expect(rows(), isEmpty);
    });

    test('again, for a machine that is gone, fails', () {
      final signIn = fleet.signInAgain('nobody', SignInWay.key);
      final failed = signIn.state.value as SignInFailed;
      expect(failed.trouble.kind, TroubleKind.notFound);
    });
  });

  group('remove', () {
    test('forgets everything, also if the machine cannot be reached', () async {
      final machine = await join();
      final other = await join(
        const FoundMachine(
          kind: MachineKind.hermes,
          address: 'http://192.168.1.6:9120',
          name: 'other',
        ),
      );
      await machine.context.keys.write('token', _secret);
      await other.context.keys.write('token', 'other');
      fill(machine);
      machine.signOutError = const SocketException('No route');
      final outbox = Directory(p.join(directory.path, 'outbox'))..createSync();
      await until(() => outbox.listSync().isNotEmpty);
      await fleet.remove(machine.id);
      expect(fleet.machines.value, [other]);
      expect(fleet.find(machine.id), isNull);
      expect(machine.calls, containsAllInOrder(['signOut', 'close']));
      expect(keys.entries.values, ['other']);
      await until(() => outbox.listSync().isEmpty);
      expect(rows(), {'machines': 1, 'machine_keys': 1});
      final db = File(p.join(directory.path, 'client.db'));
      expect(
        String.fromCharCodes(db.readAsBytesSync()),
        isNot(contains('wait for me')),
      );
      // What it still says is not kept.
      await machine.context.keys.write('token', _secret);
      machine.context.memory.setFact(machine.id, 'info', {'name': 'x'});
      fleet.isForeground = false;
      expect(keys.entries.values, ['other']);
      expect(rows(), {'machines': 1, 'machine_keys': 1});
    });

    test('goes on after the end of the app', () async {
      final machine = await join();
      await machine.context.keys.write('token', _secret);
      keys.isBroken = true;
      await fleet.remove(machine.id);
      expect(rows(), {'machines': 1, 'machine_keys': 1});
      expect(fleet.knows(machine.id), isFalse);
      await fleet.close();
      keys.isBroken = false;
      made.clear();
      open();
      expect(fleet.machines.value, isEmpty);
      expect(made, isEmpty);
      await until(() => keys.entries.isEmpty);
      await until(() => rows().isEmpty);
    });

    test('of its agents makes this phone new, and it stays first', () async {
      await fleet.close();
      open(hasPhone: true);
      final other = await join();
      final phone = made.first;
      fill(phone);
      final seen = <int>[];
      fleet.machines.changes.listen((all) => seen.add(all.length));
      await fleet.forgetPhone();
      await pumpEventQueue();
      expect(phone.calls, contains('close'));
      expect(phone.calls, isNot(contains('signOut')));
      expect(seen, [1, 2]);
      final next = fleet.find(phoneMachineId)! as FakeMachine;
      expect(next, isNot(same(phone)));
      expect(fleet.machines.value, [next, other]);
      expect(rows().keys, unorderedEquals(['machines']));
      // What the new agents say is kept.
      next.context.memory.setFact(next.id, 'info', {'name': 'x'});
      fleet.isForeground = false;
      expect(next.context.memory.fact(next.id, 'info'), {'name': 'x'});
    });

    test(
      'is not possible for this phone, and nothing for a stranger',
      () async {
        await fleet.close();
        open(hasPhone: true);
        await expectLater(
          fleet.remove(phoneMachineId),
          throwsA(
            isA<Trouble>().having(
              (trouble) => trouble.kind,
              'kind',
              TroubleKind.unsupported,
            ),
          ),
        );
        await fleet.remove('nobody');
        expect(fleet.machines.value, hasLength(1));
      },
    );
  });

  test('this phone comes first, is always awake, and keeps its name', () async {
    await join();
    await fleet.close();
    made.clear();
    open(hasPhone: true);
    expect(fleet.machines.value.map((machine) => machine.kind), [
      MachineKind.phone,
      MachineKind.hermes,
    ]);
    expect(made.first.isAwake, isTrue);
    expect(made.last.isAwake, isFalse);
    await fleet.rename(phoneMachineId, ' Pocket ');
    expect(made.first.givenName, 'Pocket');
    await fleet.close();
    made.clear();
    open(hasPhone: true);
    expect(made.first.record.name, 'Pocket');
    expect(made, hasLength(2));
  });

  test('a name can be given and taken back', () async {
    final machine = await join();
    await fleet.rename(machine.id, 'Studio');
    await fleet.rename(machine.id, '  ');
    expect(machine.givenName, '');
    await fleet.close();
    made.clear();
    open();
    expect(made.single.record.name, isNull);
    await expectLater(fleet.rename('nobody', 'x'), throwsA(isA<Trouble>()));
  });

  test('machines of a kind that is missing do not hurt the others', () async {
    final machine = await join();
    await fleet.close();
    open(hasPhone: true, hasHermes: false);
    expect(fleet.machines.value, hasLength(1));
    expect(fleet.find(machine.id), isNull);
    // So nobody deletes what belongs to it.
    expect(fleet.knows(machine.id), isTrue);
    expect(fleet.knows('nobody'), isFalse);
    await fleet.close();
    open();
    expect(fleet.machines.value, hasLength(1));
  });

  test('a message in the background wakes its machine, for a while', () async {
    final machine = await join();
    timers.pass(const Duration(minutes: 1));
    expect(machine.isAwake, isFalse);
    final chat = ChatRef(machineId: machine.id, agentId: 'main', chatId: '1');
    machine.context.outbox.add(
      chat,
      const ChatMessage(text: 'hi'),
      mode: SendMode.now,
    );
    expect(machine.isAwake, isTrue);
    timers.pass(const Duration(minutes: 1));
    // Nobody can be reached, so it waits for the next look at the app.
    expect(machine.isAwake, isFalse);
    expect(timers.active, 0);
    fleet.isForeground = true;
    expect(machine.isAwake, isTrue);
  });

  test('a chat that is deleted takes its messages with it', () async {
    final machine = await join();
    fill(machine);
    final chat = ChatRef(machineId: machine.id, agentId: 'main', chatId: '1');
    expect(machine.context.outbox.of(chat).value, hasLength(1));
    machine.context.memory.forgetChat(chat);
    expect(machine.context.outbox.of(chat).value, isEmpty);
    fleet.isForeground = true;
    fleet.isForeground = false;
    await until(() => rows().length == 2);
    expect(rows().keys.toSet(), {'machines', 'facts'});
  });

  test(
    'what is remembered is on disk when the app leaves the screen',
    () async {
      final machine = await join();
      fleet.isForeground = true;
      fill(machine);
      fleet.isForeground = false;
      expect(rows()['chats'], 1);
      expect(rows()['pages'], 1);
    },
  );

  test('lists and requests come from all machines', () async {
    final machine = await join();
    final chat = ChatRef(machineId: machine.id, agentId: 'main', chatId: '1');
    machine
      ..nextFeed = (() => FakeFeed([ChatSummary(ref: chat, title: 'One')]))
      ..askList.value = [QuestionAsk(id: 'q', chat: chat, questions: const [])];
    final feed = fleet.chats(const ChatFilter());
    expect(feed.state.value.chats.single.title, 'One');
    expect(fleet.asks.value.single.id, 'q');
    feed.close();
  });

  test('examines a machine, or says that it is gone', () async {
    final machine = await join();
    expect((await fleet.examine(machine.id).last).isDone, isTrue);
    await expectLater(
      fleet.examine('nobody').drain<void>(),
      throwsA(isA<Trouble>()),
    );
  });

  test('offline is said without a try', () async {
    fleet.networkChanged(isOnline: false);
    await expectLater(
      fleet.identify('192.168.1.5'),
      throwsA(
        isA<Trouble>().having(
          (trouble) => trouble.kind,
          'kind',
          TroubleKind.offline,
        ),
      ),
    );
  });

  test('nothing secret is logged or can be printed', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(
      (record) => lines.add('${record.message} ${record.error}'),
    );
    addTearDown(subscription.cancel);
    keys.isBroken = true;
    final signIn = fleet.signIn(_found, SignInWay.key);
    await made.single.context.keys
        .write('token', _secret)
        .catchError((Object _) {});
    signIn.cancel();
    await until(() => lines.isNotEmpty);
    expect(lines.join(), isNot(contains(_secret)));
    expect('$_found', isNot(contains(_secret)));
  });

  test('closing twice is fine, and stops what is going on', () async {
    fleet.signIn(_found, SignInWay.browser);
    final machine = made.single;
    await fleet.close();
    await fleet.close();
    expect(machine.signIns.single.isCancelled, isTrue);
    expect(machine.calls, containsAllInOrder(['signOut', 'close']));
    expect(timers.active, 0);
    expect(rows(), isEmpty);
  });
}
