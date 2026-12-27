import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/api.dart';
import 'fake_server.dart';

ChatRef ref(String chatId, {String machine = 'm'}) =>
    ChatRef(machineId: machine, agentId: 'a', chatId: chatId);

ChatMessage say(String text, [List<ChatFile> files = const []]) =>
    ChatMessage(text: text, files: files);

Future<void> settle([int milliseconds = 15]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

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
  late Directory passing;
  late Directory kept;
  late ManualClock clock;
  late FakeServer server;
  late SqliteOutbox outbox;
  late List<(ChatRef, ChatRef)> born;

  SqliteOutbox open() => outbox = SqliteOutbox(
    ClientDb.open(p.join(directory.path, 'client.db')),
    files: KeptFiles(kept.path, passing: [passing.path]),
    clock: clock,
    onBorn: (temporary, real) => born.add((temporary, real)),
    backoff: RetryBackoff(
      base: const Duration(milliseconds: 2),
      cap: const Duration(milliseconds: 4),
    ),
  );

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('fc_client_outbox');
    passing = Directory(p.join(directory.path, 'tmp'))..createSync();
    kept = Directory(p.join(directory.path, 'outbox'));
    clock = ManualClock();
    server = FakeServer();
    born = [];
    open();
    // It tidies up first, and must not meet its successor doing that.
    await settle(1);
  });
  tearDown(() async {
    outbox.close();
    await settle();
    directory.deleteSync(recursive: true);
  });

  LocalFile file(String name, {String content = 'abc', bool passes = true}) {
    final path = p.join(passes ? passing.path : directory.path, name);
    File(path).writeAsStringSync(content);
    return LocalFile(
      id: name,
      name: name,
      mimeType: 'image/jpeg',
      path: path,
      size: content.length,
      read: (path) => File(path).openRead(),
    );
  }

  List<SendState> states(ChatRef chat) => [
    for (final message in outbox.of(chat).value) message.state,
  ];

  List<String> copies() => [
    if (kept.existsSync())
      for (final file in kept.listSync()) p.basename(file.path),
  ];

  group('sending', () {
    test(
      'a message waits for the machine and leaves when it arrived',
      () async {
        final sent = outbox.add(ref('c'), say('hi'), mode: SendMode.now);
        expect(sent.state, isA<WaitingForMachine>());
        expect(outbox.machinesWithWork.value, {'m'});
        expect(outbox.isSendingTo('m'), isFalse);
        outbox.attach('m', server.connect());
        expect(states(ref('c')).single, isA<Sending>());
        expect(outbox.isSendingTo('m'), isTrue);
        await until(() => outbox.of(ref('c')).value.isEmpty);
        expect(server.received['c']!.single.id, sent.id);
        expect(outbox.machinesWithWork.value, isEmpty);
      },
    );

    test('while connected it is on its way from the beginning', () {
      outbox.attach('m', server.connect());
      final sent = outbox.add(ref('c'), say('hi'), mode: SendMode.now);
      expect(sent.state, isA<Sending>());
    });

    test('it is on disk when add returns', () {
      outbox.add(ref('c'), say('hi'), mode: SendMode.afterThis);
      open();
      final message = outbox.of(ref('c')).value.single;
      expect(message.message.text, 'hi');
      expect(message.mode, SendMode.afterThis);
      expect(message.createdAt, clock.now());
    });

    test('messages of a chat arrive in order, one after the other', () async {
      final gate = Completer<void>();
      var calls = 0;
      server.onReturn = (_) => ++calls == 1 ? gate.future : null;
      outbox.attach('m', server.connect());
      for (final text in ['1', '2', '3']) {
        outbox.add(ref('c'), say(text), mode: SendMode.now);
      }
      outbox.add(ref('d'), say('other'), mode: SendMode.now);
      await until(() => server.texts('d').isNotEmpty);
      await settle();
      expect(server.texts('c'), ['1']);
      expect(server.calls[Call.submit], 2);
      gate.complete();
      await until(() => outbox.of(ref('c')).value.isEmpty);
      expect(server.texts('c'), ['1', '2', '3']);
    });

    test('nothing changes for listeners unless something did', () async {
      final seen = <List<Outgoing>>[];
      outbox.of(ref('c')).changes.listen(seen.add);
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('1'), mode: SendMode.now)
        ..add(ref('c'), say('2'), mode: SendMode.now);
      await until(() => outbox.of(ref('c')).value.isEmpty);
      await settle();
      // Added, added, first gone, second gone.
      expect(seen.map((list) => list.length), [1, 2, 1, 0]);
      expect(identical(seen[1][0], seen[0][0]), isTrue);
      expect(identical(seen[2][0], seen[1][1]), isTrue);
    });
  });

  group('a new chat', () {
    test('is created once for several messages', () async {
      final temporary = ref('new:1');
      outbox
        ..add(temporary, say('1'), mode: SendMode.now)
        ..add(temporary, say('2'), mode: SendMode.now);
      expect(outbox.unborn('m').value, [temporary]);
      expect(outbox.refOf(temporary).value, temporary);
      final gate = Completer<void>();
      server.onWay = (call) => call == Call.submit ? gate.future : null;
      outbox.attach('m', server.connect());
      await until(() => server.calls[Call.submit] == 1);
      // It exists, but nobody else shows it yet.
      expect(outbox.unborn('m').value, [ref('chat1')]);
      expect(outbox.refOf(temporary).value, ref('chat1'));
      expect(outbox.of(temporary).value.first.chat, ref('chat1'));
      gate.complete();
      await until(() => outbox.of(temporary).value.isEmpty);
      expect(server.chats, hasLength(1));
      expect(server.texts('chat1'), ['1', '2']);
      expect(outbox.unborn('m').value, isEmpty);
      expect(born, [(temporary, ref('chat1'))]);
    });

    test('answers to both of its names, also after a restart', () async {
      outbox
        ..attach('m', server.connect())
        ..add(ref('new:1'), say('1'), mode: SendMode.now);
      await until(() => server.texts('chat1').length == 1);
      await settle();
      open();
      expect(outbox.refOf(ref('new:1')).value, ref('chat1'));
      outbox
        ..add(ref('new:1'), say('2'), mode: SendMode.now)
        ..add(ref('chat1'), say('3'), mode: SendMode.now);
      expect(outbox.of(ref('chat1')).value, hasLength(2));
      expect(outbox.unborn('m').value, isEmpty);
      outbox.attach('m', server.connect());
      await until(() => outbox.of(ref('new:1')).value.isEmpty);
      expect(server.texts('chat1'), ['1', '2', '3']);
      expect(server.chats, hasLength(1));
    });

    test('taking back its only message leaves no chat behind', () async {
      final sent = outbox.add(ref('new:1'), say('1'), mode: SendMode.now);
      expect((await outbox.takeBack(sent.id))!.text, '1');
      expect(outbox.unborn('m').value, isEmpty);
      expect(outbox.machinesWithWork.value, isEmpty);
    });

    test('that was opened by its real id shows the same messages', () async {
      final gate = Completer<void>();
      server.onReturn = (call) => call == Call.create ? gate.future : null;
      outbox
        ..attach('m', server.connect())
        ..add(ref('new:1'), say('1'), mode: SendMode.now);
      await until(() => server.chats.isNotEmpty);
      final open = outbox.of(ref('chat1'));
      outbox.detach('m');
      outbox.add(ref('chat1'), say('2'), mode: SendMode.now);
      final seen = <int>[];
      open.changes.listen((list) => seen.add(list.length));
      gate.complete();
      server.onReturn = (_) {};
      outbox.attach('m', server.connect());
      await until(() => outbox.machinesWithWork.value.isEmpty);
      await settle();
      expect(open.value, isEmpty);
      expect(seen.last, 0);
      expect(server.texts('chat1').toSet(), {'1', '2'});
    });
  });

  group('trouble', () {
    test('that passes makes the message wait and try again', () async {
      for (final kind in [
        TroubleKind.busy,
        TroubleKind.notReady,
        TroubleKind.timeout,
        TroubleKind.unreachable,
      ]) {
        var failures = 0;
        final during = <SendState>[];
        server.onWay = (_) {
          if (failures++ >= 2) return;
          throw Trouble(kind);
        };
        final chat = ref(kind.name);
        final subscription = outbox
            .of(chat)
            .changes
            .listen((list) => during.addAll(list.map((m) => m.state)));
        outbox
          ..attach('m', server.connect())
          ..add(chat, say('x'), mode: SendMode.now);
        await until(() => outbox.of(chat).value.isEmpty);
        expect(server.texts(kind.name), ['x']);
        expect(during.whereType<WaitingForMachine>(), hasLength(2));
        await subscription.cancel();
      }
    });

    test('with the connection stops everything until the next one', () async {
      server.onWay = (_) => Completer<void>().future;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('x'), mode: SendMode.now);
      await until(() => server.calls[Call.submit] == 1);
      outbox.detach('m');
      expect(states(ref('c')).single, isA<WaitingForMachine>());
      await settle();
      expect(server.calls[Call.submit], 1);
      server.onWay = (_) {};
      outbox.attach('m', server.connect());
      await until(() => server.texts('c').isNotEmpty);
    });

    test(
      'with the sign-in waits for the next connection, without a timer',
      () async {
        server.onWay = (_) => throw const Trouble(TroubleKind.signedOut);
        outbox
          ..attach('m', server.connect())
          ..add(ref('c'), say('x'), mode: SendMode.now);
        await settle(30);
        expect(server.calls[Call.submit], 1);
        expect(states(ref('c')).single, isA<WaitingForMachine>());
        server.onWay = (_) {};
        outbox.attach('m', server.connect());
        await until(() => server.texts('c').isNotEmpty);
      },
    );

    test('of another kind stops the chat, but not the others', () async {
      const refusal = Trouble(TroubleKind.tooLarge, detail: '1 GB');
      server.onWay = (_) => throw refusal;
      outbox.attach('m', server.connect());
      final first = outbox.add(ref('c'), say('1'), mode: SendMode.now);
      outbox.add(ref('c'), say('2'), mode: SendMode.now);
      await until(() => states(ref('c')).first is NotSent);
      expect((states(ref('c')).first as NotSent).trouble, refusal);
      expect(states(ref('c')).last, isA<WaitingForMachine>());
      expect(outbox.machinesWithWork.value, isEmpty);

      server.onWay = (_) {};
      outbox.add(ref('d'), say('other'), mode: SendMode.now);
      await until(() => server.texts('d').isNotEmpty);
      expect(server.texts('c'), isEmpty);

      // It is remembered, with its reason.
      open();
      expect((states(ref('c')).first as NotSent).trouble, refusal);
      outbox.attach('m', server.connect());
      await settle();
      expect(server.texts('c'), isEmpty);
      outbox.resend(first.id);
      expect(states(ref('c')).first, isA<Sending>());
      await until(() => outbox.of(ref('c')).value.isEmpty);
      expect(server.texts('c'), ['1', '2']);
    });

    test('nobody foresaw is not hidden and does not leak', () async {
      server.onWay = (_) => throw StateError('the message was: secret');
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('x'), mode: SendMode.now);
      await until(() => states(ref('c')).single is NotSent);
      expect(
        (states(ref('c')).single as NotSent).trouble,
        const Trouble(TroubleKind.broken, detail: 'StateError'),
      );
    });

    test('the user can end the wait before the next attempt', () async {
      var fails = true;
      server.onWay = (_) {
        if (!fails) return;
        throw const Trouble(TroubleKind.busy, retryAfter: Duration(minutes: 5));
      };
      outbox.attach('m', server.connect());
      final sent = outbox.add(ref('c'), say('x'), mode: SendMode.now);
      await until(() => states(ref('c')).single is WaitingForMachine);
      expect(outbox.isSendingTo('m'), isFalse);
      await settle();
      expect(server.calls[Call.submit], 1);
      fails = false;
      outbox.resend(sent.id);
      await until(() => server.texts('c').isNotEmpty);
    });

    test('a message that cannot be written down is not lost', () {
      final db = ClientDb.memory();
      final full = SqliteOutbox(db, files: KeptFiles(kept.path));
      db.run('PRAGMA max_page_count = 1');
      final sent = full.add(ref('c'), say('x' * 100000), mode: SendMode.now);
      expect((sent.state as NotSent).trouble.kind, TroubleKind.broken);
      db.run('PRAGMA max_page_count = 1000000');
      full.resend(sent.id);
      expect(full.of(ref('c')).value.single.state, isA<WaitingForMachine>());
      full.close();
    });
  });

  group('a question of the machine', () {
    NotSent refusal() => states(ref('c')).first as NotSent;
    Future<void> asked() =>
        until(() => outbox.of(ref('c')).value.firstOrNull?.state is NotSent);

    test('is still there after a restart, and nothing answers it', () async {
      server.question = 'This costs about 3 dollars. Go on?';
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('dear'), mode: SendMode.now);
      await asked();
      server.cut();
      outbox.close();

      open().attach('m', server.connect());
      await settle();
      expect(refusal().trouble.question, 'This costs about 3 dollars. Go on?');
      expect(server.received['c'], isNull);

      outbox.resend(outbox.of(ref('c')).value.single.id);
      await until(() => outbox.of(ref('c')).value.isEmpty);
      expect(server.texts('c'), ['dear']);
    });

    test('is not answered by sending something else', () async {
      server.question = 'Go on?';
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('first'), mode: SendMode.now)
        ..add(ref('c'), say('second'), mode: SendMode.now);
      await asked();
      await outbox.takeBack(outbox.of(ref('c')).value.first.id);
      await asked();
      expect(outbox.of(ref('c')).value.single.message.text, 'second');
      expect(refusal().trouble.question, 'Go on?');
      expect(server.received['c'], isNull);
    });

    test('that changed in the meantime is asked', () async {
      server.question = 'It costs 3 dollars. Go on?';
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('dear'), mode: SendMode.now);
      await asked();
      server.question = 'It costs 30 dollars. Go on?';
      outbox.resend(outbox.of(ref('c')).value.single.id);
      await asked();
      expect(refusal().trouble.question, 'It costs 30 dollars. Go on?');
      expect(server.received['c'], isNull);
    });

    test('that was answered is not asked again after a restart', () async {
      server.question = 'Go on?';
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('dear'), mode: SendMode.now);
      await asked();
      outbox
        ..detach('m')
        ..resend(outbox.of(ref('c')).value.single.id)
        ..close();
      server.cut();
      open().attach('m', server.connect());
      await until(() => outbox.of(ref('c')).value.isEmpty);
      expect(server.texts('c'), ['dear']);
    });
  });

  group('age', () {
    test('after a day the user decides', () async {
      final sent = outbox.add(ref('c'), say('x'), mode: SendMode.now);
      clock.advance(const Duration(hours: 24));
      outbox.expire();
      expect(states(ref('c')).single, isA<WaitingForMachine>());
      clock.advance(const Duration(seconds: 1));
      outbox.attach('m', server.connect());
      await settle();
      expect(server.received, isEmpty);
      expect(
        (states(ref('c')).single as NotSent).trouble.kind,
        TroubleKind.changed,
      );
      open();
      expect(states(ref('c')).single, isA<NotSent>());
      outbox
        ..attach('m', server.connect())
        ..resend(sent.id);
      await until(() => server.texts('c').isNotEmpty);
    });

    test('is noticed when the app starts and between two messages', () async {
      final gate = Completer<void>();
      server.onWay = (_) => gate.future;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('1'), mode: SendMode.now)
        ..add(ref('c'), say('2'), mode: SendMode.now)
        ..add(ref('d', machine: 'n'), say('3'), mode: SendMode.now);
      clock.advance(const Duration(hours: 25));
      gate.complete();
      await until(() => states(ref('c')).first is NotSent);
      expect(server.texts('c'), ['1']);
      open();
      expect(states(ref('d', machine: 'n')).single, isA<NotSent>());
      expect(outbox.machinesWithWork.value, isEmpty);
    });
  });

  group('taking back', () {
    test('works until the message is handed over', () async {
      outbox.attach('m', server.connect());
      server.onWay = (_) => Completer<void>().future;
      final waiting = <Outgoing>[
        outbox.add(ref('new:1'), say('1'), mode: SendMode.now),
        outbox.add(ref('new:1'), say('2'), mode: SendMode.now),
      ];
      await until(() => server.calls[Call.create] == 1);
      expect((await outbox.takeBack(waiting[0].id))!.text, '1');
      server.onWay = (call) =>
          call == Call.submit ? Completer<void>().future : null;
      await until(() => server.calls[Call.submit] == 1);
      expect(await outbox.takeBack(waiting[1].id), isNull);
      outbox.detach('m');
      expect(await outbox.takeBack(waiting[1].id), isNull);
      open();
      expect(await outbox.takeBack(waiting[1].id), isNull);
      expect(outbox.of(ref('new:1')).value, hasLength(1));
      expect(await outbox.takeBack('unknown'), isNull);
    });

    test('works after a refusal, and says what may have arrived', () async {
      for (final (kind, mayHaveArrived) in [
        (TroubleKind.refusedByMachine, false),
        (TroubleKind.broken, true),
      ]) {
        server.onWay = (_) => throw Trouble(kind);
        outbox.attach('m', server.connect());
        final chat = ref(kind.name);
        final sent = outbox.add(chat, say('x'), mode: SendMode.now);
        await until(() => states(chat).single is NotSent);
        open();
        final state = states(chat).single as NotSent;
        expect(state.mayHaveArrived, mayHaveArrived);
        expect((await outbox.takeBack(sent.id))!.text, 'x');
        expect(outbox.of(chat).value, isEmpty);

        // It is gone for good, and nothing is sent again.
        final before = server.calls[Call.submit];
        open();
        outbox.attach('m', server.connect());
        await settle();
        expect(outbox.of(chat).value, isEmpty);
        expect(server.calls[Call.submit], before);
      }
    });

    test('a refusal does not answer for an earlier attempt', () async {
      server.onWay = (call) =>
          call == Call.submit ? Completer<void>().future : null;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('x'), mode: SendMode.now);
      await until(() => server.calls[Call.submit] == 1);
      outbox.detach('m');
      server.onWay = (_) => throw const Trouble(TroubleKind.notAllowed);
      outbox.attach('m', server.connect());
      await until(() => states(ref('c')).single is NotSent);

      expect((states(ref('c')).single as NotSent).mayHaveArrived, isTrue);
    });

    test('returns files that can be sent again', () async {
      final photo = file('a.jpg');
      final sent = outbox.add(ref('c'), say('', [photo]), mode: SendMode.now);
      await until(() => copies().length == 1 && !copies().single.endsWith('t'));
      await settle();
      File(photo.path).deleteSync();
      final back = (await outbox.takeBack(sent.id))!;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), back, mode: SendMode.now);
      await until(() => server.received['c'] != null);
      expect(server.received['c']!.single.files.single['size'], 3);
      await until(() => copies().isEmpty);
    });
  });

  group('files', () {
    test('that may disappear are copied, and the copies deleted', () async {
      final photo = file('photo.jpg', content: 'photo');
      final lasting = file('lasting.pdf', passes: false);
      outbox.add(ref('c'), say('x', [photo, lasting]), mode: SendMode.now);
      await until(() => copies().any((name) => name.endsWith('.jpg')));
      await settle();
      expect(copies(), hasLength(1));
      File(photo.path).deleteSync();
      open();
      expect(outbox.of(ref('c')).value.single.message.files, hasLength(2));
      outbox.attach('m', server.connect());
      await until(() => outbox.of(ref('c')).value.isEmpty);
      expect(server.received['c']!.single.files, [
        {'name': 'photo.jpg', 'size': 5},
        {'name': 'lasting.pdf', 'size': 3},
      ]);
      await until(() => copies().isEmpty);
      expect(File(lasting.path).existsSync(), isTrue);
    });

    test('that are on a machine are fetched first', () async {
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('x', [_RemoteFile()]), mode: SendMode.now);
      await until(() => server.received['c'] != null);
      expect(server.received['c']!.single.files.single['size'], 4);
    });

    test('that are gone are reported before there is a connection', () async {
      final photo = file('photo.jpg');
      File(photo.path).deleteSync();
      outbox.add(ref('c'), say('x', [photo]), mode: SendMode.now);
      await until(() => states(ref('c')).single is NotSent);
      final trouble = (states(ref('c')).single as NotSent).trouble;
      expect(trouble.kind, TroubleKind.notFound);
      expect('$trouble', isNot(contains('photo.jpg')));
    });

    test('are not uploaded twice after a restart', () async {
      server.onWay = (call) =>
          call == Call.submit ? Completer<void>().future : null;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('', [file('a.jpg')]), mode: SendMode.now);
      await until(() => server.calls[Call.submit] == 1);
      server.onWay = (_) {};
      open().attach('m', server.connect());
      await until(() => server.received['c'] != null);
      expect(server.uploads, ['a.jpg']);
    });

    test('report their progress in visible steps', () async {
      final seen = <double>[];
      outbox.of(ref('c')).changes.listen((list) {
        for (final message in list) {
          if (message.state case Sending(:final progress?)) seen.add(progress);
        }
      });
      outbox
        ..attach('m', server.connect())
        ..add(
          ref('c'),
          say('', [
            file('a.jpg', content: 'x' * 9000000),
            file('b.jpg', content: 'x' * 1000000),
          ]),
          mode: SendMode.now,
        );
      await until(() => server.received['c'] != null);
      expect(seen, isNotEmpty);
      expect(seen.length, lessThan(55));
      expect(seen.last, closeTo(1, 0.001));
      expect(seen, orderedEquals(seen.toList()..sort()));
    });

    test('nobody refers to any more are deleted when the app starts', () async {
      kept.createSync();
      File(p.join(kept.path, 'orphan.jpg')).createSync();
      File(p.join(kept.path, 'half.jpg.part')).createSync();
      File(p.join(kept.path, 'draft.jpg')).createSync();
      ClientDb.open(p.join(directory.path, 'client.db'))
          .run('''INSERT INTO drafts VALUES('m', 'a', 'c', '',
           '[{"copy": "draft.jpg"}]')''');
      open().add(ref('c'), say('', [file('a.jpg')]), mode: SendMode.now);
      await until(() => !copies().contains('orphan.jpg'));
      await settle();
      expect(copies(), hasLength(2));
      expect(copies(), contains('draft.jpg'));
    });
  });

  group('forgetting', () {
    test('a machine removes its messages, chats and files', () async {
      outbox
        ..attach('m', server.connect())
        ..detach('m')
        ..add(ref('new:1'), say('x', [file('a.jpg')]), mode: SendMode.now)
        ..add(ref('c', machine: 'n'), say('stays'), mode: SendMode.now);
      await until(() => copies().isNotEmpty);
      outbox.forgetMachine('m');
      await until(() => copies().isEmpty);
      expect(outbox.machinesWithWork.value, {'n'});
      outbox.attach('m', server.connect());
      expect(
        outbox.add(ref('c'), say('late'), mode: SendMode.now).state,
        isA<NotSent>(),
      );
      open();
      expect(outbox.of(ref('new:1')).value, isEmpty);
      expect(outbox.of(ref('c')).value, isEmpty);
      expect(outbox.of(ref('c', machine: 'n')).value, hasLength(1));
      expect(server.received, isEmpty);
    });

    test('a chat drops what was not sent to it', () async {
      server.onWay = (_) => Completer<void>().future;
      outbox
        ..attach('m', server.connect())
        ..add(ref('c'), say('1', [file('a.jpg')]), mode: SendMode.now)
        ..add(ref('c'), say('2'), mode: SendMode.now)
        ..forgetChat(ref('c'));
      expect(outbox.of(ref('c')).value, isEmpty);
      await until(() => copies().isEmpty);
      open();
      expect(outbox.of(ref('c')).value, isEmpty);
    });
  });
}

final class _RemoteFile extends ChatFile {
  _RemoteFile()
    : super(id: 'r', name: 'remote.png', mimeType: 'image/png', size: 4);

  @override
  Stream<List<int>> open() => Stream.fromIterable([
    [1, 2],
    [3, 4],
  ]);
}
