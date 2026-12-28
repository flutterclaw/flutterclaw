import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../outbox/fake_server.dart';
import '../support/api.dart';

ChatRef ref(String id) => ChatRef(machineId: 'm', agentId: 'a', chatId: id);

Future<void> until(FutureOr<bool> Function() condition) async {
  final watch = Stopwatch()..start();
  while (!await condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) fail('It never happens');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// Pictures that wait in a draft while the system empties the place they came
/// from.
void main() {
  late Directory directory;
  late Directory picked;
  late Directory kept;
  late ClientDb db;
  late SqliteMemory memory;
  late SqliteOutbox outbox;

  void open() {
    db = ClientDb.open(p.join(directory.path, 'client.db'));
    final files = KeptFiles(kept.path, passing: [picked.path]);
    memory = SqliteMemory(
      db,
      files: files,
      onChatForgotten: (chat) => outbox.forgetChat(chat),
      delay: const Duration(milliseconds: 1),
    );
    outbox = SqliteOutbox(db, files: files, onBorn: memory.adopt);
  }

  void close() {
    outbox.close();
    memory.flush();
    db.close();
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_client_drafts');
    picked = Directory(p.join(directory.path, 'tmp'))..createSync();
    kept = Directory(p.join(directory.path, 'outbox'));
    open();
  });
  tearDown(() async {
    close();
    await pumpEventQueue();
    directory.deleteSync(recursive: true);
  });

  LocalFile pick(String name) {
    final path = p.join(picked.path, name);
    File(path).writeAsStringSync(name);
    return LocalFile(
      id: name,
      name: name,
      mimeType: 'image/jpeg',
      path: path,
      size: name.length,
      read: (path) => File(path).openRead(),
    );
  }

  void emptyThePicker() => picked
    ..deleteSync(recursive: true)
    ..createSync();

  List<String> copies() => [
    if (kept.existsSync())
      for (final file in kept.listSync()) p.basename(file.path),
  ];

  Future<String> read(ChatRef chat) async {
    final files = memory.draft(chat)?.files ?? const [];
    return [
      for (final file in files)
        '${file.id}=${await utf8.decodeStream(file.open())}',
    ].join(' ');
  }

  Future<void> copied(ChatRef chat, int count) => until(
    () =>
        (memory.draft(chat)?.files ?? const [])
            .where((file) => p.isWithin(kept.path, (file as LocalFile).path))
            .length ==
        count,
  );

  test('survive it, also when the app was closed for days', () async {
    memory.saveDraft(
      ref('c'),
      ChatMessage(text: 'look', files: [pick('a.jpg'), pick('b.jpg')]),
    );
    await copied(ref('c'), 2);
    emptyThePicker();
    expect(await read(ref('c')), 'a.jpg=a.jpg b.jpg=b.jpg');

    close();
    open();
    // What nobody refers to is deleted now, and these are not.
    await pumpEventQueue(times: 50);
    expect(await read(ref('c')), 'a.jpg=a.jpg b.jpg=b.jpg');
    expect(memory.draft(ref('c'))!.text, 'look');
  });

  test('are copied after the start if the end came too early', () async {
    memory.saveDraft(ref('c'), ChatMessage(files: [pick('a.jpg')]));
    memory.flush();
    close();
    open();
    // Nobody opens the chat.
    await until(
      () => db
          .select('SELECT files FROM drafts')
          .any((row) => '${row.values}'.contains('"copy"')),
    );
    emptyThePicker();
    expect(await read(ref('c')), 'a.jpg=a.jpg');
  });

  test('are copied once however often the user types', () async {
    final file = pick('a.jpg');
    for (final text in ['l', 'lo', 'loo', 'look']) {
      memory.saveDraft(ref('c'), ChatMessage(text: text, files: [file]));
      await pumpEventQueue(times: 1);
    }
    await copied(ref('c'), 1);
    memory.saveDraft(ref('c'), ChatMessage(text: 'look!', files: [file]));
    await pumpEventQueue();
    expect(copies(), hasLength(1));
    expect(memory.draft(ref('c'))!.text, 'look!');
  });

  test('follow a chat that is born while they are copied', () async {
    memory
      ..saveDraft(ref('new:1'), ChatMessage(files: [pick('a.jpg')]))
      ..adopt(ref('new:1'), ref('real'));
    await copied(ref('real'), 1);
    emptyThePicker();
    expect(await read(ref('new:1')), 'a.jpg=a.jpg');
  });

  test('are sent from the copy, which goes when they arrived', () async {
    final server = FakeServer();
    final file = pick('a.jpg');
    memory.saveDraft(ref('c'), ChatMessage(files: [file]));
    await copied(ref('c'), 1);
    emptyThePicker();
    // The composer still has the file as it was picked.
    outbox.add(ref('c'), ChatMessage(files: [file]), mode: SendMode.now);
    memory.saveDraft(ref('c'), null);
    expect(copies(), hasLength(1));
    outbox.attach('m', server.connect());
    await until(() => server.received['c']?.isNotEmpty ?? false);
    expect(server.received['c']!.single.files.single['size'], 5);
    await until(() => copies().isEmpty);
  });

  test('stay when another message with the same file arrived', () async {
    final server = FakeServer();
    final file = pick('a.jpg');
    memory.saveDraft(ref('c'), ChatMessage(files: [file]));
    await copied(ref('c'), 1);
    outbox
      ..add(ref('d'), ChatMessage(files: [file]), mode: SendMode.now)
      ..attach('m', server.connect());
    await until(() => outbox.of(ref('d')).value.isEmpty);
    await pumpEventQueue();
    emptyThePicker();
    expect(await read(ref('c')), 'a.jpg=a.jpg');
  });

  test('that were taken out while they are copied leave nothing', () async {
    memory
      ..saveDraft(ref('c'), ChatMessage(text: 'x', files: [pick('a.jpg')]))
      ..saveDraft(ref('c'), const ChatMessage(text: 'x'));
    await until(() async {
      await pumpEventQueue();
      return kept.existsSync() && copies().isEmpty;
    });
    expect(memory.draft(ref('c'))!.files, isEmpty);
  });

  test('go with the chat and with the machine', () async {
    memory
      ..saveDraft(ref('c'), ChatMessage(files: [pick('a.jpg')]))
      ..saveDraft(ref('d'), ChatMessage(files: [pick('b.jpg')]));
    await copied(ref('c'), 1);
    await copied(ref('d'), 1);
    memory.flush();
    memory.forgetChat(ref('c'));
    await until(() => copies().length == 1);
    memory.forgetMachine('m');
    await until(() => copies().isEmpty);
  });
}
