import 'dart:convert';
import 'dart:io';

import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/api.dart';

ChatRef ref(String chatId, {String machine = 'm', String agent = 'a'}) =>
    ChatRef(machineId: machine, agentId: agent, chatId: chatId);

ChatSummary chat(
  String id, {
  String? title,
  String? preview,
  int minute = 0,
  bool pinned = false,
  bool archived = false,
  ChatOrigin origin = ChatOrigin.app,
  String machine = 'm',
  String agent = 'a',
}) => ChatSummary(
  ref: ref(id, machine: machine, agent: agent),
  title: title,
  preview: preview,
  origin: origin,
  isPinned: pinned,
  isArchived: archived,
  lastActiveAt: DateTime.utc(2027, 1, 4, 9, minute),
);

void main() {
  late Directory directory;
  late String path;
  late ClientDb db;
  late SqliteMemory memory;
  late ManualClock clock;

  SqliteMemory open() {
    db = ClientDb.open(path);
    return memory = SqliteMemory(
      db,
      files: KeptFiles(p.join(directory.path, 'outbox')),
      clock: clock,
      delay: const Duration(milliseconds: 5),
    );
  }

  setUp(() {
    clock = ManualClock();
    directory = Directory.systemTemp.createTempSync('fc_client_memory');
    path = p.join(directory.path, 'client.db');
    open();
  });
  tearDown(() {
    db.close();
    directory.deleteSync(recursive: true);
  });

  /// As after the end of the app.
  void restart() {
    memory.flush();
    db.close();
    open();
  }

  List<String> ids(ChatFilter filter, {int limit = 100}) => [
    for (final chat in memory.chats('m', filter, limit: limit)) chat.ref.chatId,
  ];

  test('facts are readable at once, after a restart, and until deleted', () {
    memory
      ..setFact('m', 'info', {'version': '1'})
      ..setFact('n', 'info', {'version': '2'});
    expect(memory.fact('m', 'info'), {'version': '1'});
    restart();
    expect(memory.fact('m', 'info'), {'version': '1'});
    memory.setFact('m', 'info', null);
    expect(memory.fact('m', 'info'), isNull);
    restart();
    expect(memory.fact('m', 'info'), isNull);
    expect(memory.fact('n', 'info'), {'version': '2'});
  });

  test('what waits is written by itself in one transaction', () async {
    memory
      ..setFact('m', 'info', {'version': '1'})
      ..savePage(
        ref('c'),
        const RememberedPage(
          rows: [
            {'id': 1},
          ],
        ),
      );
    expect(db.select('SELECT * FROM facts'), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(db.select('SELECT * FROM facts'), hasLength(1));
    expect(db.select('SELECT * FROM pages'), hasLength(1));
  });

  group('chats', () {
    test('come back as they were, but neither running nor waiting', () {
      final full = ChatSummary(
        ref: ref('c'),
        title: 'Title',
        preview: 'Preview',
        origin: ChatOrigin.channel,
        channel: 'telegram',
        lastActiveAt: DateTime.utc(2027, 1, 2, 3, 4, 5, 6, 7),
        isRunning: true,
        needsAnswer: true,
        isPinned: true,
        isUnread: true,
        failedAt: DateTime.utc(2027, 1, 2, 3, 5),
      );
      memory.saveChats('m', [full]);
      restart();
      expect(memory.chats('m', const ChatFilter()), [
        ChatSummary(
          ref: ref('c'),
          title: 'Title',
          preview: 'Preview',
          origin: ChatOrigin.channel,
          channel: 'telegram',
          lastActiveAt: full.lastActiveAt,
          isPinned: true,
          isUnread: true,
          failedAt: full.failedAt,
        ),
      ]);
    });

    test('are ordered, limited and filtered', () {
      memory.saveChats('m', [
        chat('old', minute: 1),
        chat('new', minute: 9),
        chat('pinned', pinned: true),
        chat('archived', archived: true),
        chat('routine', origin: ChatOrigin.routine),
        chat('other', agent: 'b', minute: 5),
      ]);
      memory.saveChats('n', [chat('elsewhere', machine: 'n')]);
      expect(ids(const ChatFilter()), ['pinned', 'new', 'other', 'old']);
      expect(ids(const ChatFilter(), limit: 2), ['pinned', 'new']);
      expect(ids(const ChatFilter(archived: true)), ['archived']);
      expect(ids(const ChatFilter(agentId: 'b')), ['other']);
      expect(ids(const ChatFilter(origins: {ChatOrigin.routine})), ['routine']);
      expect(ids(const ChatFilter(origins: {})), isEmpty);
    });

    test('are found by words, whatever their case and accents', () {
      memory.saveChats('m', [
        chat('a', title: 'Reunión en São Paulo', preview: 'mañana 100%'),
        chat('b', title: 'Reunio\u0301n', preview: 'otra cosa'),
      ]);
      expect(ids(const ChatFilter(query: 'REUNION')), hasLength(2));
      expect(ids(const ChatFilter(query: ' sao  manana ')), ['a']);
      expect(ids(const ChatFilter(query: '100%')), ['a']);
      expect(ids(const ChatFilter(query: '%')), ['a']);
      expect(ids(const ChatFilter(query: "'")), isEmpty);
    });

    test('the oldest are forgotten', () {
      memory.saveChats('m', [
        for (var i = 0; i < 2010; i++)
          ChatSummary(
            ref: ref('$i'),
            lastActiveAt: DateTime.utc(2027).add(Duration(minutes: i)),
          ),
      ]);
      final kept = ids(const ChatFilter(), limit: 9999);
      expect(kept, hasLength(2000));
      expect(kept.last, '10');
    });
  });

  group('pages', () {
    RememberedPage page(int rows, {int size = 10, int from = 0}) =>
        RememberedPage(
          rows: [
            for (var i = from; i < from + rows; i++)
              {'id': i, 'text': 'x' * size},
          ],
          facts: {'title': 'T'},
        );

    test('come back with rows and facts', () {
      final saved = page(3);
      memory.savePage(ref('c'), saved);
      expect(memory.page(ref('c')), same(saved));
      restart();
      final read = memory.page(ref('c'))!;
      expect(read.rows, saved.rows);
      expect(read.facts, saved.facts);
      expect(identical(read.rows[1], read.rows[1]), isTrue);
      expect(memory.page(ref('other')), isNull);
    });

    test('keep the newest 200 rows', () {
      memory.savePage(ref('c'), page(250));
      restart();
      final rows = memory.page(ref('c'))!.rows;
      expect(rows, hasLength(200));
      expect(rows.first['id'], 50);
      expect(rows.last['id'], 249);
    });

    test('keep at most 512 KB', () {
      memory.savePage(ref('c'), page(100, size: 10000));
      restart();
      final rows = memory.page(ref('c'))!.rows;
      expect(rows.length, inInclusiveRange(51, 52));
      expect(rows.last['id'], 99);
      final size = db
          .selectOne('SELECT length(content) FROM pages')!
          .columnAt(0);
      expect(size, lessThanOrEqualTo(512 * 1024));
    });

    test('a newest row that is too large leaves only the facts', () {
      memory.savePage(ref('c'), page(2, size: 600 * 1024));
      restart();
      expect(memory.page(ref('c'))!.rows, isEmpty);
      expect(memory.page(ref('c'))!.facts, {'title': 'T'});
    });

    test('those that were not looked at go first', () {
      for (var i = 0; i < 50; i++) {
        clock.advance(const Duration(seconds: 1));
        memory.savePage(ref('$i'), page(1));
      }
      restart();
      clock.advance(const Duration(seconds: 1));
      memory.page(ref('0'));
      clock.advance(const Duration(seconds: 1));
      memory.savePage(ref('new'), page(1));
      restart();
      expect(memory.page(ref('0')), isNotNull);
      expect(memory.page(ref('1')), isNull);
      expect(memory.page(ref('2')), isNotNull);
      expect(memory.page(ref('new')), isNotNull);
      expect(db.select('SELECT 1 FROM pages'), hasLength(50));
    });

    test('one that is saved again while it is written is not lost', () async {
      final slow = SqliteMemory(
        db,
        files: KeptFiles(directory.path),
        delay: Duration.zero,
      );
      slow.savePage(ref('c'), page(200, size: 2500));
      // Until the encoding pauses for the first time.
      await Future<void>.delayed(Duration.zero);
      slow
        ..savePage(ref('c'), page(1, from: 7))
        ..forgetChat(ref('gone'));
      final watch = Stopwatch()..start();
      Object? id() => memory.page(ref('c'))?.rows.last['id'];
      while (id() != 7 && watch.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(id(), 7);
    });
  });

  group('drafts', () {
    test('are on the disk at once while nobody looks', () {
      memory
        ..isForeground = false
        ..saveDraft(ref('c'), const ChatMessage(text: 'hi'));
      final row = db.selectOne('SELECT text FROM drafts');
      expect(row?.columnAt(0), 'hi');
    });

    LocalFile file(String path) => LocalFile(
      id: 'f',
      name: 'photo.jpg',
      mimeType: 'image/jpeg',
      path: path,
      size: 3,
      width: 4,
      duration: const Duration(seconds: 2),
      read: (path) => File(path).openRead(),
    );

    test('survive with their files, as long as those exist', () async {
      final there = File(p.join(directory.path, 'a.jpg'))
        ..writeAsStringSync('abc');
      final gone = file(p.join(directory.path, 'gone.jpg'));
      memory.saveDraft(
        ref('new:1'),
        ChatMessage(text: 'hi', files: [file(there.path), gone]),
      );
      restart();
      final draft = memory.draft(ref('new:1'))!;
      expect(draft.text, 'hi');
      final read = draft.files.single;
      expect((read.id, read.name, read.width), ('f', 'photo.jpg', 4));
      expect(read.duration, const Duration(seconds: 2));
      expect(await utf8.decodeStream(read.open()), 'abc');
    });

    test('files of the outbox are found after the app moved', () {
      final inside = p.join(directory.path, 'outbox', 'x.jpg');
      memory.saveDraft(ref('c'), ChatMessage(files: [file(inside)]));
      memory.flush();
      final stored = db.selectOne('SELECT files FROM drafts')!.columnAt(0)!;
      expect('$stored', isNot(contains(directory.path)));
    });

    test('an empty one is forgotten', () {
      memory
        ..saveDraft(ref('c'), const ChatMessage(text: 'x'))
        ..saveDraft(ref('c'), const ChatMessage(text: '  '));
      expect(memory.draft(ref('c')), isNull);
      restart();
      expect(memory.draft(ref('c')), isNull);
    });

    test('follow a chat that gets its real id', () {
      memory.saveDraft(ref('new:1'), const ChatMessage(text: 'first'));
      restart();
      memory
        ..saveDraft(ref('new:2'), const ChatMessage(text: 'second'))
        ..adopt(ref('new:1'), ref('one'))
        ..adopt(ref('new:2'), ref('two'));
      expect(memory.draft(ref('one'))!.text, 'first');
      expect(memory.draft(ref('two'))!.text, 'second');
      memory.saveDraft(ref('new:2'), const ChatMessage(text: 'later'));
      expect(memory.draft(ref('two'))!.text, 'later');
      restart();
      expect(memory.draft(ref('one'))!.text, 'first');
      expect(memory.draft(ref('two'))!.text, 'later');
    });
  });

  test('a full disk does not hide what is remembered', () {
    memory.saveChats('m', [chat('c')]);
    restart();
    db.run('PRAGMA max_page_count = 1');
    memory.saveChats('m', [chat('d', preview: 'x' * 200000)]);
    expect(ids(const ChatFilter()), ['c']);
    db.run('PRAGMA max_page_count = 1000000');
    expect(ids(const ChatFilter()), ['c', 'd']);
  });

  test('a chat that left the list keeps its page and its draft', () {
    memory
      ..saveChats('m', [chat('c'), chat('d')])
      ..savePage(ref('c'), const RememberedPage(rows: []))
      ..saveDraft(ref('c'), const ChatMessage(text: 'later'));
    restart();
    memory.forgetRow(ref('c'));
    expect(ids(const ChatFilter()), ['d']);
    restart();
    expect(ids(const ChatFilter()), ['d']);
    expect(memory.page(ref('c')), isNotNull);
    expect(memory.draft(ref('c'))!.text, 'later');
    memory.saveChats('m', [chat('c')]);
    expect(ids(const ChatFilter()).toSet(), {'c', 'd'});
  });

  test('a deleted chat is gone, and can come back', () {
    void save(String text) => memory
      ..saveChats('m', [chat('c', title: text)])
      ..savePage(ref('c'), RememberedPage(rows: const [], facts: {'t': text}))
      ..saveDraft(ref('c'), ChatMessage(text: text));
    save('before');
    restart();
    memory.forgetChat(ref('c'));
    void expectGone() {
      expect(ids(const ChatFilter()), isEmpty);
      expect(memory.page(ref('c')), isNull);
      expect(memory.draft(ref('c')), isNull);
    }

    expectGone();
    restart();
    expectGone();
    memory.forgetChat(ref('c'));
    save('after');
    restart();
    expect(memory.page(ref('c'))!.facts, {'t': 'after'});
    expect(memory.draft(ref('c'))!.text, 'after');
  });

  test('a forgotten machine leaves nothing, whatever is still written', () {
    void save(String machine) => memory
      ..setFact(machine, 'info', {'secret': 'forget-me'})
      ..saveChats(machine, [chat('c', title: 'forget-me', machine: machine)])
      ..savePage(
        ref('c', machine: machine),
        const RememberedPage(rows: [], facts: {'t': 'forget-me'}),
      )
      ..saveDraft(
        ref('c', machine: machine),
        const ChatMessage(text: 'forget-me'),
      );
    save('m');
    memory.flush();
    save('m');
    memory
      ..setFact('n', 'info', {'kept': true})
      ..forgetMachine('m');
    save('m');
    expect(memory.fact('m', 'info'), isNull);
    restart();
    expect(memory.fact('n', 'info'), {'kept': true});
    expect(memory.fact('m', 'info'), isNull);
    for (final file in directory.listSync().whereType<File>()) {
      final text = String.fromCharCodes(file.readAsBytesSync());
      expect(text.contains('forget-me'), isFalse, reason: file.path);
    }
  });

  test('late writes after the end are ignored', () {
    db.close();
    memory
      ..setFact('m', 'info', {})
      ..saveChats('m', [chat('c')])
      ..flush();
    expect(memory.chats('m', const ChatFilter()), isEmpty);
  });

  test('a deleted chat leaves no trace, also if a list is read first', () {
    memory
      ..saveChats('m', [chat('1', title: 'forget-me')])
      ..savePage(
        ref('1'),
        const RememberedPage(
          rows: [
            {'text': 'forget-me'},
          ],
        ),
      )
      ..saveDraft(ref('1'), const ChatMessage(text: 'forget-me'))
      ..flush()
      ..forgetChat(ref('1'));

    expect(ids(const ChatFilter()), isEmpty);
    memory.flush();

    for (final file in directory.listSync().whereType<File>()) {
      final text = String.fromCharCodes(file.readAsBytesSync());
      expect(text.contains('forget-me'), isFalse, reason: file.path);
    }
  });
}
