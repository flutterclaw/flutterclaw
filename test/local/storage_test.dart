import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart' show LocalNode;
import 'package:fc_runtime/fc_runtime.dart' hide DataState;
// The limit of the database is nobody's business but that of a test.
// ignore: implementation_imports
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/testing.dart' show damagePageOf;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/old_key.dart' show oldKeyName;
import 'package:flutterclaw/local/node/storage/tar.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// A phone with an account, a chat, a file and an agent.
Future<TestPhone> _usedPhone() async {
  final test = await TestPhone.start();
  final phone = test.now;
  await phone.accounts.connect('fake', key: 'sk-secret');
  await phone.agents.create(const AgentDraft(name: 'Ada'));
  await phone.agents.writeFile(
    phone.agent.id,
    'notes/añejo.txt',
    utf8.encode('hello'),
  );
  // What commands got to run, which is there as the skill itself.
  await phone.agents.writeFile(
    phone.agent.id,
    '.skills/tea/brew.py',
    utf8.encode('print()'),
  );
  await phone.agents.writeDocument(
    phone.agent.id,
    AgentDocument.instructions,
    'Pretend to be a butler.',
  );
  await phone.say('Remember the milk');
  return test;
}

Future<String> _backUp(TestPhone test, {String? password}) async {
  final steps = await test.now.storage.backUp(password: password).toList();
  expect(steps.last.done, 1);
  expect(
    steps.take(steps.length - 1).map((step) => step.path),
    everyElement(isNull),
  );
  final path = steps.last.path!;
  // Out of the way of the next one.
  return File(path)
      .renameSync('${test.root.path}/${path.split('/').last}')
      .path;
}

Future<int> _chats(TestPhone test) => test.now.there(
  (node) => node.runtime.usage
      .daily(since: DateTime.now().subtract(const Duration(days: 2)))
      .length,
);

Directory _beside(TestPhone test, String suffix) =>
    Directory('${test.files.home}.$suffix');

void _leavingNoSpace(LocalNode node) {
  // SQLite never lets the limit fall below what is in use.
  kernelOf(node.runtime).store.execute('PRAGMA max_page_count = 1');
  // Small ones as well, or something small would find a gap and make the phone
  // look as if it had space again.
  for (final size in const [200000, 2000, 200, 1]) {
    for (var i = 0; i < 1000; i++) {
      try {
        node.runtime.storage.write('large $size $i', 'x' * size);
      } on Exception {
        break;
      }
    }
  }
}

void _leavingSpace(LocalNode node) =>
    kernelOf(node.runtime).store.execute('PRAGMA max_page_count = 100000');

Future<SessionRecord> _sending(LocalNode node, String text) async {
  final runtime = node.runtime;
  final session = await runtime.sessions.create(
    NewSession(requestId: text, source: SessionSource.app),
    by: Principal.owner,
  );
  final end = runtime.events.firstWhere(
    (event) => event is TurnCompleted && event.sessionId == session.id,
  );
  await runtime.prompts.submit(
    PromptSubmission(
      sessionId: session.id,
      submissionId: text,
      text: 'Words: $text',
      attachments: [
        await runtime.media.import(
          Stream.value(utf8.encode('File: $text')),
          name: '$text.txt',
          mimeType: 'text/plain',
        ),
      ],
    ),
    by: Principal.owner,
  );
  await end;
  return runtime.sessions.find(session.id)!;
}

/// Returns the hash of the file.
Future<String> _sendingFile(LocalNode node) async {
  final session = await _sending(node, 'shopping');
  return node.runtime.sessions
      .messages(session.id, const MessageQuery())
      .messages
      .expand((message) => message.media)
      .single
      .blob
      .sha256;
}

Future<void> _sendingAndDeleting(LocalNode node) async {
  final session = await _sending(node, 'zebracrossing');
  await node.runtime.sessions.mutate(
    SessionMutation(
      sessionId: session.id,
      requestId: 'delete',
      change: const DeleteSession(),
      expectedRevision: session.revision,
      expectedGeneration: session.generation,
    ),
    by: Principal.owner,
  );
}

