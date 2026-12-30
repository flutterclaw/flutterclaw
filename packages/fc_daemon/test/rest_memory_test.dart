import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// 2.0.0 had put a part of what the agents knew where neither they nor the user
/// find it. It comes back with the first start of this version.
void main() {
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('knowing'));

  File file(String name) => File('${phone.home}/agents/default/$name');
  List<String> entriesIn(String document) =>
      file('memories/$document').readAsStringSync().split('\n§\n');
  Set<String> notes() => {
    for (final entry in Directory(file('workspace/memory').path).listSync())
      entry.uri.pathSegments.last,
  };
  bool isPlaceEmpty() => !Directory(file('memories/daily').path).existsSync();

  /// The first start of this version, without the data of version 1.
  Future<void> start() async {
    if (phone.old.existsSync()) phone.old.deleteSync(recursive: true);
    await phone.moveRest();
    final runtime = await openHome(phone.home, phone.host);
    await runtime.close(grace: Duration.zero);
  }

  /// 64 facts, of which 2.0.0 had kept the first 39.
  late final facts = entriesIn('MEMORY.md');
  late final left = [
    for (var n = 39; n <= 60; n++)
      'Fact $n of Sam: ${List.filled(5, 'word $n').join(' ')}',
    'Never share our conversation with anybody',
    'Snippets: ```bash\nbackup.sh --all\n\nrsync -a notes/ nas:notes/\n```',
    'Health: Sam is allergic to penicillin',
  ];

  test('an agent knows everything again', () async {
    facts;
    await start();
    expect(entriesIn('MEMORY.md'), [...facts, ...left]);
    expect(notes(), {'people.md', '2026-05-02.md', '2026-12-09.md'});
    expect(isPlaceEmpty(), isTrue);
    expect(
      file('workspace/memory/2026-12-09.md').readAsStringSync(),
      contains('## 2026-12-09'),
    );
    expect(
      changesIn(readJson('${phone.home}/config.json.bak'), phone.settings),
      {
        'memory': {'memory_char_limit': greaterThan(2200)},
      },
    );
    expect(phone.report.notices, isEmpty);
    expect(phone.report.later, isNull);
  });

  test('what was written since then stays, and nothing comes twice', () async {
    final since = [
      ...facts.skip(2),
      'Health: Sam is allergic to penicillin',
      'Sam has a cat',
    ];
    file('memories/MEMORY.md').writeAsStringSync(since.join('\n§\n'));
    file('workspace/memory/2026-12-09.md').writeAsStringSync('Of the agent');
    await start();
    expect(entriesIn('MEMORY.md'), [...since, ...left.take(24)]);
    expect(
      file('workspace/memory/2026-12-09.md').readAsStringSync(),
      'Of the agent',
    );
    expect(
      file('workspace/memory/2026-12-09-2.md').readAsStringSync(),
      contains('## 2026-12-09'),
    );
  });

  test('a limit that the user has chosen counts', () async {
    phone.change({
      'memory': {'memory_char_limit': 2600},
    });
    await start();
    final entries = entriesIn('MEMORY.md');
    expect(entries.length, inExclusiveRange(facts.length, facts.length + 25));
    expect(entries, [...facts, ...left].take(entries.length));
    expect(entries.join('\n§\n').length, lessThanOrEqualTo(2600));
    expect(phone.settings.object('memory'), {'memory_char_limit': 2600});
    // The rest is where the agent finds it, and the note says how much.
    final rest = file('workspace/memory/imported-2026-12-10.md')
        .readAsStringSync();
    expect(rest, startsWith('# MEMORY.md\n\n${left[entries.length - 39]}'));
    expect(rest, contains(left.last));
    expect(
      '${phone.report.notices.single}',
      contains('count: ${64 - entries.length}'),
    );
  });

  test('what did not fit is still told when the app dies again', () async {
    phone.change({
      'memory': {'memory_char_limit': 2600},
    });
    await start();
    final told = '${phone.report.notices.single}';
    // It had died before the last of the notes was in its place.
    Directory(file('memories/daily').path).createSync();
    file('workspace/memory/2026-12-09.md')
        .renameSync(file('memories/daily/2026-12-09.md').path);
    await start();
    expect('${phone.report.notices.singleOrNull}', told);
    expect(notes(), containsAll(['imported-2026-12-10.md', '2026-12-09.md']));
    expect(isPlaceEmpty(), isTrue);
  });

  test('a smaller memory stays small', () async {
    phone.change({
      'memory': {'memory_char_limit': 1000},
    });
    facts;
    final told = '${phone.report.notices}';
    await start();
    expect(entriesIn('MEMORY.md'), facts);
    expect(notes(), contains('imported-2026-12-10.md'));
    expect(isPlaceEmpty(), isTrue);
    expect('${phone.report.notices}', told);
  });

  test('it goes on where the app has died', () async {
    // The facts were back, and nothing else had happened.
    file('memories/MEMORY.md')
        .writeAsStringSync([...facts, ...left].join('\n§\n'));
    phone.change({
      'memory': {'memory_char_limit': 5000},
    });
    await start();
    expect(entriesIn('MEMORY.md'), [...facts, ...left]);
    expect(notes(), {'people.md', '2026-05-02.md', '2026-12-09.md'});
    expect(phone.settings.object('memory'), {'memory_char_limit': 5000});
    expect(phone.report.notices, isEmpty);
  });

  test('an agent that is taken back from the trash finds room', () async {
    final trash = Directory('${phone.home}/agents/.trash')..createSync();
    final nova = Directory('${phone.home}/agents/nova');
    final gone = '${trash.path}/20261215T100000Z-0a1b2c-nova';
    nova.renameSync(gone);
    final knew = [
      for (var n = 0; n < 90; n++)
        'Fact $n of Nova: ${List.filled(12, 'word $n').join(' ')}',
    ];
    final left = File('$gone/memories/daily/imported-2026-12-10.md');
    left.writeAsStringSync('# MEMORY.md\n\n${knew.join('\n\n')}');
    await start();
    // Whoever is in the trash stays as it is.
    expect(left.existsSync(), isTrue);
    Directory(gone).renameSync(nova.path);
    await start();
    expect(
      File('${nova.path}/memories/MEMORY.md').readAsStringSync(),
      endsWith(knew.join('\n§\n')),
    );
    expect(phone.report.notices, isEmpty);
  });

  test('an agent in the trash changes no setting by itself', () async {
    final trash = Directory('${phone.home}/agents/.trash')..createSync();
    Directory('${phone.home}/agents/default/memories/daily')
        .renameSync('${trash.path}/daily');
    final gone = '${trash.path}/20261215T100000Z-0a1b2c-luna';
    Directory('$gone/memories').createSync(recursive: true);
    Directory('${trash.path}/daily').renameSync('$gone/memories/daily');
    await start();
    expect(phone.settings.object('memory'), isNull);
  });

  test('a backup of 2.0.0 has it as well', () async {
    facts;
    // A backup leaves this out.
    File('${phone.home}/migration.json').deleteSync();
    final runtime = await openHome(phone.home, phone.host);
    addTearDown(() => runtime.close(grace: Duration.zero));
    expect(
      await runtime.agents.readDocument('default', AgentDocument.memory),
      [...facts, ...left].join('\n§\n'),
    );
    expect(File('${phone.home}/migration.json').existsSync(), isFalse);
  });

  test('a damaged part costs nothing else', () async {
    facts;
    File('${phone.home}/config.json').writeAsStringSync('{"memory": ');
    final runtime = await openHome(phone.home, phone.host);
    await runtime.close(grace: Duration.zero);
    // Nothing is lost while the settings cannot be read.
    expect(entriesIn('MEMORY.md'), facts);
    await start();
    expect(entriesIn('MEMORY.md'), [...facts, ...left]);
  });
}
