import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture.dart';

void main() {
  late Fixture f;
  late String root;
  setUp(() {
    f = Fixture.create();
    root = f.agents.defaultAgent.workspace;
  });

  Future<List<String>> names([String path = '']) async => [
    for (final entry in await f.files.list('default', path)) entry.path,
  ];

  test('writes, reads, lists', () async {
    await f.files.write('default', 'notes/a.txt', utf8.encode('hello'));
    await f.files.write('default', 'B.txt', utf8.encode('b'));
    await f.files.createDirectory('default', 'zoo');
    expect(await names(), ['notes', 'zoo', 'B.txt']);
    expect(await names('notes'), ['notes/a.txt']);
    final entry = (await f.files.list('default', 'notes')).single;
    expect(entry.bytes, 5);
    expect(entry.isDirectory, isFalse);
    expect(utf8.decode(await f.files.read('default', 'notes/a.txt')), 'hello');
    expect(
      utf8.decode(await f.files.read('default', 'notes/a.txt', maxBytes: 2)),
      'he',
    );
  });

  test(
    'a file is replaced only while it says what it is expected to',
    () async {
      Future<void> write(String text, {required String base}) => f.files.write(
        'default',
        'plan.md',
        utf8.encode(text),
        base: utf8.encode(base),
      );
      String says() => File('$root/plan.md').readAsStringSync();
      await write('one', base: '');
      await write('two', base: 'one');
      for (final old in ['one', 'tw', 'two ', '']) {
        await expectLater(
          write('mine', base: old),
          refusedWith(RefusalReason.revisionConflict),
          reason: old,
        );
      }
      expect(says(), 'two');
      File('$root/plan.md').deleteSync();
      await expectLater(
        write('mine', base: 'two'),
        refusedWith(RefusalReason.revisionConflict),
      );
      expect(File('$root/plan.md').existsSync(), isFalse);
      await write('mine', base: '');
      expect(says(), 'mine');
    },
  );

  test('nothing leaves the workspace', () async {
    File('${f.home}/config.json').writeAsStringSync('{}');
    Link('$root/link').createSync(f.home);
    for (final path in [
      '../agent.json',
      '${f.home}/config.json',
      'link/config.json',
      'a/../../agent.json',
    ]) {
      expect(
        () => f.files.read('default', path),
        throwsA(isA<RuntimeRefusal>()),
        reason: path,
      );
      expect(
        () => f.files.write('default', path, [1]),
        throwsA(isA<RuntimeRefusal>()),
        reason: path,
      );
      expect(
        () => f.files.delete('default', path),
        throwsA(isA<RuntimeRefusal>()),
        reason: path,
      );
    }
    expect(File('${f.home}/config.json').readAsStringSync(), '{}');
    expect(await names(), isEmpty, reason: 'links are not shown');
  });

  test('deleting a link leaves alone what is behind it', () async {
    final outside = Directory('${f.home}/outside')..createSync();
    File('${outside.path}/x').writeAsStringSync('x');
    Link('$root/link').createSync(outside.path);
    await f.files.delete('default', 'link');
    expect(File('${outside.path}/x').existsSync(), isTrue);
    expect(
      FileSystemEntity.typeSync('$root/link', followLinks: false),
      FileSystemEntityType.notFound,
    );
  });

  test(
    'a file takes the place of another one only when that is wanted',
    () async {
      await f.files.write('default', 'old.txt', utf8.encode('old'));
      await f.files.write('default', 'dir/new.txt', utf8.encode('new'));
      await expectLater(
        f.files.move('default', 'old.txt', 'dir/new.txt'),
        refusedWith(RefusalReason.invalidParams),
      );
      await f.files.move('default', 'old.txt', 'dir/new.txt', replace: true);
      expect(utf8.decode(await f.files.read('default', 'dir/new.txt')), 'old');
      final trash = Directory('$root/.trash');
      final replaced = trash.listSync().singleWhere(
        (entry) => entry.path.endsWith('-new.txt'),
      );
      expect(File(replaced.path).readAsStringSync(), 'new');
      expect(TrashNotes(trash.path).read()[p.basename(replaced.path)], {
        'from': 'dir/new.txt',
        'version': true,
      });
      await expectLater(
        f.files.move('default', 'dir/new.txt', 'dir', replace: true),
        refusedWith(RefusalReason.invalidParams),
      );
    },
  );

  test('deleted files stay in the trash for 30 days', () async {
    await f.files.write('default', 'a.txt', utf8.encode('one'));
    await f.files.delete('default', 'a.txt');
    await f.files.write('default', 'a.txt', utf8.encode('two'));
    await f.files.delete('default', 'a.txt');
    expect(await names(), isEmpty);
    int trashed() =>
        Directory('$root/.trash')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => !file.path.endsWith('.origins.json'))
            .length;
    expect(trashed(), 2);
    f.clock.advance(const Duration(days: 31));
    f.files.purgeTrash();
    expect(trashed(), 0);
    expect(Directory('$root/.trash').listSync(), isEmpty);
  });

  test('a trash that is a link leads nothing away', () async {
    final outside = Directory('${f.home}/outside')..createSync();
    final old = File('${outside.path}/20200101T000000Z-aaaaaa-precious')
      ..writeAsStringSync('keep');
    final workspace = f.agents.defaultAgent.workspace;
    // A command in the sandbox can make links in its workspace.
    Link('$workspace/.trash').createSync(outside.path);
    f.files.purgeTrash();
    expect(old.existsSync(), isTrue);
    await f.files.write('default', 'a.txt', [1]);
    await f.files.delete('default', 'a.txt');
    expect(outside.listSync(), hasLength(1));
    expect(
      Directory('$workspace/.trash').listSync().map((entry) => entry.path),
      unorderedEquals([endsWith('-a.txt'), endsWith('.origins.json')]),
    );
  });

  test('moves without overwriting', () async {
    await f.files.write('default', 'a.txt', utf8.encode('a'));
    await f.files.write('default', 'b.txt', utf8.encode('b'));
    expect(
      () => f.files.move('default', 'a.txt', 'b.txt'),
      refusedWith(RefusalReason.invalidParams),
    );
    await f.files.move('default', 'a.txt', 'new/c.txt');
    expect(await names('new'), ['new/c.txt']);
    expect(
      () => f.files.move('default', 'new', 'new/inside'),
      refusedWith(RefusalReason.invalidParams),
    );
    expect(
      () => f.files.move('default', 'gone', 'x'),
      refusedWith(RefusalReason.notFound),
    );
  });

  test('the workspace itself stays', () {
    for (final path in ['', '.', '/', '..', 'x/..']) {
      expect(
        () => f.files.delete('default', path),
        throwsA(isA<RuntimeRefusal>()),
        reason: path,
      );
    }
    expect(Directory(root).existsSync(), isTrue);
  });

  test('key-value storage is separate from the rest of the store', () {
    f.kernel.store.meta.write('secret', 'x');
    f.kernel.storage
      ..write('ui.theme', 'dark')
      ..write('ui.font', 'big')
      ..write('other', '1')
      ..write('other', null);
    expect(f.kernel.storage.read('ui.theme'), 'dark');
    expect(f.kernel.storage.read('secret'), isNull);
    expect(f.kernel.storage.readAll('ui.'), {
      'ui.theme': 'dark',
      'ui.font': 'big',
    });
    expect(f.kernel.storage.readAll(''), hasLength(2));
  });

  test('usage starts empty', () {
    expect(f.kernel.usage.daily(since: DateTime.utc(2026)), isEmpty);
    expect(LlmUsage.zero.total, 0);
  });
}