void main() {
  test('tells what takes space, and what was used', () async {
    final test = await _usedPhone();
    final storage = test.now.storage;
    await test.now.agents.writeFile(
      test.now.agent.id,
      'big',
      List.filled(50000, 7),
    );
    var facts = await storage.facts();
    expect(facts.chats, greaterThan(4096));
    expect(facts.files, greaterThan(50000));
    final before = facts.files;
    expect((facts.trash, facts.oldVersion), (0, null));
    await test.now.agents.deleteFile(test.now.agent.id, 'big');
    facts = await storage.facts();
    expect(facts.trash, greaterThanOrEqualTo(50000));
    expect(facts.files, before - 50000);

    final usage = await storage.usage(
      since: DateTime.now().subtract(const Duration(days: 2)),
    );
    expect(usage.single.usage.output, greaterThan(0));
    expect(
      await storage.usage(since: DateTime.now(), agentId: 'nobody'),
      isEmpty,
    );
  });

  group('a backup', () {
    test('without a password has no keys, and opens anywhere', () async {
      final test = await _usedPhone();
      final path = await _backUp(test);
      expect(path, endsWith('.tar.gz'));
      final listing = await Process.run('tar', ['-tzf', path]);
      expect(listing.exitCode, 0, reason: '${listing.stderr}');
      expect(listing.stdout, contains('home/state.db'));
      // Which of the instructions are from the user.
      expect(listing.stdout, contains('home/agents/default/origins.json'));
      expect(listing.stdout, isNot(contains('secrets')));
      expect(listing.stdout, isNot(contains('gateway.db')));
      expect(listing.stdout, isNot(contains('.skills')));
      final all = await Process.run('tar', [
        '-xzOf',
        path,
      ], stdoutEncoding: latin1);
      expect(all.stdout, isNot(contains('sk-secret')));
      expect(all.stdout, contains('hello'));
      // Nothing is left behind.
      expect(_beside(test, 'snapshot').existsSync(), isFalse);

      // The same phone keeps its keys.
      await test.now.agents.create(const AgentDraft(name: 'Later'));
      final key = await test.now.connections.createKey('Laptop');
      final steps = await test.now.storage.bringBack(path).toList();
      expect(steps.last.done, 1);
      final phone = test.now;
      expect(phone.agents.all.value.map((agent) => agent.name), [
        isNot('Later'),
        'Ada',
      ]);
      expect(await _chats(test), 1);
      expect(phone.accounts.all.value.single.isConfigured, isTrue);
      expect(
        phone.connections.clients.value.single.id,
        key.client.id,
        reason: 'who may connect belongs to the phone',
      );
      expect(
        utf8.decode(
          await phone.agents.readFile(phone.agent.id, 'notes/añejo.txt'),
        ),
        'hello',
      );
      for (final suffix in ['restored', 'replaced', 'incoming']) {
        expect(_beside(test, suffix).existsSync(), isFalse, reason: suffix);
      }
    });

    test('with a password moves everything to another phone', () async {
      final test = await _usedPhone();
      final path = await _backUp(test, password: 'örtlich 7');
      expect(path, endsWith('.fcbackup'));
      expect(
        latin1.decode(File(path).readAsBytesSync()),
        isNot(contains('sk-secret')),
      );

      final other = await TestPhone.start();
      await other.now.accounts.connect('fake', key: 'sk-other');
      expect(await other.now.storage.needsPassword(path), isTrue);
      for (final (password, lock) in [
        (null, BackupLock.passwordMissing),
        ('', BackupLock.passwordMissing),
        ('ortlich 7', BackupLock.passwordWrong),
      ]) {
        await expectLater(
          other.now.storage.bringBack(path, password: password).drain<void>(),
          throwsA(
            isA<Trouble>()
                .having((it) => it.kind, 'kind', TroubleKind.rejected)
                .having(BackupLock.of, 'lock', lock),
          ),
        );
      }
      expect(_beside(other, 'incoming').existsSync(), isFalse);
      await other.now.storage
          .bringBack(path, password: 'örtlich 7')
          .drain<void>();
      // Without closing the app as well.
      await other.now.restart();
      expect(other.now.agents.all.value, hasLength(2));
      expect(other.now.accounts.all.value.single.isConfigured, isTrue);
      final keychain = File('${other.root.path}/keychain').readAsStringSync();
      expect(keychain, contains('sk-secret'));
      expect(keychain, isNot(contains('sk-other')));
      expect(keychain, isNot(contains('restored_secrets')));
    });

    test('can be given up, and leaves nothing behind', () async {
      final test = await _usedPhone();
      final storage = test.now.storage;
      await test.now.agents.writeFile(
        test.now.agent.id,
        'big',
        List.filled(3 << 20, 7),
      );
      final begun = Completer<void>();
      final backup = storage.backUp(password: 'secret').listen((_) {
        if (!begun.isCompleted) begun.complete();
      });
      await begun.future;
      await backup.cancel();
      // The next one waits until the first is cleared away.
      final path = await _backUp(test);
      expect(Directory(test.files.exports).listSync(), isEmpty);
      expect(_beside(test, 'snapshot').existsSync(), isFalse);

      final step = Completer<void>();
      final back = storage.bringBack(path).listen((_) {
        if (!step.isCompleted) step.complete();
      });
      await step.future;
      await back.cancel();
      await storage.backUp().drain<void>();
      expect(_beside(test, 'incoming').existsSync(), isFalse);
    });

    test('two at the same time come one after the other', () async {
      final test = await _usedPhone();
      final results = await Future.wait([
        test.now.storage.backUp().last,
        test.now.storage.backUp(password: 'x').last,
      ]);
      expect(results.map((step) => step.done), [1, 1]);
      expect(File(results.last.path!).existsSync(), isTrue);
    });

    test('has nothing of a deleted chat', () async {
      final test = await _usedPhone();
      await test.now.there(_sendingAndDeleting);
      final kept = await test.now.there(_sendingFile);
      final path = await _backUp(test);
      final database = await Process.run('tar', [
        '-xzOf',
        path,
        'home/state.db',
      ], stdoutEncoding: latin1);
      expect(database.stdout, contains('Remember the milk'));
      expect(database.stdout, isNot(contains('zebracrossing')));
      final listing = await Process.run('tar', ['-tzf', path]);
      final media = (listing.stdout as String)
          .split('\n')
          .where((name) => name.startsWith('home/media/'));
      expect(media, [endsWith('/$kept')]);
    });

    test('of damaged chats says so, and brings back the rest', () async {
      final test = await _usedPhone();
      await test.close();
      // No start reads it, so nobody has met the damage yet.
      damagePageOf('messages_turn', '${test.files.home}/state.db');
      await test.open();
      expect(await _chats(test), 1);
      for (final password in [null, 'ortlich']) {
        final last = await test.now.storage.backUp(password: password).last;
        expect(last.hasDamagedChats, isTrue);
        expect(_beside(test, 'snapshot').existsSync(), isFalse);

        final other = await TestPhone.start();
        await other.now.storage
            .bringBack(last.path!, password: password)
            .drain<void>();
        expect(other.now.agents.all.value, hasLength(2));
        expect(await _chats(other), 0);
        final aside = other.now.storage.data.value.damagedCopy!;
        final old = latin1.decode(File(aside.path).readAsBytesSync());
        expect(old, contains('Remember the milk'));
      }
      // The chats are where they were.
      expect(await _chats(test), 1);
    });

    test('that is none is refused', () async {
      final test = await TestPhone.start();
      final storage = test.now.storage;
      Future<String> file(String name, List<int> bytes) async {
        final file = File('${test.root.path}/$name');
        await file.writeAsBytes(bytes);
        return file.path;
      }

      final extracted = await Process.run('tar', [
        '-xzOf',
        await _backUp(test),
        'home/state.db',
      ], stdoutEncoding: latin1);
      final database = extracted.stdout as String;

      Future<String> tar(String name, Map<String, String> files) async => file(
        name,
        gzip.encode(
          await writeTar([
            for (final MapEntry(:key, :value) in files.entries)
              TarSource.bytes(key, latin1.encode(value)),
          ]).expand((chunk) => chunk).toList(),
        ),
      );

      const about = '{"format": 1, "app": "2.0.0"}';
      final good = await tar('good', {
        'backup.json': about,
        'home/state.db': database,
      });
      final refused = {
        await file('text', utf8.encode('Hello')): TroubleKind.broken,
        await file('empty', const []): TroubleKind.broken,
        await file('cut', File(good).readAsBytesSync().sublist(0, 60)):
            TroubleKind.broken,
        await tar('foreign', {'readme': 'x'}): TroubleKind.broken,
        await tar('no-database', {'backup.json': about}): TroubleKind.broken,
        await tar('emptied', {'backup.json': about, 'home/state.db': ''}):
            TroubleKind.broken,
        await tar('damaged', {
          'backup.json': about,
          'home/state.db': database.replaceRange(8192, 16384, 'x' * 8192),
        }): TroubleKind.broken,
        await tar('outside', {
          'backup.json': about,
          'home/state.db': database,
          'home/agents/../../../evil': 'x',
        }): TroubleKind.broken,
        await tar('newer', {
          'backup.json': '{"format": 1, "app": "2.0.10+7"}',
          'home/state.db': database,
        }): TroubleKind.appTooOld,
        await tar('newer-format', {
          'backup.json': '{"format": 2, "app": "2.0.0"}',
        }): TroubleKind.appTooOld,
      };
      for (final MapEntry(key: path, value: kind) in refused.entries) {
        await expectLater(
          storage.bringBack(path).drain<void>(),
          throwsTrouble(kind),
          reason: path,
        );
        expect(_beside(test, 'incoming').existsSync(), isFalse);
        expect(_beside(test, 'restored').existsSync(), isFalse);
      }
      await expectLater(
        storage.bringBack('${test.root.path}/missing').drain<void>(),
        throwsA(isA<Trouble>()),
      );

      // Somebody has added a list of who may connect, and a key of version 1.
      await storage
          .bringBack(
            await tar('added', {
              'backup.json': about,
              'home/state.db': database,
              'secrets.json': '{"$oldKeyName": "known-to-somebody-else"}',
              'home/gateway.db': 'x',
              'home/agents/a/SOUL.md': 'x',
              'elsewhere': 'x',
            }),
          )
          .drain<void>();
      // The agents work with it already.
      expect(_beside(test, 'restored').existsSync(), isFalse);
      final home = test.files.home;
      expect(File('$home/agents/a/SOUL.md').readAsStringSync(), 'x');
      expect(File('$home/gateway.db').readAsBytesSync(), isNot([120]));
      expect(test.now.connections.clients.value, isEmpty);
      expect(
        FileSystemEntity.typeSync('$home/elsewhere'),
        FileSystemEntityType.notFound,
      );
    });
  });

  test('a backup of an earlier version, with a log beside the database, is '
      'brought back', () async {
    final test = await _usedPhone();
    final home = test.files.home;
    // What was stored last is only in the log while the database is open.
    expect(File('$home/state.db-wal').lengthSync(), greaterThan(0));
    final path = '${test.root.path}/earlier.tar.gz';
    final tar = await writeTar([
      TarSource.bytes(
        'backup.json',
        utf8.encode('{"format": 1, "app": "2.0.0"}'),
      ),
      for (final name in ['state.db', 'state.db-wal'])
        TarSource.bytes('home/$name', File('$home/$name').readAsBytesSync()),
    ]).expand((chunk) => chunk).toList();
    File(path).writeAsBytesSync(gzip.encode(tar));

    final other = await TestPhone.start();
    expect(await _chats(other), 0);
    await other.now.storage.bringBack(path).drain<void>();
    expect(await _chats(other), 1);
  });

  test('a damaged database is set aside, told and can be deleted', () async {
    final test = await _usedPhone();
    expect(test.now.storage.data.value, const DataState());
    await test.close();
    final database = File('${test.files.home}/state.db');
    for (final log in ['-wal', '-shm']) {
      final file = File('${database.path}$log');
      if (file.existsSync()) file.deleteSync();
    }
    database.writeAsStringSync('no database at all ' * 1000);
    await test.open();
    final storage = test.now.storage;
    final state = await next(
      storage.data,
      (state) => state.damagedCopy != null,
    );
    expect(await _chats(test), 0);
    final path = state.damagedCopy!.path;
    expect(File(path).existsSync(), isTrue);
    final isGone = next(storage.data, (state) => state.damagedCopy == null);
    await storage.deleteDamagedCopy();
    await isGone;
    expect(File(path).existsSync(), isFalse);
  });

  test('a full phone is told, and that there is space again', () async {
    final test = await _usedPhone();
    final storage = test.now.storage;
    final isFull = next(storage.data, (state) => state.isFull);
    await test.now.there(_leavingNoSpace);
    await isFull;
    expect((await storage.lookForSpace()).isFull, isTrue);
    await test.now.there(_leavingSpace);
    expect((await storage.lookForSpace()).isFull, isFalse);
    await next(storage.data, (state) => !state.isFull);
  });

  test('a restore that is interrupted is finished', () async {
    final test = await _usedPhone();
    final path = await _backUp(test, password: 'x');
    await test.now.agents.create(const AgentDraft(name: 'Later'));
    await test.now.storage.bringBack(path, password: 'x').drain<void>();
    await test.close();
    // Killed after the old data was put aside.
    Directory(test.files.home).renameSync('${test.files.home}.replaced');
    await test.open();
    expect(test.now.state.value, isA<PhoneReady>());
    expect(test.now.agents.all.value, hasLength(2));
    expect(_beside(test, 'replaced').existsSync(), isFalse);

    // Killed while a backup was being unpacked: nothing has happened.
    await test.close();
    _beside(test, 'incoming').createSync();
    File('${test.files.home}.incoming/state.db').writeAsStringSync('half');
    await test.open();
    expect(test.now.agents.all.value, hasLength(2));
    expect(_beside(test, 'incoming').existsSync(), isFalse);
  });

  test('everything is erased, also what version 1 left', () async {
    final test = await _usedPhone();
    Directory('${test.root.path}/old').createSync();
    File('${test.root.path}/old/config.json').writeAsStringSync('{}');
    await test.now.connections.createKey('Laptop');
    await test.now.storage.eraseEverything();
    final phone = test.now;
    expect(phone.state.value, isA<PhoneReady>());
    expect(phone.agents.all.value, hasLength(1));
    expect(phone.accounts.all.value.single.isConfigured, isFalse);
    expect(phone.connections.clients.value, isEmpty);
    expect(await _chats(test), 0);
    expect(Directory('${test.root.path}/old').existsSync(), isFalse);
    expect(File('${test.root.path}/keychain').readAsStringSync(), '{}');
  });

  test('erasing goes on after the app was killed', () async {
    final test = await _usedPhone();
    await test.close();
    File('${test.files.home}.erasing').createSync();
    await test.open();
    expect(test.now.agents.all.value, hasLength(1));
    expect(File('${test.files.home}.erasing').existsSync(), isFalse);
    expect(
      File('${test.root.path}/keychain').readAsStringSync(),
      isNot(contains('sk-secret')),
    );
  });

  test('is possible for an agent that does not start any more', () async {
    final test = await _usedPhone();
    await test.close();
    File('${test.files.home}/state.db').deleteSync();
    Directory('${test.files.home}/state.db').createSync();
    final phone = await test.open();
    expect(phone.state.value, isA<PhoneBroken>());
    await phone.storage.eraseEverything();
    expect(phone.state.value, isA<PhoneReady>());
  });

  test('a backup mends a phone whose agent does not start any more', () async {
    final test = await _usedPhone();
    final path = await _backUp(test, password: 'x');
    await test.close();
    File('${test.files.home}/state.db').deleteSync();
    Directory('${test.files.home}/state.db').createSync();
    final phone = await test.open();
    expect(phone.state.value, isA<PhoneBroken>());
    // The space is told all the same, and what only the agent knows is not.
    expect((await phone.storage.facts()).total, greaterThan(0));
    await expectLater(
      phone.storage.trash(),
      throwsTrouble(TroubleKind.notReady),
    );
    expect(await phone.storage.needsPassword(path), isTrue);
    await phone.storage.bringBack(path, password: 'x').drain<void>();
    expect(phone.state.value, isA<PhoneReady>());
    expect(phone.agents.all.value, hasLength(2));
    expect(await _chats(test), 1);
  });
}
