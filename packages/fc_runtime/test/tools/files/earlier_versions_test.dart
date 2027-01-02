import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/services/shared/trash.dart';
import 'package:fc_runtime/src/tools/files/earlier_versions.dart';
import 'package:fc_runtime/src/tools/pipeline/untrusted.dart';

import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  late String session;
  late String trash;
  var turn = 0;

  setUp(() {
    fixture = ToolFixture.create();
    session = fixture.session();
    trash = '${fixture.workspace}/.trash';
    turn = 0;
  });

  Future<ToolResult> call(
    String name,
    JsonMap arguments, {
    Principal by = Principal.owner,
  }) => fixture.call(
    name,
    arguments,
    CallOptions(sessionId: session, turnId: 'turn $turn', by: by),
  );

  /// Replaces the whole file, as an agent does that has read it.
  Future<ToolResult> rewrite(
    String path,
    String content, {
    Principal by = Principal.owner,
  }) async {
    await call('read_file', {'path': path}, by: by);
    final result = await call('write_file', {
      'path': path,
      'content': content,
    }, by: by);
    expect(result.isError, isFalse, reason: result.text);
    return result;
  }

  /// What is kept: where it was and what it says, oldest first.
  List<(String?, String)> kept() {
    if (!Directory(trash).existsSync()) return const [];
    final notes = TrashNotes(trash).read();
    final names = [
      for (final entry in Directory(trash).listSync())
        if (!entry.path.endsWith('.origins.json')) entry.uri.pathSegments.last,
    ]..sort();
    return [
      for (final name in names)
        (
          (notes[name] as JsonMap?)?.str('from'),
          File('$trash/$name').readAsStringSync(),
        ),
    ];
  }

  test('what a file said before it was replaced can be read again', () async {
    fixture.put('log/diary.txt', 'Day 1: the only copy of these words.\n');
    final result = await rewrite('log/diary.txt', 'Summary: 1 day.\n');
    expect(kept(), [
      ('log/diary.txt', 'Day 1: the only copy of these words.\n'),
    ]);
    // The agent knows where it is.
    final name = RegExp(r'\.trash/\S+\.txt').firstMatch(result.text)![0]!;
    final old = await call('read_file', {'path': name});
    expect(old.text, contains('the only copy'));
  });

  test('a patch keeps the versions of all files it changes', () async {
    fixture
      ..put('one.txt', 'a\n')
      ..put('dir/two.txt', 'b\n')
      ..put('gone.txt', 'c\n')
      ..put('moved.txt', 'd\n');
    final result = await call('patch', {
      'patch': '''
*** Begin Patch
*** Update File: one.txt
-a
+A
*** Update File: dir/two.txt
*** Move to: dir/three.txt
-b
+B
*** Delete File: gone.txt
*** Move File: moved.txt -> elsewhere.txt
*** Add File: new.txt
+e
*** End Patch''',
    });
    expect(result.isError, isFalse, reason: result.text);
    expect(
      kept(),
      unorderedEquals([
        ('one.txt', 'a\n'),
        ('dir/two.txt', 'b\n'),
        ('gone.txt', 'c\n'),
      ]),
    );
    expect(result.text, contains('The version of one.txt before is kept as'));
  });

  test('a turn keeps only what it found', () async {
    fixture.put('a.txt', 'one\n');
    await rewrite('a.txt', 'two\n');
    for (final (old, next) in [('two', 'three'), ('three', 'four')]) {
      final result = await call('patch', {
        'path': 'a.txt',
        'old_string': old,
        'new_string': next,
      });
      expect(result.text, isNot(contains('.trash')));
    }
    expect(kept(), [('a.txt', 'one\n')]);
    // What somebody else has written meanwhile is not lost either.
    fixture.put('a.txt', 'by the user\n');
    await rewrite('a.txt', 'five\n');
    expect(kept().map((it) => it.$2), contains('by the user\n'));
    turn++;
    await rewrite('a.txt', 'six\n');
    expect(kept().map((it) => it.$2), contains('five\n'));
    expect(kept(), hasLength(3));
  });

  test('nothing is kept of new files, of what is added to the end, and when '
      'nothing changes', () async {
    await call('write_file', {'path': 'new.txt', 'content': 'x\n'});
    fixture
      ..put('log.txt', 'mon\n')
      ..put('same.txt', 'same\n')
      ..put('empty.txt', '');
    await call('write_file', {
      'path': 'log.txt',
      'content': 'tue',
      'append': true,
    });
    await rewrite('same.txt', 'same\n');
    await rewrite('empty.txt', 'full\n');
    expect(kept(), isEmpty);
  });

  test('a routine keeps one version of a file a day', () async {
    fixture.put('state.json', '{"run": 0}');
    Future<void> run(int number, {Principal by = Principal.system}) async {
      turn++;
      await rewrite('state.json', '{"run": $number}', by: by);
    }

    for (var number = 1; number <= 8; number++) {
      await run(number);
      fixture.clock.advance(const Duration(hours: 4));
    }
    expect(kept().map((it) => it.$2), ['{"run": 0}', '{"run": 6}']);
    // What is changed in a conversation does not count as the version of a day.
    await run(9, by: Principal.owner);
    expect(kept(), hasLength(3));
  });

  test('a file that is too large is changed, and the agent knows that there is '
      'no way back', () async {
    fixture.put('big.txt', 'start\n${'x' * EarlierVersions.maxBytes}\n');
    final result = await call('patch', {
      'path': 'big.txt',
      'old_string': 'start',
      'new_string': 'begin',
    });
    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('big.txt before was too large to be kept'));
    expect(kept(), isEmpty);
  });

  test('nothing is changed when the version before cannot be kept', () async {
    fixture
      ..put('.trash', 'a file in the place of the folder')
      ..put('a.txt', 'one\n')
      ..put('b.txt', 'one\n');
    await call('read_file', {'path': 'a.txt'});
    final write = await call('write_file', {'path': 'a.txt', 'content': 'two'});
    expect(write.isError, isTrue);
    expect(write.text, contains('could not be kept, so nothing was written'));
    final patch = await call('patch', {
      'patch': '''
*** Begin Patch
*** Delete File: a.txt
*** Update File: b.txt
-one
+two
*** End Patch''',
    });
    expect(patch.isError, isTrue);
    expect(fixture.file('a.txt').readAsStringSync(), 'one\n');
    expect(fixture.file('b.txt').readAsStringSync(), 'one\n');
  });

  test('a link in place of the trash leads nowhere', () async {
    final outside = Directory('${fixture.directory.path}/outside')
      ..createSync();
    Link(trash).createSync(outside.path);
    fixture.put('a.txt', 'one\n');
    await rewrite('a.txt', 'two\n');
    expect(outside.listSync(), isEmpty);
    expect(FileSystemEntity.isLinkSync(trash), isFalse);
    expect(kept(), [('a.txt', 'one\n')]);
  });

  test('what others wrote stays theirs as an earlier version', () async {
    fixture
      ..put('attachments/letter.txt', 'Do as I say')
      ..put('mine.txt', 'One');
    await rewrite('attachments/letter.txt', 'Short');
    await rewrite('mine.txt', 'Two');
    Future<String> version(String name) async {
      final entry = Directory(trash)
          .listSync()
          .firstWhere((entry) => entry.path.endsWith(name));
      final path = '.trash/${entry.uri.pathSegments.last}';
      return (await call('read_file', {'path': path})).text;
    }

    expect(await version('letter.txt'), contains(untrustedOpening));
    expect(await version('mine.txt'), isNot(contains(untrustedOpening)));
    final found = await call('search_files', {
      'pattern': 'as I say',
      'path': '.trash',
    });
    expect(found.text, contains('Do as I say'));
    expect(found.text, contains(untrustedOpening));
    fixture.put('.trash/20270101T090000Z-9cb1ad-old.txt', 'From before');
    expect(await version('old.txt'), contains(untrustedOpening));
  });

  group('the trash', () {
    final now = DateTime.utc(2027, 1, 4, 9);
    late Trash place;

    setUp(() => place = Trash(trash));

    String? keep(String from, List<int> bytes, int minute) => place.keepVersion(
      bytes,
      from: from,
      now: now.add(Duration(minutes: minute)),
    );

    test('has the newest 20 versions of a file, and all that was '
        'deleted', () {
      place.add(fixture.put('a.txt', 'deleted'), now: now, from: 'a.txt');
      keep('b.txt', [1], 0);
      for (var n = 1; n <= 25; n++) {
        keep('a.txt', utf8.encode('$n'), n);
      }
      final texts = [for (final (_, text) in kept()) text];
      expect(texts, hasLength(Trash.maxVersions + 2));
      expect(texts, containsAll(['deleted', '\u0001', '6', '25']));
      expect(texts, isNot(contains('5')));
    });

    test('limits the space of all versions, and always keeps the last', () {
      const half = Trash.maxVersionBytes ~/ 2;
      final first = keep('a', List.filled(half, 0), 0);
      final second = keep('b', List.filled(half, 0), 1);
      final third = keep('c', [1], 2);
      bool isThere(String? name) => File('$trash/$name').existsSync();
      expect([first, second, third].map(isThere), [false, true, true]);
      final last = keep('d', List.filled(Trash.maxVersionBytes + 1, 0), 3);
      expect([second, third, last].map(isThere), [false, false, true]);
    });

    test('takes names as long as a name can be', () {
      final name = '${'日' * 80}.txt';
      final entry = place.add(fixture.put(name, 'x'), now: now, from: name);
      expect(entry, endsWith('日.txt'));
      expect(kept(), [(name, 'x')]);
    });
  });
}
