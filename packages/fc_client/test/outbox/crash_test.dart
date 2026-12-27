import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/api.dart';
import 'fake_server.dart';

/// Where the app dies or the connection breaks: before the effect of a call on
/// the machine, or after it.
typedef _Spot = ({Call call, int time, bool isAfter});

enum _Accident {
  /// The process is gone. Nothing is closed.
  death,

  /// The connection is gone and comes back.
  disconnection,

  /// The call fails although the connection stays.
  failure,
}

void main() {
  late Directory directory;
  late FakeServer server;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_client_crash');
    server = FakeServer();
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    directory.deleteSync(recursive: true);
  });

  SqliteOutbox open() => SqliteOutbox(
    ClientDb.open(p.join(directory.path, 'client.db')),
    files: KeptFiles(
      p.join(directory.path, 'outbox'),
      passing: [p.join(directory.path, 'tmp')],
    ),
    backoff: RetryBackoff(
      base: const Duration(milliseconds: 1),
      cap: const Duration(milliseconds: 1),
    ),
  );

  LocalFile file(String name) {
    final path = p.join(directory.path, 'tmp', name);
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(name);
    return LocalFile(
      id: name,
      name: name,
      mimeType: 'image/png',
      path: path,
      size: name.length,
      read: (path) => File(path).openRead(),
    );
  }

  Future<void> copied(int count) async {
    final copies = Directory(p.join(directory.path, 'outbox'));
    bool isDone() =>
        copies.existsSync() &&
        copies.listSync().where((f) => !f.path.endsWith('.part')).length ==
            count;
    while (!isDone()) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  const unborn = ChatRef(machineId: 'm', agentId: 'a', chatId: 'new:1');
  const old = ChatRef(machineId: 'm', agentId: 'a', chatId: 'old');

  final spots = <_Spot>[
    for (final (call, times) in [
      (Call.create, 1),
      (Call.upload, 2),
      (Call.submit, 4),
    ])
      for (var time = 1; time <= times; time++)
        for (final isAfter in [false, true])
          (call: call, time: time, isAfter: isAfter),
  ];

  for (final accident in _Accident.values) {
    for (final spot in spots) {
      test('${accident.name} at ${spot.call.name} ${spot.time}, '
          '${spot.isAfter ? 'after' : 'before'} its effect', () async {
        var outbox = open();
        var happened = false;
        final counts = <Call, int>{};
        Future<void> strike(Call call, {required bool isAfter}) async {
          if (!isAfter) counts[call] = (counts[call] ?? 0) + 1;
          final isHere =
              spot == (call: call, time: counts[call]!, isAfter: isAfter);
          if (happened || !isHere) return;
          happened = true;
          switch (accident) {
            case _Accident.death:
              // The old objects stay as they are, waiting for ever.
              server.cut();
              Timer.run(() {
                outbox = open()..attach('m', server.connect());
              });
              return Completer<void>().future;
            case _Accident.disconnection:
              Timer.run(
                () => outbox
                  ..detach('m')
                  ..attach('m', server.connect()),
              );
              return Completer<void>().future;
            case _Accident.failure:
              throw const Trouble(TroubleKind.timeout);
          }
        }

        server
          ..onWay = ((call) => strike(call, isAfter: false))
          ..onReturn = ((call) => strike(call, isAfter: true));
        for (final (chat, message) in [
          (unborn, ChatMessage(text: '1', files: [file('a'), file('b')])),
          (unborn, const ChatMessage(text: '2')),
          (old, const ChatMessage(text: '3')),
          (old, const ChatMessage(text: '4')),
        ]) {
          outbox.add(chat, message, mode: SendMode.now);
        }
        // Dead objects would go on copying, which real ones do not.
        await copied(2);
        outbox.attach('m', server.connect());

        final watch = Stopwatch()..start();
        while (!happened || outbox.machinesWithWork.value.isNotEmpty) {
          expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));

        expect(server.chats, hasLength(1));
        expect(server.received.keys.toSet(), {'chat1', 'old'});
        expect(server.texts('chat1'), ['1', '2']);
        expect(server.texts('old'), ['3', '4']);
        expect(
          [for (final f in server.received['chat1']!.first.files) f['name']],
          ['a', 'b'],
        );
        // What had arrived is not uploaded again, unless its answer got lost. The
        // accident of one chat can come during an upload of the other.
        final mayRepeat = spot.call == Call.upload
            ? spot.isAfter
            : accident != _Accident.failure;
        expect(
          server.uploads,
          hasLength(mayRepeat ? inInclusiveRange(2, 3) : 2),
        );
        expect(outbox.of(unborn).value, isEmpty);
        expect(outbox.refOf(unborn).value.chatId, 'chat1');
        await copied(0);
        // And nothing comes after another restart.
        final submits = server.calls[Call.submit];
        outbox.close();
        outbox = open()..attach('m', server.connect());
        await Future<void>.delayed(const Duration(milliseconds: 3));
        expect(outbox.of(unborn).value, isEmpty);
        expect(outbox.unborn('m').value, isEmpty);
        expect(server.calls[Call.submit], submits);
        outbox.close();
      });
    }
  }

  test('death while a file is copied', () async {
    final photo = file('a');
    var outbox = open();
    final slow = LocalFile(
      id: 'slow',
      name: 'a',
      mimeType: 'image/png',
      path: photo.path,
      size: 1,
      read: (_) async* {
        yield [1];
        await Completer<void>().future;
      },
    );
    outbox.add(old, ChatMessage(files: [slow]), mode: SendMode.now);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    outbox = open()..attach('m', server.connect());
    while (outbox.machinesWithWork.value.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(server.received['old']!.single.files.single['size'], 1);
    outbox.close();
  });
}
