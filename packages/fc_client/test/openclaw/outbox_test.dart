import 'dart:convert';
import 'dart:io';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/files.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:test/test.dart';

import 'support/fake_time.dart';
import 'support/rig.dart';

/// With the outbox and the memory that the app really uses.
void main() {
  test('a first message written while away arrives once', () async {
    final rig = Rig();
    await rig.signIn();
    await rig.machine.close();

    final directory = Directory.systemTemp.createTempSync('fc_client');
    addTearDown(() => directory.deleteSync(recursive: true));
    final db = ClientDb.memory();
    final files = KeptFiles('${directory.path}/kept');
    final memory = SqliteMemory(db, files: files, delay: Duration.zero);
    final outbox = SqliteOutbox(db, files: files, clock: rig.time.clock);
    final machine = rig.build(outbox: outbox, memory: memory);
    addTearDown(() async {
      await machine.close();
      outbox.close();
    });

    final picture = File('${directory.path}/dot.png')
      ..writeAsBytesSync([1, 2, 3]);
    final chat = machine.newChat('main');
    final id = chat.send(
      ChatMessage(
        text: 'look',
        files: [
          LocalFile(
            id: 'f1',
            name: 'dot.png',
            mimeType: 'image/png',
            path: picture.path,
            size: 3,
            read: (path) => File(path).openRead(),
          ),
        ],
      ),
    );
    expect(chat.timeline.value.items.map((i) => i.id), [id]);
    expect(rig.requests('chat.send'), isEmpty);

    machine.wake();
    await rig.until(() => machine.link.value is LinkUp, 'connected');
    for (var i = 0; i < 400 && rig.requests('chat.send').isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await settle(2);
    }
    await settle(30);

    final sent = rig.requests('chat.send').single;
    final created = rig.requests('sessions.create').single;
    expect(sent['sessionKey'], created['key']);
    expect(sent['message'], 'look');
    expect(sent['idempotencyKey'], id.substring(2));
    expect(sent['attachments'], [
      {
        'type': 'image',
        'mimeType': 'image/png',
        'fileName': 'dot.png',
        'content': base64Encode([1, 2, 3]),
      },
    ]);
    expect(chat.details.value.ref?.chatId, created['key']);
    expect(chat.timeline.value.items.map((i) => i.id), [id]);
    expect(
      (chat.timeline.value.items.single as UserMessage).send,
      isNot(isA<NotSent>()),
    );
  });
}
