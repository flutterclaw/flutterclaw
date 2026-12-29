import 'dart:io';
import 'dart:typed_data';

import 'package:fc_client/src/store/client_db.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late String path;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_client_db');
    path = p.join(directory.path, 'deep', 'client.db');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  void addMachine(ClientDb db, String id, {String address = 'http://a:1'}) =>
      db.run(
        'INSERT INTO machines(id, kind, address, added_at, position, state) '
        "VALUES(?, 'hermes', ?, 1, 1, 'known')",
        [id, address],
      );

  List<Object?> machines(ClientDb db) => [
    for (final row in db.select('SELECT id FROM machines ORDER BY id'))
      row.columnAt(0),
  ];

  test('keeps what was written, also when it is not closed', () {
    addMachine(ClientDb.open(path), 'a');
    final db = ClientDb.open(path);
    expect(machines(db), ['a']);
    db.close();
  });

  test('a message that waits in the file of version 2.0.0 goes on waiting', () {
    final old = ClientDb.open(path);
    addMachine(old, 'a');
    old
      ..run(
        'INSERT INTO outbox(id, machine_id, agent_id, chat_id, text, mode, '
        'created_at, wanted_at, may_have_left) '
        "VALUES('m', 'a', 'default', 'c', 'Hello', 'send', 1, 1, 1)",
      )
      ..run('ALTER TABLE outbox DROP COLUMN is_shared')
      ..run('PRAGMA user_version = 3')
      ..close();

    final db = ClientDb.open(path);
    expect(machines(db), ['a']);
    final message = db.select('SELECT * FROM outbox').single;
    expect(message['text'], 'Hello');
    expect(message['may_have_left'], 1);
    expect(message['is_shared'], 0);
    db.close();
  });

  test('a file that is no database is set aside', () {
    Directory(p.dirname(path)).createSync();
    File(path).writeAsStringSync('nonsense' * 1000);
    final db = ClientDb.open(path);
    addMachine(db, 'a');
    expect(machines(db), ['a']);
    expect(File('$path.damaged').readAsStringSync(), startsWith('nonsense'));
    db.close();
  });

  test('a file of a newer version is set aside', () {
    final newer = ClientDb.open(path);
    addMachine(newer, 'a');
    newer.close();
    sqlite3.open(path)
      ..execute('PRAGMA user_version = 99')
      ..close();
    final db = ClientDb.open(path);
    expect(db.selectOne('SELECT count(*) FROM chats')!.columnAt(0), 0);
    // The tables that matter are still understood.
    expect(machines(db), ['a']);
    db.close();
  });

  /// Overwrites the root page of [table].
  void damage(String table) {
    final raw = sqlite3.open(path);
    final root =
        raw
                .select('SELECT rootpage FROM sqlite_schema WHERE name = ?', [
                  table,
                ])
                .first
                .columnAt(0)
            as int;
    raw
      ..execute('PRAGMA wal_checkpoint(TRUNCATE)')
      ..close();
    final file = File(path).openSync(mode: FileMode.append);
    file
      ..setPositionSync((root - 1) * 4096)
      ..writeFromSync(Uint8List(4096)..fillRange(0, 4096, 0x5a))
      ..closeSync();
  }

  test('damage that shows later is repaired without losing machines', () {
    final before = ClientDb.open(path);
    addMachine(before, 'a');
    before
      ..run("INSERT INTO facts VALUES('a', 'info', '{}')")
      ..close();
    damage('facts');

    final db = ClientDb.open(path);
    expect(db.select('SELECT * FROM facts'), isEmpty);
    expect(machines(db), ['a']);
    db.transaction(() => addMachine(db, 'b'));
    expect(machines(db), ['a', 'b']);
    db.close();
  });

  test('a transaction that meets damage is repeated as a whole', () {
    final before = ClientDb.open(path);
    addMachine(before, 'a');
    before.close();
    damage('facts');

    final db = ClientDb.open(path)..transaction(() {});
    db.transaction(() {
      addMachine(db, 'b');
      db.run("INSERT INTO facts VALUES('b', 'info', '{}')");
    });
    expect(machines(db), ['a', 'b']);
    expect(db.select('SELECT * FROM facts'), hasLength(1));
    db.close();
  });

  test('a transaction that fails changes nothing', () {
    final db = ClientDb.memory();
    expect(
      () => db.durable(() {
        addMachine(db, 'a');
        addMachine(db, 'a');
      }),
      throwsA(isA<SqliteException>()),
    );
    expect(machines(db), isEmpty);
    expect(db.selectOne('PRAGMA synchronous')!.columnAt(0), 1);
    db.close();
  });

  test('errors do not contain what was written', () {
    final db = ClientDb.memory();
    addMachine(db, 'a');
    expect(
      () => addMachine(db, 'a', address: 'my secret'),
      throwsA(predicate((error) => !'$error'.contains('my secret'))),
    );
    db.close();
  });

  test('erasing also covers what was deleted before in the usual way', () {
    Directory(p.dirname(path)).createSync();
    final db = ClientDb.open(path);
    void add(String name) =>
        db.run('INSERT INTO facts VALUES(?, ?, ?)', ['m', name, 'x-$name']);
    add('kept');
    add('forget-me');
    // Moves the entry from the log into the page it shares with the other one.
    db
      ..erase(() {})
      ..run('DELETE FROM facts WHERE name = ?', ['forget-me'])
      ..erase(() {});

    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      final text = String.fromCharCodes(file.readAsBytesSync());
      expect(text.contains('forget-me'), isFalse, reason: file.path);
    }
    db.close();
  });

  test('erasing leaves no trace in any file', () {
    Directory(p.dirname(path)).createSync();
    final db = ClientDb.open(path);
    for (var i = 0; i < 200; i++) {
      addMachine(db, '$i', address: 'forget-me-$i');
    }
    File('$path.damaged').writeAsStringSync('forget-me');
    db.erase(() => db.run('DELETE FROM machines'));
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      final text = String.fromCharCodes(file.readAsBytesSync());
      expect(text.contains('forget-me'), isFalse, reason: file.path);
    }
    db.close();
  });
}
