import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/api.dart';
import 'fake_server.dart';

/// Many accidents in one life, in any order.
void main() {
  late Directory directory;

  setUp(
    () => directory = Directory.systemTemp.createTempSync('fc_client_random'),
  );
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    directory.deleteSync(recursive: true);
  });

  for (var seed = 0; seed < 25; seed++) {
    test('every message arrives once and in order, run $seed', () async {
      final random = Random(seed);
      final server = FakeServer();
      final root = p.join(directory.path, '$seed');
      SqliteOutbox open() => SqliteOutbox(
        ClientDb.open(p.join(root, 'client.db')),
        files: KeptFiles(p.join(root, 'outbox')),
        passing: const [],
        backoff: RetryBackoff(
          base: const Duration(milliseconds: 1),
          cap: const Duration(milliseconds: 1),
        ),
      );
      var outbox = open();
      var isPeaceful = false;
      Future<void> accident(Call call) async {
        await Future<void>.delayed(Duration(milliseconds: random.nextInt(2)));
        if (isPeaceful) return;
        switch (random.nextInt(8)) {
          case 0:
            throw const Trouble(TroubleKind.timeout);
          case 1:
            throw const Trouble(TroubleKind.busy);
          case 2:
            throw const Trouble(TroubleKind.notReady);
        }
      }

      server
        ..onWay = accident
        ..onReturn = accident;

      final chats = [
        const ChatRef(machineId: 'm', agentId: 'a', chatId: 'old'),
        const ChatRef(machineId: 'm', agentId: 'a', chatId: 'new:1'),
        const ChatRef(machineId: 'm', agentId: 'a', chatId: 'new:2'),
      ];
      final wanted = {for (final chat in chats) chat: <String>[]};
      final takenBack = <String>{};
      final names = {for (final chat in chats) chat: chat};
      var count = 0;
      void learnNames() {
        for (final chat in chats) {
          names[chat] = outbox.refOf(chat).value;
        }
      }

      for (var step = 0; step < 60; step++) {
        final chat = chats[random.nextInt(chats.length)];
        switch (random.nextInt(10)) {
          case < 4:
            final text = '${count++}';
            outbox.add(
              // Screens may know either name.
              random.nextBool() ? chat : names[chat]!,
              ChatMessage(text: text),
              mode: SendMode.now,
            );
            wanted[chat]!.add(text);
          case 4:
            outbox.attach('m', server.connect());
          case 5:
            outbox.detach('m');
          case 6:
            // The process dies: nothing is closed, and nobody hears more.
            learnNames();
            server.cut();
            outbox.detach('m');
            outbox = open();
          case 7:
            final waiting = outbox.of(chat).value;
            if (waiting.isEmpty) break;
            final victim = waiting[random.nextInt(waiting.length)];
            if (await outbox.takeBack(victim.id) != null) {
              takenBack.add(victim.message.text);
            }
          default:
            await Future<void>.delayed(
              Duration(milliseconds: random.nextInt(4)),
            );
        }
        learnNames();
      }
      isPeaceful = true;
      outbox
        ..detach('m')
        ..attach('m', server.connect());
      final watch = Stopwatch()..start();
      while (outbox.machinesWithWork.value.isNotEmpty) {
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      learnNames();

      for (final chat in chats) {
        final arrived = server.texts(names[chat]!.chatId);
        expect(arrived.toSet(), hasLength(arrived.length));
        expect(arrived, [
          for (final text in wanted[chat]!)
            if (!takenBack.contains(text)) text,
        ]);
        expect(outbox.of(chat).value, isEmpty);
      }
      // No chat was created twice for one first message.
      expect(
        server.received.keys.where((id) => id != 'old').length,
        chats
            .skip(1)
            .where(
              (chat) => wanted[chat]!.any((text) => !takenBack.contains(text)),
            )
            .length,
      );
      outbox.close();
    });
  }
}
