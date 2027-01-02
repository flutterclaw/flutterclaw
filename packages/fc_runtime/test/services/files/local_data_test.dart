import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/store/state_db.dart' show StateDb;
import 'package:fc_runtime/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late TestRuntime phone;
  late DataService data;
  late Directory elsewhere;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    data = phone.runtime.data;
    elsewhere = Directory.systemTemp.createTempSync('fc_copy_');
    addTearDown(() => elsewhere.deleteSync(recursive: true));
  });

  void write(String key, int bytes) =>
      phone.runtime.storage.write(key, 'x' * bytes);

  /// Lets the database grow by [pages], as if that was all the phone has left.
  void leaveSpaceFor(int pages) {
    final store = kernelOf(phone.runtime).store;
    // SQLite never lets the limit fall below what is in use.
    store.execute('PRAGMA max_page_count = 1');
    if (pages > 0) store.execute('PRAGMA max_page_count = $pages');
  }

  group('a full phone', () {
    test('is told once, and again when there is space', () async {
      final told = <bool>[];
      data.changes.listen((state) => told.add(state.isFull));
      expect(data.state, const DataState());

      leaveSpaceFor(0);
      for (var i = 0; i < 2; i++) {
        expect(
          () => write('large', 200000),
          throwsA(isA<SqliteException>()),
          reason: 'attempt $i',
        );
      }
      expect(data.state.isFull, isTrue);

      leaveSpaceFor(100000);
      write('large', 200000);
      expect(data.state.isFull, isFalse);
      await pumpEventQueue();
      expect(told, [true, false]);
    });

    test('is told when a transaction fails', () {
      leaveSpaceFor(0);
      final store = kernelOf(phone.runtime).store;
      expect(
        () => store.transaction(() => write('large', 200000)),
        throwsA(isA<SqliteException>()),
      );
      expect(data.state.isFull, isTrue);
      leaveSpaceFor(100000);
      store.transaction(() {});
      expect(data.state.isFull, isTrue, reason: 'nothing was written');
      store.transaction(() => write('large', 200000));
      expect(data.state.isFull, isFalse);
    });

    test('is asked again when the user comes back', () {
      leaveSpaceFor(0);
      expect(() => write('large', 200000), throwsA(isA<SqliteException>()));
      leaveSpaceFor(100000);
      expect(data.state.isFull, isTrue);
      expect(data.check().isFull, isFalse);
    });
  });

  test('a database that was set aside is told until it is deleted', () async {
    final home = phone.home;
    File('$home/state.db.damaged-1000').writeAsStringSync('older');
    File('$home/state.db.damaged-2000').writeAsStringSync('latest');
    File('$home/state.db.damaged-2000-wal').writeAsStringSync('its log');
    expect(data.state.damagedCopy, isNull);
    final copy = data.check().damagedCopy!;
    expect(copy.path, endsWith('/state.db.damaged-2000'));
    expect(copy.at, DateTime.utc(1970, 1, 1, 0, 0, 2));

    File(copy.path).deleteSync();
    expect(data.check().damagedCopy!.path, endsWith('-1000'));
  });

  group('a copy', () {
    test('opens as a home and has what was stored while it was made', () async {
      phone.model.says('Noted.');
      await phone.ask('Remember the milk');
      // More than one step.
      write('large', 6 << 20);
      final target = Directory('${elsewhere.path}/home')..createSync();
      final copying = data.copyTo('${target.path}/state.db');
      await pumpEventQueue();
      write('late', 3);
      await copying;
      expect(
        [for (final file in target.listSync()) file.path.split('/').last],
        ['state.db'],
      );

      final db = sqlite3.open('${target.path}/state.db');
      addTearDown(db.close);
      expect(db.select('PRAGMA integrity_check').single.columnAt(0), 'ok');
      expect(
        db
            .select(
              "SELECT key FROM state_meta WHERE key IN ('app.large', "
              "'app.late')",
            )
            .length,
        2,
      );
      expect(
        db.select("SELECT 1 FROM messages WHERE content = 'Noted.'"),
        hasLength(1),
      );
    });

    test('has nothing of a deleted chat after it was cleaned', () async {
      final media = phone.runtime.media;
      Future<Attachment> file(String text, String name) => media.import(
        Stream.value(utf8.encode(text)),
        name: name,
        mimeType: 'text/plain',
      );
      final kept = await file('kept', 'shopping.txt');
      phone.model.says('Noted.');
      await phone.ask('Remember the milk', attachments: [kept]);

      final session = await phone.newSession();
      phone.model.says('Of course. ${'filler ' * 3000}');
      await phone.ask(
        'My pin is zebracrossing',
        sessionId: session.id,
        attachments: [await file('gone', 'divorce.txt')],
      );
      await phone.until(
        () => phone.runtime.sessions.find(session.id)!.title != null,
      );
      final now = phone.runtime.sessions.find(session.id)!;
      await phone.runtime.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'delete',
          change: const DeleteSession(),
          expectedRevision: now.revision,
          expectedGeneration: now.generation,
        ),
        by: Principal.owner,
      );

      final target = Directory('${elsewhere.path}/home')..createSync();
      final path = '${target.path}/state.db';
      await data.copyTo(path);
      String text() => latin1.decode(File(path).readAsBytesSync());
      expect(text(), contains('zebracrossing'));
      expect(removeDeletedFrom(path), {kept.blob.sha256});
      expect(isSoundDatabase(path), isTrue);
      expect(target.listSync(), hasLength(1));
      // Words of three letters are in the index of parts.
      for (final gone in ['zebra', 'divorce', 'zeb']) {
        expect(text(), isNot(contains(gone)));
      }

      final db = sqlite3.open(path);
      addTearDown(db.close);
      expect(
        db.select("SELECT 1 FROM messages_fts WHERE messages_fts MATCH 'milk'"),
        isNotEmpty,
      );
      expect(
        db.select('SELECT name FROM attachments').single['name'],
        kept.name,
      );
      // The start settles what was under way where the copy was made.
      expect(
        db.select('SELECT 1 FROM state_meta WHERE key = ?', [StateDb.copyMark]),
        hasLength(1),
      );
    });

    test('never replaces a file', () async {
      final path = '${elsewhere.path}/mine';
      File(path).writeAsStringSync('mine');
      await expectLater(
        data.copyTo(path),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => refusal.reason,
            'reason',
            RefusalReason.invalidParams,
          ),
        ),
      );
      expect(File(path).readAsStringSync(), 'mine');
    });

    test('that cannot be written leaves nothing', () async {
      await expectLater(
        data.copyTo('${elsewhere.path}/no/such/folder'),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => refusal.reason,
            'reason',
            RefusalReason.storageUnavailable,
          ),
        ),
      );
    });

    test('ends when the runtime closes', () async {
      write('large', 6 << 20);
      final copying = expectLater(
        data.copyTo('${elsewhere.path}/copy'),
        throwsA(
          isA<RuntimeRefusal>().having(
            (refusal) => refusal.reason,
            'reason',
            RefusalReason.runtimeDraining,
          ),
        ),
      );
      await pumpEventQueue();
      await phone.runtime.close();
      await copying;
      expect(elsewhere.listSync(), isEmpty);
    });
  });
}
