import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/migration/migration_failure.dart';
import 'package:fc_runtime/testing.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'realistic_home.dart';
import 'support.dart';

void main() {
  test('it can die at any operation and is done once afterwards', () async {
    final reference = UpdatedPhone();
    writeRealisticHome(reference.legacy);
    final counter = DyingDisk(reference.directory.path, 1 << 30);
    final wanted = await IOOverrides.runWithIOOverrides(
      reference.migrate,
      counter,
    );
    final expected = await _contentsOf(reference);
    expect(counter.operations, greaterThan(50));

    for (var limit = 0; limit < counter.operations; limit++) {
      final phone = UpdatedPhone();
      writeRealisticHome(phone.legacy);
      await expectLater(
        IOOverrides.runWithIOOverrides(
          phone.migrate,
          DyingDisk(phone.directory.path, limit),
        ),
        throwsA(isA<MigrationPostponed>()),
        reason: 'operation $limit',
      );
      expect(Directory(phone.home).existsSync(), isFalse);

      final report = await phone.migrate();
      expect(report!.toJson(), wanted!.toJson(), reason: 'operation $limit');
      expect(await _contentsOf(phone), expected, reason: 'operation $limit');
      expect(Directory(p.dirname(phone.home)).listSync().map((it) => it.path), [
        phone.home,
      ], reason: 'operation $limit');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a killed process leaves nothing that disturbs the next one', () async {
    final first = UpdatedPhone();
    writeRealisticHome(first.legacy);
    // What was on the disk each time a step was announced.
    final images = <Directory>[];
    final wanted = await first.migrate(
      onProgress: (progress) {
        final left = Directory('${first.home}.from-version-1');
        if (!left.existsSync()) return;
        final image = Directory(
          p.join(first.directory.path, 'image-${images.length}'),
        );
        _copy(left, image);
        images.add(image);
      },
    );
    final expected = await _contentsOf(first);
    expect(images.length, greaterThan(4));
    for (final image in images) {
      final phone = UpdatedPhone();
      writeRealisticHome(phone.legacy);
      _copy(image, Directory('${phone.home}.from-version-1'));
      // Secrets that were stored already are simply stored again.
      phone.host.secrets.values.addAll(first.host.secrets.values);
      expect((await phone.migrate())!.toJson(), wanted!.toJson());
      expect(await _contentsOf(phone), expected);
      expect(Directory(p.dirname(phone.home)).listSync(), hasLength(1));
    }
  });

  test('a second call does nothing', () async {
    final phone = UpdatedPhone()..legacy.config(const {});
    final both = await Future.wait([phone.migrate(), phone.migrate()]);
    expect(both.first, same(both.last));
    expect(both.first, isNotNull);
    expect(await phone.migrate(), isNull);
  });

  test('without old data there is nothing to do', () async {
    final phone = UpdatedPhone();
    expect(await phone.migrate(), isNull);
    phone.legacy.directory.deleteSync();
    expect(await phone.migrate(), isNull);
    expect(Directory(phone.home).existsSync(), isFalse);
  });

  test('a locked keychain postpones it, on either side', () async {
    final phone = UpdatedPhone();
    writeRealisticHome(phone.legacy);
    await expectLater(
      migrateFromVersion1(
        from: LegacySource(
          directory: phone.legacy.path,
          readSecret: (key) => throw StateError('locked: $key'),
        ),
        home: phone.home,
        secrets: phone.host.secrets,
      ),
      throwsA(_postponed(MigrationObstacle.keychainUnavailable)),
    );
    await expectLater(
      phone.migrate(secrets: _LockedSecrets()),
      throwsA(_postponed(MigrationObstacle.keychainUnavailable)),
    );
    expect(Directory(p.dirname(phone.home)).listSync(), isEmpty);
    expect(await phone.migrate(), isNotNull);
  });

  test('too little space postpones it before anything is written', () async {
    final phone = UpdatedPhone();
    phone.legacy.transcript('webchat:default').user('x' * 1000);
    await expectLater(
      phone.migrate(readFreeSpace: () async => 1000),
      throwsA(
        _postponed(MigrationObstacle.storageFull).having(
          (error) => error.missingBytes,
          'missing',
          greaterThan(30 * 1024 * 1024),
        ),
      ),
    );
    expect(await phone.migrate(readFreeSpace: () async => null), isNotNull);
  });

  test('text needs more space than before, and pictures do not', () async {
    const megabyte = 1024 * 1024;
    Future<int?> readFreeSpace() async => 38 * megabyte;

    final writer = UpdatedPhone();
    final text = writer.legacy.transcript('webchat:default');
    for (var i = 0; i < 4 * 32; i++) {
      text.user('x' * 32 * 1024);
    }
    await expectLater(
      writer.migrate(readFreeSpace: readFreeSpace),
      throwsA(
        _postponed(MigrationObstacle.storageFull).having(
          (error) => error.missingBytes,
          'missing',
          inInclusiveRange(10 * megabyte, 11 * megabyte),
        ),
      ),
    );

    final photographer = UpdatedPhone();
    photographer.legacy.transcript('webchat:default').user([
      {
        'type': 'image',
        'data': base64Encode(Uint8List(3 * megabyte)),
        'mimeType': 'image/png',
      },
    ]);
    final report = await photographer.migrate(readFreeSpace: readFreeSpace);
    expect(report!.counts.attachments, 1);
  });

  test('what SQLite says about the disk is understood', () {
    MigrationObstacle? reason(int code) =>
        postponementFor(SqliteException(extendedResultCode: code, message: 'x'))
            ?.reason;
    expect(reason(13), MigrationObstacle.storageFull);
    expect(reason(1), isNull);
  });

  test('other work has its turn, and the progress only grows', () async {
    final phone = UpdatedPhone();
    for (var chat = 0; chat < 5; chat++) {
      final transcript = phone.legacy.transcript('webchat:$chat');
      transcript.raw(
        [
          for (var i = 0; i < 400; i++)
            '{"type":"message","id":"$chat-$i","timestamp":1770000000000,'
                '"role":"user","content":"message $i"}\n',
        ].join(),
      );
    }
    var turns = 0;
    var isDone = false;
    Future<void> other() async {
      while (!isDone) {
        turns++;
        await Future<void>.delayed(Duration.zero);
      }
    }

    final others = other();
    final progress = <MigrationProgress>[];
    final report = await phone.migrate(
      onProgress: progress.add,
      clock: const SystemClock(),
    );
    isDone = true;
    await others;
    expect(report!.counts.messages, 2000);
    expect(turns, greaterThan(5));
    final fractions = [for (final it in progress) it.fraction];
    expect(fractions, [...fractions]..sort());
    expect(fractions.last, 1);
    expect(progress.last.step, MigrationStep.finishing);
  });

  test('links are not followed', () async {
    final phone = UpdatedPhone();
    final outside = Directory(p.join(phone.directory.path, 'outside'))
      ..createSync();
    File(p.join(outside.path, 'SKILL.md')).writeAsStringSync('stolen');
    File(p.join(outside.path, 'chat.jsonl')).writeAsStringSync(
      '{"type":"message","role":"user","content":"stolen"}\n',
    );
    final old = phone.legacy
      ..config({
        'agent_profiles': [
          {'id': 'a', 'name': 'A', 'workspace_path': 'agents/a'},
          {'id': 'b', 'name': 'B', 'workspace_path': '../outside'},
          {'id': 'c', 'name': 'C', 'workspace_path': outside.path},
          {'id': 'd', 'name': 'D', 'workspace_path': 'agents/d'},
        ],
      })
      ..write('agents/a/notes.txt', 'mine')
      ..transcript('webchat:default').user('Hi');
    Link(p.join(old.path, 'agents/a/link')).createSync(outside.path);
    Link(p.join(old.path, 'agents/a/SOUL.md'))
        .createSync(p.join(outside.path, 'SKILL.md'));
    Link(p.join(old.path, 'agents/a/skills')).createSync(outside.path);
    Link(p.join(old.path, 'agents/d')).createSync(outside.path);
    Link(p.join(old.path, LegacyHome.sessions, 'x.jsonl'))
        .createSync(p.join(outside.path, 'chat.jsonl'));
    final report = await phone.migrate();
    expect(report!.counts.agents, 4);
    expect(report.counts.chats, 1);
    expect(phone.newFiles, contains('mine'));
    expect(phone.newFiles, isNot(contains('stolen')));
  });

  test('no secret is logged, and nothing anybody wrote', () async {
    final log = <String>[];
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(
      (record) =>
          log.add('${record.message} ${record.error} ${record.stackTrace}'),
    );
    addTearDown(() {
      Logger.root.level = Level.INFO;
      return subscription.cancel();
    });
    final phone = UpdatedPhone();
    writeRealisticHome(phone.legacy);
    phone.legacy
      ..transcript('webchat:default').raw('{"private words": sk-or-v1-key}\n')
      ..write('agents/$chef/cron/jobs.json', '[{"task": private words')
      ..write('auth_profiles.json', 'private words');
    await phone.migrate();
    for (final secret in [...realisticSecrets, 'private words', 'sk-or-v1']) {
      expect(log.join('\n'), isNot(contains(secret)));
    }
    expect(log, isNotEmpty);
  });
}

TypeMatcher<MigrationPostponed> _postponed(MigrationObstacle reason) =>
    isA<MigrationPostponed>().having((error) => error.reason, 'why', reason);

void _copy(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entry in from.listSync()) {
    final target = p.join(to.path, p.basename(entry.path));
    if (entry is Directory) _copy(entry, Directory(target));
    if (entry is File) entry.copySync(target);
  }
}

/// Everything a user would find in the new home.
Future<Object> _contentsOf(UpdatedPhone phone) async {
  final runtime = await phone.open();
  final result = {
    'agents': [
      for (final agent in runtime.agents.all)
        '${agent.id} ${agent.name} ${agent.emoji} ${agent.model} ${agent.hue}',
    ],
    'sessions': [
      for (final session in sessionsOf(runtime))
        [
          session.id,
          session.title,
          session.key,
          '${session.lastActivityAt}',
          ...transcriptOf(runtime, session.id),
        ],
    ],
    'jobs': [
      for (final job in runtime.cron.jobs())
        '${job.id} ${job.state} ${job.nextRunAt} ${job.prompt}',
    ],
    'config': runtime.config.snapshot.hash,
    'secrets': {...phone.host.secrets.values},
  };
  await runtime.close(grace: Duration.zero);
  return result;
}

final class _LockedSecrets implements SecretStore {
  @override
  Future<String?> read(String name) => throw StateError('locked');

  @override
  Future<void> write(String name, String value) => throw StateError(value);

  @override
  Future<void> delete(String name) => throw StateError('locked');
}
