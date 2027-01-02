import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/schema.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/src/store/stored_replay.dart';
import 'package:fc_runtime/testing.dart' show damagePageOf;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final DateTime _t0 = DateTime.utc(2027, 1, 4, 9);

DateTime _at(int seconds) => _t0.add(Duration(seconds: seconds));

void main() {
  late StateStore store;
  setUp(() => store = StateStore.memory());
  tearDown(() => store.close());

  test('what is erased is not in the file or in a copy of it', () async {
    final home = Directory.systemTemp.createTempSync('fc_erase_');
    addTearDown(() => home.deleteSync(recursive: true));
    final file = StateStore.open(home.path);
    // Long enough for pages of its own.
    String record(String key) => '{"url":"$key","tools":"${'x' * 9000}"}';
    file.meta.write('list', record('secret-0001'));
    file.erasing(() => file.meta.write('list', record('stars')));
    final copy = '${home.path}/copy.db';
    await file.copyTo(copy).drain<void>();
    file.close();
    for (final path in ['${home.path}/state.db', copy]) {
      final text = latin1.decode(File(path).readAsBytesSync());
      expect(text, contains('stars'));
      expect(text, isNot(contains('secret-0001')));
    }
  });

  test('a damaged database is copied with its damage', () async {
    final home = Directory.systemTemp.createTempSync('fc_damage_');
    addTearDown(() => home.deleteSync(recursive: true));
    StateStore.open(home.path).close();
    // Where the copy says that it is one.
    damagePageOf('state_meta', '${home.path}/state.db');
    final file = StateStore.open(home.path);
    final copy = '${home.path}/copy.db';
    await file.copyTo(copy).drain<void>();
    file.close();
    expect(isSoundDatabase(copy), isFalse);

    final aside = replaceDamagedCopy(copy);
    expect(isSoundDatabase(aside), isFalse);
    expect(isSoundDatabase(copy), isTrue);
  });

  SessionRecord newSession(
    String id, {
    String? requestId,
    String source = SessionSource.app,
    String? key,
    String? title,
    String? parentId,
    int at = 0,
    bool isHidden = false,
  }) => store.sessions
      .create(
        NewSession(
          requestId: requestId ?? id,
          source: source,
          key: key,
          title: title,
          parentId: parentId,
          isHidden: isHidden,
        ),
        id: id,
        agentId: 'default',
        workspace: '/data/agents/default/workspace',
        principalId: 'owner',
        now: _at(at),
      )
      .session;

  int say(String session, String role, String text, {int at = 0}) => store
      .messages
      .append(session, MessageDraft(role: role, text: text, at: _at(at)));

  Admission admit(
    String session,
    String submission, {
    String text = 'hi',
    Principal by = Principal.owner,
    int priority = 0,
  }) => store.admissions.admit(
    PromptSubmission(sessionId: session, submissionId: submission, text: text),
    id: 'adm-$session-${by.id}-$submission',
    agentId: 'default',
    by: by,
    epoch: 1,
    now: _t0,
    priority: priority,
  );

  Matcher refuses(RefusalReason reason) =>
      throwsA(isA<RuntimeRefusal>().having((e) => e.reason, 'reason', reason));

  test('a transaction that SQLite gave up stores nothing more', () {
    // This is what it does by itself when the phone is full.
    store.execute(
      'CREATE TRIGGER full BEFORE INSERT ON sessions '
      "BEGIN SELECT RAISE(ROLLBACK, 'full'); END",
    );
    expect(
      () => store.transaction(() {
        store.meta.write('first', '1');
        try {
          newSession('a');
        } on Exception {
          // The caller believes it can go on.
        }
        store.meta.write('second', '2');
      }),
      throwsA(anything),
    );
    expect(store.meta.read('first'), isNull);
    expect(store.meta.read('second'), isNull);
    store
      ..execute('DROP TRIGGER full')
      ..transaction(() => newSession('a'));
    expect(store.sessions.find('a'), isNotNull);
  });

  group('sessions', () {
    test('a repeated request returns the first session', () {
      newSession('a', requestId: 'r1', title: 'Trip');
      final again = store.sessions.create(
        const NewSession(requestId: 'r1', title: 'Trip'),
        id: 'b',
        agentId: 'default',
        workspace: '/data/agents/default/workspace',
        principalId: 'owner',
        now: _at(9),
      );
      expect(again.wasCreated, isFalse);
      expect(again.session.id, 'a');
      expect(
        () => newSession('c', requestId: 'r1', title: 'Another'),
        refuses(RefusalReason.admissionConflict),
      );
    });

    test('directories in the data directory survive a move of the app', () {
      final session = newSession('a');
      expect(session.workspace, '/data/agents/default/workspace');
      final raw = store.sessions.update('a', {'title': 'x'});
      expect(raw.revision, session.revision + 1);
    });

    test('pages by cursor without gaps when activity changes order', () {
      for (var i = 0; i < 5; i++) {
        newSession('s$i', at: i);
      }
      final first = store.search.sessions(const SessionQuery(limit: 2));
      expect([for (final s in first.sessions) s.id], ['s4', 's3']);
      expect(first.total, 5);
      // A chat that was already listed moves to the top meanwhile.
      say('s3', 'user', 'hello', at: 100);
      final second = store.search.sessions(
        SessionQuery(limit: 2, cursor: first.nextCursor),
      );
      expect([for (final s in second.sessions) s.id], ['s2', 's1']);
      final third = store.search.sessions(
        SessionQuery(limit: 2, cursor: second.nextCursor),
      );
      expect([for (final s in third.sessions) s.id], ['s0']);
      expect(third.nextCursor, isNull);
      expect(
        () => store.search.sessions(const SessionQuery(cursor: 'garbage')),
        refuses(RefusalReason.invalidParams),
      );
    });

    test('filters by source, archive, hidden and children', () {
      newSession('app');
      newSession('cron', source: SessionSource.cron);
      newSession('hidden', isHidden: true);
      newSession('child', source: SessionSource.subagent, parentId: 'app');
      store.sessions.update('cron', {'archived': 1});
      List<String> ids(SessionQuery query) =>
          [for (final s in store.search.sessions(query).sessions) s.id]..sort();
      expect(ids(const SessionQuery()), ['app']);
      expect(ids(const SessionQuery(archived: null)), ['app', 'cron']);
      expect(ids(const SessionQuery(archived: true)), ['cron']);
      expect(ids(const SessionQuery(includeHidden: true)), ['app', 'hidden']);
      expect(ids(const SessionQuery(includeChildren: true)), ['app', 'child']);
      expect(
        ids(const SessionQuery(archived: null, excludeSources: {'cron'})),
        ['app'],
      );
      expect(ids(const SessionQuery(archived: null, sources: {'cron'})), [
        'cron',
      ]);
    });

    test('a reset gives the key to a new session and links the old one', () {
      newSession('old', key: 'agent:default:telegram:direct:1', title: 'Chat');
      say('old', 'user', 'hello');
      final fresh = store.sessions.reset('old', newId: 'new', now: _at(5));
      expect(fresh.key, 'agent:default:telegram:direct:1');
      expect(fresh.messageCount, 0);
      expect(fresh.generation, 0);
      expect(
        store.sessions.findByKey('agent:default:telegram:direct:1')!.id,
        'new',
      );
      expect(store.sessions.resolve('old'), 'new');
      expect(store.sessions.find('old')!.endReason, 'reset');
      expect(
        [
          for (final s in store.search.sessions(const SessionQuery()).sessions)
            s.id,
        ],
        ['new'],
      );
      store.sessions.reset('new', newId: 'newer', now: _at(6));
      expect(store.sessions.earlierIds('newer'), ['new', 'old']);
      expect(store.sessions.earlierIds('old'), isEmpty);
    });

    test('deleting takes subagent sessions along, but not branches', () {
      newSession('a');
      newSession('sub', source: SessionSource.subagent, parentId: 'a');
      store.sessions.fork('a', newId: 'branch', now: _at(1));
      say('a', 'user', 'forget me');
      say('sub', 'user', 'forget me');
      expect(store.sessions.delete('a'), ['a', 'sub']);
      expect(store.sessions.find('branch')!.parentId, isNull);
      expect(store.search.messages('forget'), isEmpty);
    });

    test('a branch of a subagent is a chat of its own', () {
      newSession('a');
      newSession('sub', source: SessionSource.subagent, parentId: 'a');
      store.sessions.fork('sub', newId: 'branch', now: _at(1));
      expect(store.sessions.require('branch').source, SessionSource.app);
      expect(
        store.search.sessions(const SessionQuery()).sessions.map((s) => s.id),
        ['branch', 'a'],
      );
      expect(store.sessions.delete('a'), ['a', 'sub']);
      expect(store.sessions.find('branch'), isNotNull);
    });

    test('frozen prompts are kept as long as a session uses them', () {
      newSession('a');
      void freeze(String text) => store.sessions.freeze(
        'a',
        system: SystemPrompt(stable: text),
        toolNames: const [],
        hash: text,
      );
      freeze('old');
      freeze('new');
      store.prune(_at(1));
      expect(store.sessions.prunePrompts(), 0, reason: 'done by prune');
      expect(store.sessions.frame('a').system!.stable, 'new');
      store.sessions.delete('a');
      expect(store.sessions.prunePrompts(), 1);
    });

    test('a request id cannot be used for other rights', () {
      SessionRecord create(List<String> toolsets) => store.sessions
          .create(
            NewSession(requestId: 'r', toolsets: toolsets),
            id: 'x${toolsets.length}',
            agentId: 'default',
            workspace: '/w',
            principalId: 'owner',
            now: _t0,
          )
          .session;
      create(const ['web']);
      expect(create(const ['web']).id, 'x1');
      expect(
        () => create(const ['web', 'files']),
        refuses(RefusalReason.admissionConflict),
      );
    });

    test('keeps the frozen prompt until it is unfrozen', () {
      newSession('a');
      expect(store.sessions.frame('a').system, isNull);
      store.sessions.freeze(
        'a',
        system: const SystemPrompt(stable: 'You are', context: 'today'),
        toolNames: ['read_file', 'patch'],
        hash: 'h',
      );
      final frame = store.sessions.frame('a');
      expect(frame.system!.full, 'You are\n\ntoday');
      expect(frame.toolNames, ['read_file', 'patch']);
      store.sessions.unfreeze('a');
      expect(store.sessions.frame('a').system, isNull);
    });
  });

  group('messages', () {
    test('keep counters, preview and unread state of the session', () {
      newSession('a');
      say('a', 'user', 'What is\n  the   plan?', at: 1);
      expect(store.sessions.find('a')!.isUnread, isFalse);
      say('a', 'assistant', 'We go north.', at: 2);
      store.messages.append(
        'a',
        MessageDraft(
          role: 'user',
          text: 'machinery',
          displayKind: 'hidden',
          at: _at(3),
        ),
      );
      final session = store.sessions.find('a')!;
      expect(session.messageCount, 2);
      expect(session.preview, 'We go north.');
      expect(session.isUnread, isTrue);
      store.sessions.update('a', {
        'last_read_at': _at(4).epochSeconds,
      }, bump: false);
      expect(store.sessions.find('a')!.isUnread, isFalse);
    });

    test('a preview is never cut inside an emoji', () {
      newSession('a');
      say('a', 'user', '👩🏽‍🚀' * 100);
      final preview = store.sessions.find('a')!.preview;
      expect(preview.runes.length, 160);
      expect(preview.runes.every((r) => r < 0xD800 || r > 0xDFFF), isTrue);
    });

    test('round-trips calls, media, reasoning state and model text', () {
      newSession('a');
      const media = MediaPart(
        mimeType: 'image/jpeg',
        name: 'cat.jpg',
        blob: BlobRef(path: '/data/media/ab/abcd', sha256: 'abcd', bytes: 7),
      );
      store.messages.append(
        'a',
        MessageDraft(
          role: 'assistant',
          text: 'Looking',
          apiText: 'Looking.',
          at: _t0,
          media: const [media],
          toolCalls: const [
            ToolCallPart(id: 'c1', name: 'camera', argumentsJson: '{"a": 1 }'),
          ],
          reasoning: 'hm',
          replay: StoredReplay.of(
            const LlmMessage(
              LlmRole.assistant,
              [
                TextPart('Look'),
                ToolCallPart(
                  id: 'c1',
                  name: 'camera',
                  argumentsJson: '{"a": 1 }',
                ),
                TextPart('ing.'),
              ],
              replay: ReplayState(
                format: 'anthropic_messages',
                host: 'api.anthropic.com',
                model: 'm',
                items: [
                  {'type': 'thinking', 'signature': 's'},
                ],
              ),
            ),
            text: 'Looking.',
            calls: const [
              ToolCallPart(
                id: 'c1',
                name: 'camera',
                argumentsJson: '{"a": 1 }',
              ),
            ],
          ),
          usage: const LlmUsage(input: 3, output: 4, calls: 1),
          turnId: 't1',
        ),
      );
      final row = store.messages.history('a').single;
      expect(row.message.media.single.blob.path, '/data/media/ab/abcd');
      expect(row.message.toolCalls.single.argumentsJson, '{"a": 1 }');
      expect(row.message.usage!.output, 4);
      expect(row.replay!.state.items.single['signature'], 's');
      expect(
        row.replay!.piecesOf(row.modelText, row.message.toolCalls),
        hasLength(3),
      );
      expect(row.replay!.piecesOf('Looking', row.message.toolCalls), isNull);
      expect(row.replay!.piecesOf(row.modelText, const []), isNull);
      expect(row.modelText, 'Looking.');
      expect(row.turnId, 't1');
    });

    test('pages backwards and forwards in chronological order', () {
      newSession('a');
      final ids = [for (var i = 0; i < 7; i++) say('a', 'user', 'm$i', at: i)];
      final last = store.messages.page('a', const MessageQuery(limit: 3));
      expect([for (final m in last.messages) m.text], ['m4', 'm5', 'm6']);
      expect(last.hasMore, isTrue);
      expect(last.total, 7);
      final before = store.messages.page(
        'a',
        MessageQuery(limit: 10, beforeId: ids[4]),
      );
      expect(
        [for (final m in before.messages) m.text],
        ['m0', 'm1', 'm2', 'm3'],
      );
      expect(before.hasMore, isFalse);
      final after = store.messages.page(
        'a',
        MessageQuery(limit: 1, afterId: ids[4]),
      );
      expect(after.messages.single.text, 'm5');
      expect(after.hasMore, isTrue);
    });

    test('what the model sees is read again only after a change', () {
      newSession('a');
      newSession('b');
      final first = say('a', 'user', 'm0');
      say('b', 'user', 'other');
      List<String> seen(String id) => [
        for (final row in store.messages.history(id)) row.message.text,
      ];

      final rows = store.messages.history('a');
      expect(store.messages.history('a'), same(rows));
      expect(seen('b'), ['other']);
      expect(seen('a'), ['m0']);
      say('a', 'assistant', 'm1', at: 1);
      expect(seen('a'), ['m0', 'm1']);
      expect(rows, hasLength(1));

      // What was read inside of a transaction is not true after it failed.
      expect(
        () => store.transaction(() {
          say('a', 'user', 'm2', at: 2);
          expect(seen('a'), ['m0', 'm1', 'm2']);
          throw StateError('full');
        }),
        throwsStateError,
      );
      expect(seen('a'), ['m0', 'm1']);
      store.messages.rewind('a', first);
      expect(seen('a'), isEmpty);
    });

    test('a summary takes the place of what it replaces', () {
      newSession('a');
      final ids = [for (var i = 0; i < 6; i++) say('a', 'user', 'm$i', at: i)];
      final summary = store.messages.compact(
        'a',
        firstKeptId: ids[4],
        summary: MessageDraft(
          role: 'user',
          text: 'summary',
          displayKind: 'compaction',
          at: _at(9),
        ),
      );
      expect(
        [for (final r in store.messages.history('a')) r.message.text],
        ['summary', 'm4', 'm5'],
      );
      // The reader still sees everything, with the summary in between.
      final page = store.messages.page('a', const MessageQuery());
      expect(
        [for (final m in page.messages) m.text],
        ['m0', 'm1', 'm2', 'm3', 'summary', 'm4', 'm5'],
      );
      // A second compaction keeps the order.
      store.messages.compact(
        'a',
        firstKeptId: ids[5],
        summary: MessageDraft(
          role: 'user',
          text: 'summary 2',
          displayKind: 'compaction',
          at: _at(10),
        ),
      );
      expect(
        [for (final r in store.messages.history('a')) r.message.text],
        ['summary 2', 'm5'],
      );
      expect(summary, greaterThan(ids.last));
    });

    test('rewinding past a summary brings the originals back', () {
      newSession('a');
      final ids = [for (var i = 0; i < 6; i++) say('a', 'user', 'm$i', at: i)];
      store.messages.compact(
        'a',
        firstKeptId: ids[4],
        summary: MessageDraft(
          role: 'user',
          text: 'summary',
          displayKind: 'compaction',
          at: _at(9),
        ),
      );
      store.messages.rewind('a', ids[2]);
      expect(
        [for (final r in store.messages.history('a')) r.message.text],
        ['m0', 'm1'],
      );
      expect(store.sessions.find('a')!.messageCount, 2);
      expect(store.sessions.find('a')!.preview, 'm1');
      expect(store.search.messages('m4'), isEmpty);
    });

    test('a branch copies up to a message and nothing after it', () {
      newSession('a');
      final ids = [for (var i = 0; i < 4; i++) say('a', 'user', 'm$i', at: i)];
      store.sessions.fork('a', newId: 'b', now: _at(9), title: 'Branch');
      expect(store.messages.copy('a', 'b', throughId: ids[1]), 2);
      say('b', 'user', 'other', at: 10);
      expect(
        [for (final r in store.messages.history('b')) r.message.text],
        ['m0', 'm1', 'other'],
      );
      expect(store.messages.history('a'), hasLength(4));
      expect(store.sessions.find('b')!.rootId, 'a');
    });
  });

  group('search', () {
    test('ignores accents and case, and completes the last word', () {
      newSession('a', title: 'Vacaciones');
      say('a', 'user', 'Reservé el camión a Mendoza');
      String only(String q) => store.search.messages(q).single.snippet;
      expect(only('CAMION'), 'Reservé el >>>camión<<< a Mendoza');
      expect(only('mendo'), contains('>>>Mendoza<<<'));
      expect(only('reserve mendoza'), contains('>>>Reservé<<<'));
      expect(store.search.messages('camion bariloche'), isEmpty);
      expect(store.search.titles('vacac').single.id, 'a');
      expect(store.search.sessions(const SessionQuery(text: 'vacac')).total, 1);
    });

    test('finds text written without spaces', () {
      newSession('zh');
      say('zh', 'user', '明天下午三点提醒我开会');
      expect(
        store.search.messages('提醒我').single.snippet,
        contains('>>>提醒我<<<'),
      );
    });

    test('never fails on what people type', () {
      newSession('a');
      say('a', 'user', 'C++ and "quotes" AND (parentheses) * 100%');
      for (final query in ['"', '*', 'AND', '(', 'c++', '100%', "'; --", ' ']) {
        expect(() => store.search.messages(query), returnsNormally);
        expect(
          () => store.search.sessions(SessionQuery(text: query)),
          returnsNormally,
        );
      }
      expect(store.search.messages('c++'), hasLength(1));
    });

    test('hides machinery and gives one hit per session', () {
      newSession('a');
      say('a', 'user', 'needle one', at: 1);
      say('a', 'user', 'needle two', at: 2);
      store.messages.append(
        'a',
        MessageDraft(
          role: 'user',
          text: 'secret needle',
          displayKind: 'hidden',
          at: _at(3),
        ),
      );
      expect(store.search.messages('needle'), hasLength(1));
      expect(store.search.messages('needle', sessionId: 'a'), hasLength(2));
      expect(store.search.messages('secret'), isEmpty);
    });

    test('follows edits', () {
      newSession('a');
      final id = say('a', 'assistant', 'the first draft');
      store.messages.reveal(id, text: 'the final version', apiText: 'final');
      expect(store.search.messages('draft'), isEmpty);
      expect(store.search.messages('final'), hasLength(1));
    });
  });

  group('admissions', () {
    test('recognise a retry and refuse a reused id', () {
      newSession('a');
      final first = admit('a', 'p1');
      expect(first.wasDuplicate, isFalse);
      final retry = admit('a', 'p1');
      expect(retry.id, first.id);
      expect(retry.wasDuplicate, isTrue);
      expect(
        () => admit('a', 'p1', text: 'something else'),
        refuses(RefusalReason.admissionConflict),
      );
      const other = Principal(id: 'desktop', surface: Surface.client);
      expect(admit('a', 'p1', by: other).id, isNot(first.id));
    });

    test('run one at a time, in order, with a generation each', () {
      newSession('a');
      admit('a', 'p1');
      admit('a', 'p2');
      final first = store.admissions.claimNext(
        'a',
        epoch: 1,
        turnId: 't1',
        now: _at(1),
      )!;
      expect(first.prompt.submissionId, 'p1');
      expect(first.admission.generation, 1);
      expect(first.isResume, isFalse);
      expect(store.sessions.find('a')!.isRunning, isTrue);
      expect(store.admissions.runnableSessions(), isEmpty);
      expect(
        store.admissions.claimNext('a', epoch: 1, turnId: 't2', now: _at(2)),
        isNull,
      );
      final before = store.sessions.find('a')!.revision;
      store.admissions.settle(
        first.admission.id,
        AdmissionOutcome.completed,
        now: _at(3),
      );
      final session = store.sessions.find('a')!;
      expect(session.isRunning, isFalse);
      expect(session.revision, before + 1);
      expect(store.admissions.runnableSessions(), ['a']);
      final second = store.admissions.claimNext(
        'a',
        epoch: 1,
        turnId: 't2',
        now: _at(4),
      )!;
      expect(second.prompt.submissionId, 'p2');
      expect(second.admission.generation, 2);
    });

    test('a held queue starts nothing, and an urgent prompt goes first', () {
      newSession('a');
      admit('a', 'p1');
      admit('a', 'p2', priority: 10);
      store.sessions.update('a', {'queue_held': 1});
      expect(store.admissions.runnableSessions(), isEmpty);
      expect(
        store.admissions.claimNext('a', epoch: 1, turnId: 't', now: _t0),
        isNull,
      );
      store.sessions.update('a', {'queue_held': 0});
      expect(
        store.admissions
            .claimNext('a', epoch: 1, turnId: 't', now: _t0)!
            .prompt
            .submissionId,
        'p2',
      );
    });

    test('an orphan continues its own turn', () {
      newSession('a');
      admit('a', 'p1');
      final claimed = store.admissions.claimNext(
        'a',
        epoch: 1,
        turnId: 't1',
        now: _at(1),
      )!;
      expect(store.admissions.orphans(epoch: 1), isEmpty);
      final orphan = store.admissions.orphans(epoch: 2).single;
      expect(orphan.id, claimed.admission.id);
      store.admissions.requeue(orphan.id);
      final again = store.admissions.claimNext(
        'a',
        epoch: 2,
        turnId: 't2',
        now: _at(9),
      )!;
      expect(again.isResume, isTrue);
      expect(again.turnId, 't1');
      expect(again.admission.authorityEpoch, 2);
      expect(again.admission.generation, 2);
      expect(store.admissions.resumesOf(orphan.id), 1);
    });

    test('an undecided prompt blocks nothing and is listed', () {
      newSession('a');
      admit('a', 'p1');
      final claimed = store.admissions.claimNext(
        'a',
        epoch: 1,
        turnId: 't1',
        now: _at(1),
      )!;
      store.admissions.markUnknown(claimed.admission.id);
      admit('a', 'p2');
      expect(
        [for (final a in store.admissions.open('a')) a.status.name],
        ['unknown', 'queued'],
      );
      expect(store.admissions.runnableSessions(), ['a']);
    });
  });

  group('ledgers', () {
    test('a delivery is due until it is finished', () {
      final delivery = store.deliveries.enqueue(
        const OutgoingMessage(
          target: DeliveryTarget(channel: 'telegram', chatId: '42'),
          text: 'hi',
        ),
        id: 'd1',
        now: _t0,
      );
      expect(delivery.message.target.chatId, '42');
      expect(store.deliveries.due(_t0).single.id, 'd1');
      store.deliveries.markSending('d1', now: _t0);
      expect(store.deliveries.due(_at(99)), isEmpty);
      store.deliveries.postpone('d1', until: _at(30), now: _t0, error: '429');
      expect(store.deliveries.due(_at(29)), isEmpty);
      expect(store.deliveries.nextAttemptAt, _at(30));
      store.deliveries.markSending('d1', now: _at(30));
      expect(store.deliveries.markInterrupted(now: _at(31)), 1);
      expect(store.deliveries.open.single.status, DeliveryStatus.unknown);
      expect(store.deliveries.due(_at(999)), isEmpty);
    });

    test('an occurrence of a job runs once', () {
      store.cron.save(
        CronJob(
          id: 'j',
          agentId: 'default',
          name: 'Brief',
          prompt: 'Summarise',
          schedule: const RunOnCron('0 9 * * 1-5', timeZone: 'UTC'),
          createdAt: _t0,
          nextRunAt: _at(60),
          toolsets: const ['web'],
          deliver: const DeliveryTarget(channel: 'telegram', chatId: '1'),
        ),
      );
      expect(store.cron.due(_at(59)), isEmpty);
      expect(store.cron.nextRunAt(), _at(60));
      expect(store.cron.nextRunAt(after: _at(60)), isNot(_at(60)));
      final job = store.cron.due(_at(60)).single;
      expect((job.schedule as RunOnCron).timeZone, 'UTC');
      expect(job.toolsets, ['web']);
      CronRun? begin(String id) => store.cron.beginRun(
        id: id,
        jobId: 'j',
        requestId: 'slot-60',
        scheduledFor: _at(60),
        now: _at(61),
      );
      expect(begin('r1')!.status, 'running');
      expect(begin('r2'), isNull);
      expect(store.cron.unfinishedRuns.single.id, 'r1');
      store.cron.endRun('r1', status: 'ok', now: _at(62), summary: 'done');
      expect(store.cron.runs('j').single.summary, 'done');
      store.cron.delete('j');
      expect(store.cron.findRun('r1'), isNull);
    });

    test('usage adds up per day, model and source', () {
      for (var i = 0; i < 2; i++) {
        store.usage.add(
          day: '2027-01-04',
          agentId: 'default',
          model: const ModelRef('openrouter', 'anthropic/claude'),
          source: 'gui',
          usage: const LlmUsage(input: 10, output: 5, calls: 1),
          costUsd: i == 0 ? null : 0.5,
        );
      }
      final row = store.usage.daily(sinceDay: '2027-01-01').single;
      expect(row.usage.input, 20);
      expect(row.usage.calls, 2);
      expect(row.costUsd, 0.5);
      expect(row.model.model, 'anthropic/claude');
    });

    test('a request id cannot be used for two changes', () {
      void save() => store.receipts.save(
        principalId: 'p',
        sessionId: 's',
        requestId: 'r',
        digest: 'x',
        receipt: {'ok': true},
        now: _t0,
      );
      JsonMap? find(String digest) => store.receipts.find(
        principalId: 'p',
        sessionId: 's',
        requestId: 'r',
        digest: digest,
      );
      expect(find('x'), isNull);
      save();
      expect(find('x'), {'ok': true});
      expect(() => find('y'), refuses(RefusalReason.admissionConflict));
    });

    test('meta values and prefixes', () {
      store.meta
        ..write('telegram.offset', '7')
        ..write('telegram_x', 'no')
        ..write('discord.seq', '1');
      expect(store.meta.readAll('telegram.'), {'telegram.offset': '7'});
      store.meta.write('telegram.offset', null);
      expect(store.meta.read('telegram.offset'), isNull);
    });
  });

  group('file', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('fc_store'));
    tearDown(() => home.deleteSync(recursive: true));

    test('counts starts and knows whether the last one ended well', () {
      final first = StateStore.open(home.path);
      expect(first.meta.beginEpoch(instanceId: 'a', now: _t0), (
        epoch: 1,
        wasClean: true,
      ));
      first.close();
      final second = StateStore.open(home.path);
      expect(second.meta.beginEpoch(instanceId: 'b', now: _t0), (
        epoch: 2,
        wasClean: false,
      ));
      second.meta.endEpoch();
      second.close();
      final third = StateStore.open(home.path);
      expect(third.meta.beginEpoch(instanceId: 'c', now: _t0), (
        epoch: 3,
        wasClean: true,
      ));
      third.close();
    });

    test('knows damage in the middle of a file, which opening does not', () {
      final path = '${home.path}/state.db';
      final store = StateStore.open(home.path);
      for (var i = 0; i < 200; i++) {
        store.meta.write('key $i', 'value ' * 50);
      }
      store.close();
      expect(isSoundDatabase(path), isTrue);

      final file = File(path).openSync(mode: FileMode.append);
      final middle = file.lengthSync() ~/ 2;
      file
        ..setPositionSync(middle)
        ..writeFromSync(List.filled(4096, 0x55))
        ..closeSync();
      expect(isSoundDatabase(path), isFalse);

      for (final content in ['no database at all ' * 99, 'x', '']) {
        File(path).writeAsStringSync(content);
        expect(isSoundDatabase(path), isFalse, reason: content);
      }
    });

    test('sets a damaged database aside instead of deleting it', () {
      File('${home.path}/state.db').writeAsStringSync('not a database' * 99);
      expect(
        () => StateStore.open(home.path),
        throwsA(predicate(StateStore.isDamage)),
      );
      final aside = StateStore.setAside(home.path);
      expect(File(aside).readAsStringSync(), startsWith('not a database'));
      final opened = StateStore.open(home.path);
      expect(opened.search.sessions(const SessionQuery()).total, 0);
      opened.close();
    });

    test('a database of the first version keeps routines and '
        'permissions', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.first) {
        old.execute(statement);
      }
      old
        ..execute('PRAGMA user_version = 1')
        ..execute(
          'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, '
          "created_at) VALUES ('job', 'default', 'News', 'Look', "
          "'{\"kind\":\"interval\",\"minutes\":60}', 1000)",
        )
        ..execute(
          'INSERT INTO cron_runs (id, job_id, request_id, scheduled_for, '
          "status) VALUES ('run', 'job', 'r', 1000, 'ok')",
        )
        ..execute(
          'INSERT INTO approval_rules (id, profile_name, tool_name, scope, '
          "label, created_at) VALUES ('rule', 'default', 'post', 'board', "
          "'Notes', 1000)",
        )
        ..close();

      final opened = StateStore.open(home.path);
      addTearDown(opened.close);
      final job = opened.cron.find('job')!;
      expect(job.lastChange, isNull);
      expect(job.unreadCount, 0);
      expect(opened.cron.runs('job').single.isUnread, isFalse);
      final rule = opened.rules.all().single;
      expect(rule.routineId, isNull);
      expect(rule.label, 'Notes');
      bool allows({String? jobId}) => opened.rules.allows(
        agentId: 'default',
        toolName: 'post',
        scope: 'board',
        jobId: jobId,
        now: _t0,
      );
      expect(allows(), isTrue);
      expect(allows(jobId: 'job'), isTrue);

      // The same answer twice is one rule, as before.
      opened.rules.add(
        ApprovalRule(
          id: 'again',
          agentId: 'default',
          toolName: 'post',
          scope: 'board',
          label: 'Notes',
          createdAt: _t0,
        ),
      );
      expect(opened.rules.all(), hasLength(1));
    });

    test('a routine that stood for "only by hand" becomes a real one', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.take(2).expand((step) => step)) {
        old.execute(statement);
      }
      old.execute('PRAGMA user_version = 2');
      for (final (id, expression, state) in const [
        ('byHand', '59 23 29 2 *', 'paused'),
        ('paused', '0 9 * * *', 'paused'),
      ]) {
        old.execute(
          'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, '
          "state, created_at) VALUES (?, 'default', 'News', 'Look', ?, ?, 1)",
          [
            id,
            jsonEncode({'kind': 'cron', 'expr': expression}),
            state,
          ],
        );
      }
      old.close();

      final opened = StateStore.open(home.path);
      addTearDown(opened.close);
      final byHand = opened.cron.find('byHand')!;
      expect(byHand.schedule, isA<RunByHand>());
      expect(byHand.state, CronJobState.active);
      expect(byHand.nextRunAt, isNull);
      final paused = opened.cron.find('paused')!;
      expect(paused.schedule, isA<RunOnCron>());
      expect(paused.state, CronJobState.paused);
    });

    test('a database of before the mark knows which answers were told', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.take(7).expand((step) => step)) {
        old.execute(statement);
      }
      old
        ..execute('PRAGMA user_version = 7')
        ..execute(
          'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, '
          "created_at) VALUES ('job', 'default', 'News', 'Look', "
          "'{\"kind\":\"interval\",\"minutes\":60}', 1000)",
        );
      for (final (id, status, summary) in const [
        ('told', 'ok', 'News'),
        ('silent', 'silent', 'Nothing'),
        ('failed', 'error', null),
      ]) {
        old.execute(
          'INSERT INTO cron_runs (id, job_id, request_id, scheduled_for, '
          "status, summary) VALUES (?1, 'job', ?1, 1000, ?2, ?3)",
          [id, status, summary],
        );
      }
      old.close();

      final opened = StateStore.open(home.path);
      addTearDown(opened.close);
      List<String> ids(List<CronRun> runs) => [for (final run in runs) run.id];
      expect(ids(opened.cron.toldRuns('job', limit: 9)), ['told']);
      opened.prune(_t0);
      expect(ids(opened.cron.runs('job')), ['told']);
    });

    test('of the runs that told something the last ten are kept', () {
      final store = StateStore.memory();
      addTearDown(store.close);
      for (final job in const ['a', 'b']) {
        store.execute(
          'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, '
          "created_at) VALUES ('$job', 'default', 'News', 'Look', "
          "'{\"kind\":\"interval\",\"minutes\":60}', 1000)",
        );
      }
      for (var i = 0; i < 13; i++) {
        store.cron
          ..beginRun(
            id: 'a$i',
            jobId: 'a',
            requestId: '$i',
            scheduledFor: _t0.subtract(Duration(days: 200 - i)),
            now: _t0,
          )
          ..endRun('a$i', status: 'ok', now: _t0, hasTold: true);
      }
      store.cron
        ..beginRun(
          id: 'b',
          jobId: 'b',
          requestId: 'b',
          scheduledFor: _t0.subtract(const Duration(days: 200)),
          now: _t0,
        )
        ..endRun('b', status: 'ok', now: _t0, hasTold: true);
      store.prune(_t0);
      expect(
        [for (final run in store.cron.runs('a')) run.id],
        [for (var i = 12; i > 2; i--) 'a$i'],
      );
      expect(store.cron.runs('b'), hasLength(1));
    });

    test('chats of messengers that were read there become read', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.take(8).expand((step) => step)) {
        old.execute(statement);
      }
      void add(String id, String source, {double? read, int marked = 0}) =>
          old.execute(
            'INSERT INTO sessions (id, source, profile_name, created_by, '
            'create_request_id, create_digest, started_at, last_activity_at, '
            'last_reply_at, last_read_at, marked_unread) '
            "VALUES (?1, ?2, 'default', 'owner', ?1, '', 1, 9, 9, ?3, ?4)",
            [id, source, read, marked],
          );
      add('never', 'telegram');
      add('before', 'whatsapp', read: 5);
      add('by hand', 'telegram', read: 5, marked: 1);
      add('later', 'signal', read: 12);
      add('app', SessionSource.app, read: 5);
      old
        ..execute('PRAGMA user_version = 8')
        ..close();

      final sessions = StateStore.open(home.path);
      addTearDown(sessions.close);
      SessionRecord of(String id) => sessions.sessions.find(id)!;
      expect(
        [
          for (final id in ['never', 'before', 'by hand', 'later', 'app'])
            of(id).isUnread,
        ],
        [false, false, true, false, true],
      );
      expect(of('later').lastReadAt!.epochSeconds, 12);
      expect(of('by hand').lastReadAt!.epochSeconds, 5);
    });

    test('a database of before reminders in chats gets a place for them', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.take(6).expand((step) => step)) {
        old.execute(statement);
      }
      old
        ..execute('PRAGMA user_version = 6')
        ..close();

      final opened = StateStore.open(home.path);
      addTearDown(opened.close);
      expect(opened.chatReminders.all(), isEmpty);
      expect(opened.chatReminders.nextAt(), isNull);
      for (final (id, schedule) in [
        ('second', const RunOnCron('0 9 * * 1,5')),
        ('first', RunOnce(_t0)),
      ]) {
        opened.chatReminders.save(
          ChatReminder(
            id: id,
            agentId: 'default',
            sessionId: 's',
            target: const DeliveryTarget(
              channel: 'telegram',
              chatId: '7',
              threadId: '3',
            ),
            title: 'Laundry',
            body: 'Take it in',
            schedule: schedule,
            nextAt: id == 'first' ? _t0 : _t0.add(const Duration(days: 1)),
            createdAt: _t0,
            isSilent: true,
          ),
        );
      }
      final [first, second] = opened.chatReminders.all();
      expect((first.id, first.nextAt), ('first', _t0));
      expect(first.target.threadId, '3');
      expect((first.title, first.body), ('Laundry', 'Take it in'));
      expect(first.isSilent, isTrue);
      expect((second.schedule as RunOnCron).expression, '0 9 * * 1,5');
      expect(opened.chatReminders.delete('first'), isTrue);
      expect(opened.chatReminders.delete('first'), isFalse);
    });

    test('a routine with a named toolset gets the ordinary tools back', () {
      final old = sqlite3.open('${home.path}/state.db');
      for (final statement in migrations.take(5).expand((step) => step)) {
        old.execute(statement);
      }
      old.execute('PRAGMA user_version = 5');
      const basics = [
        'files', 'memory', 'skills', 'planning', 'terminal', 'media', //
        'automation', 'discovery',
      ];
      const before = {
        'byAgent': [...basics, 'email'],
        'byClient': ['files', 'web'],
        'most': ['files', 'memory', 'skills', 'planning', 'terminal', 'email'],
        'free': null,
      };
      for (final MapEntry(key: id, value: toolsets) in before.entries) {
        old.execute(
          'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, '
          "toolsets, created_at) VALUES (?, 'default', 'News', 'Look', ?, ?, "
          '1)',
          [
            id,
            jsonEncode({'kind': 'manual'}),
            toolsets == null ? null : jsonEncode(toolsets),
          ],
        );
      }
      old.close();

      final opened = StateStore.open(home.path);
      addTearDown(opened.close);
      expect(opened.cron.find('byAgent')!.toolsets, [
        ...basics,
        'email',
        'all',
      ]);
      for (final id in ['byClient', 'most', 'free']) {
        expect(opened.cron.find(id)!.toolsets, before[id]);
      }
    });

    test('a search index that lost its texts is no reason to give up the '
        'database', () {
      newSession('a');
      say('a', 'user', 'needle');
      store.execute(
        "INSERT INTO messages_fts(messages_fts) VALUES ('delete-all')",
      );
      expect(
        () => store.execute(
          'INSERT INTO messages_fts(messages_fts, rank) '
          "VALUES ('integrity-check', 1)",
        ),
        throwsA(isNot(predicate(StateStore.isDamage))),
      );
    });

    test('a failed transaction leaves nothing behind', () {
      final opened = StateStore.open(home.path);
      expect(
        () => opened.transaction(() {
          opened.meta.write('a', '1');
          opened.transaction(() => opened.meta.write('b', '2'));
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(opened.meta.read('a'), isNull);
      expect(opened.meta.read('b'), isNull);
      opened.meta.write('c', '3');
      expect(opened.meta.read('c'), '3');
      opened.close();
    });

    test('stays fast with a long history', () {
      final opened = StateStore.open(home.path);
      opened.transaction(() {
        for (var s = 0; s < 200; s++) {
          opened.sessions.create(
            NewSession(requestId: 's$s', title: 'Chat $s'),
            id: 's$s',
            agentId: 'default',
            workspace: '/w',
            principalId: 'owner',
            now: _at(s),
          );
          for (var m = 0; m < 100; m++) {
            opened.messages.append(
              's$s',
              MessageDraft(
                role: m.isEven ? 'user' : 'assistant',
                text: 'message $m of chat $s about topic ${m * s % 97}',
                at: _at(s * 100 + m),
              ),
            );
          }
        }
      });
      // The fastest of many: other programs can only make it slower.
      Duration time(void Function() body) {
        var fastest = const Duration(minutes: 1);
        for (var i = 0; i < 20; i++) {
          final watch = Stopwatch()..start();
          body();
          if (watch.elapsed < fastest) fastest = watch.elapsed;
        }
        return fastest;
      }

      final list = time(() => opened.search.sessions(const SessionQuery()));
      final page = time(
        () => opened.messages.page('s7', const MessageQuery(limit: 50)),
      );
      final search = time(() => opened.search.messages('topic 41'));
      // Generous limits: they catch a missing index, not a slow machine.
      expect(list, lessThan(const Duration(milliseconds: 15)));
      expect(page, lessThan(const Duration(milliseconds: 15)));
      expect(search, lessThan(const Duration(milliseconds: 60)));
      printOnFailure('list $list, page $page, search $search');
      opened.close();
    });
  });
}
