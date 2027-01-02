/// How a chat stays the same as the one of a Hermes server, whatever happens
/// between the two.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../../support/viewer.dart';
import '../support/rig.dart' show settle, until;
import 'support/chat_rig.dart';
import 'support/chat_server.dart';

void main() {
  late ChatRig rig;
  late ChatServer server;

  setUp(() async {
    rig = await ChatRig.open();
    server = rig.server
      ..store('user', 'Hello')
      ..store('assistant', 'Hi');
  });

  List<String> idsOf(ChatHandle chat) => [
    for (final item in chat.timeline.value.items) item.id,
  ];

  test('the level a server uses is shown when nobody chose one', () async {
    final chat = await rig.chat();
    expect(chat.details.value.effort, isNull);
    server.tell('session.info', {
      'reasoning_effort': '',
      'reasoning_effort_wire': 'low',
    });
    await until(() => chat.details.value.effort == 'low');
  });

  group('What is stored while nothing runs is shown', () {
    late ChatHandle chat;
    late Viewer viewer;

    setUp(() async {
      chat = await rig.chat();
      viewer = Viewer(chat);
      expect(viewer.said, ['me: Hello', 'agent: Hi']);
      server
        ..store('user', 'From somewhere else')
        ..store('assistant', 'Seen');
    });

    const all = [
      'me: Hello',
      'agent: Hi',
      'me: From somewhere else',
      'agent: Seen',
    ];

    test('when the state has another revision', () async {
      server.tell('session.info', {
        'running': false,
        'revision': server.revision,
      });
      await viewer.sees(all);
    });

    test('when somebody changed the chat', () async {
      server.tell('session.updated', {
        'session_id': ChatServer.id,
        'operation': 'append',
        'revision': server.revision,
      });
      await viewer.sees(all);
    });

    test('when the connection comes back', () async {
      await rig.reconnect();
      await viewer.sees(all);
    });

    test('once, and only when something was stored', () async {
      server.tell('session.info', {
        'running': false,
        'revision': server.revision,
      });
      await viewer.sees(all);
      final (pages, changes) = (server.pagesRead, viewer.changes);
      server
        ..tell('session.info', {'running': false, 'revision': server.revision})
        ..tell('session.updated', {
          'session_id': ChatServer.id,
          'operation': 'rename',
          'revision': ++server.revision,
        });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((server.pagesRead, viewer.changes), (pages, changes));
    });
  });

  test('A chat that is opened while the agent works says what waits', () async {
    server
      ..submit({'submission_id': 'm1', 'text': 'First'})
      ..submit({'submission_id': 'm2', 'text': 'Second'})
      ..write('One');
    final viewer = Viewer(await rig.chat());
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'me: First',
      'agent: One…',
      'me: Second (queued)',
    ]);
  });

  test('A chat that is opened while the agent waits says for what', () async {
    server
      ..submit({'submission_id': 'm1', 'text': 'First'})
      ..tell('thinking.delta', {'text': '⏳ waiting on some-model — 30s'})
      ..waitNotice = '🌐 Waiting for network';
    final chat = await rig.chat();
    WorkPause? pause() =>
        chat.timeline.value.items.whereType<Work>().singleOrNull?.waitsFor;
    await until(() => pause() != null);
    expect(pause()?.reason, WorkPauseReason.network);

    server.waitNotice = null;
    await rig.reconnect();
    await until(() => pause() == null);
  });

  group('A connection that breaks in the middle of a reply', () {
    late ChatHandle chat;
    late Viewer viewer;

    setUp(() async {
      chat = await rig.chat();
      viewer = Viewer(chat);
      chat.send(const ChatMessage(text: 'Count'));
      await until(() => server.isRunning);
      server.write('One, ');
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Count',
        'agent: One, …',
      ]);
    });

    const all = [
      'me: Hello',
      'agent: Hi',
      'me: Count',
      'agent: One, two, three.',
    ];

    test('goes on where it was', () async {
      final ids = idsOf(chat);
      server.isCut = true;
      await server.drop();
      server.write('two, ');
      server.isCut = false;
      await rig.reconnect();
      await until(() => viewer.said.last == 'agent: One, two, …');
      server
        ..write('three.')
        ..end('One, two, three.');
      await viewer.sees(all);
      expect(idsOf(chat), ids);
    });

    test('and lost events: the whole reply is there in the end', () async {
      final ids = idsOf(chat);
      server.isCut = true;
      await server.drop();
      server
        ..write('two, ')
        ..forgetEvents()
        ..isCut = false;
      await rig.reconnect();
      server.write('three.');
      await settle();
      expect(chat.details.value.isRunning, isTrue);
      expect(viewer.said, hasLength(4));
      server.end('One, two, three.');
      await viewer.sees(all);
      expect(idsOf(chat), ids);
    });

    test('and the end of the turn: it is read from what is stored', () async {
      final ids = idsOf(chat);
      server.isCut = true;
      await server.drop();
      server
        ..write('two, three.')
        ..end('One, two, three.')
        ..forgetEvents()
        ..isCut = false;
      await rig.reconnect();
      await viewer.sees(all);
      expect(chat.details.value.isRunning, isFalse);
      expect(idsOf(chat), ids);
    });

    test('because the server crashed: nobody knows how far it got', () async {
      server
        ..isRunning = false
        ..pending.single['status'] = 'unknown';
      await server.restart();
      rig.machine.retry();
      await rig.app.connected();
      await until(() => !chat.details.value.isRunning);
      // Nothing of the reply was stored.
      expect(viewer.said, ['me: Hello', 'agent: Hi', 'me: Count (uncertain)']);
    });
  });

  test('The first turn of a chat is there from its start, although the rest of '
      'it is long and was missed', () async {
    server.rows.clear();
    final chat = await rig.chat();
    final viewer = Viewer(chat);
    chat.send(const ChatMessage(text: 'Go'));
    await until(() => server.isRunning);
    server.call('look');
    await viewer.sees(['me: Go', 'work: look running…']);
    server.isCut = true;
    await server.drop();
    server.answer('look');
    final tools = [for (var i = 0; i < 60; i++) 'tool$i'];
    for (final tool in tools) {
      server
        ..call(tool)
        ..answer(tool);
    }
    // Somebody else had their say, and nobody can repeat what was missed.
    server
      ..end('Done')
      ..submit({'submission_id': 'other', 'text': 'Next'})
      ..end('Seen')
      ..forgetEvents()
      ..isCut = false;
    await rig.reconnect();
    await viewer.sees([
      'me: Go',
      'work: look done, ${tools.map((tool) => '$tool done').join(', ')}',
      'agent: Done',
      'me: Next',
      'agent: Seen',
    ]);
  });

  group('What was seen the last time', () {
    test('is shown at once, and stays when the machine answers', () async {
      final chat = await rig.chat();
      final ids = idsOf(chat);
      final said = Viewer(chat).said;
      chat.close();
      server.isCut = true;
      await rig.app.restart();

      final again = rig.app.openChat(ChatRig.ref);
      final viewer = Viewer(again);
      expect(again.timeline.value.state, TimelineState.remembered);
      expect(idsOf(again), ids);
      expect(viewer.said, said);

      server
        ..store('user', 'And now?')
        ..store('assistant', 'Now this')
        ..isCut = false;
      rig.machine.retry();
      await viewer.sees([...said, 'me: And now?', 'agent: Now this']);
      expect(again.timeline.value.state, TimelineState.current);
      expect(idsOf(again).take(2), ids);
    });

    test('is written when a turn is over, not while it runs', () async {
      final chat = await rig.chat();
      final viewer = Viewer(chat);
      const other = RememberedPage(rows: [], facts: {'untouched': true});
      rig.app.memory.savePage(ChatRig.ref, other);
      server
        ..submit({'submission_id': 'm1', 'text': 'Count'})
        ..write('One, ');
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Count',
        'agent: One, …',
      ]);
      server.write('two.');
      await until(() => viewer.said.last == 'agent: One, two.…');
      expect(rig.app.memory.page(ChatRig.ref)?.facts, other.facts);
      server.end('One, two.');
      await until(() => rig.app.memory.page(ChatRig.ref)?.rows.length == 4);
    });

    test('is not written again when a chat was only looked at', () async {
      (await rig.chat()).close();
      final again = await rig.chat();
      // It stays, because nothing is put in its place.
      const other = RememberedPage(rows: [], facts: {'untouched': true});
      rig.app.memory.savePage(ChatRig.ref, other);
      again.close();
      expect(rig.app.memory.page(ChatRig.ref)?.facts, other.facts);

      final changed = await rig.chat();
      server.store('user', 'More');
      await rig.reconnect();
      await until(() => changed.timeline.value.items.length == 3);
      expect(rig.app.memory.page(ChatRig.ref)?.rows, hasLength(3));
    });

    test('goes away when the machine does not have it any more', () async {
      final chat = await rig.chat();
      chat.close();
      await rig.app.restart();
      server.rows.clear();
      server
        ..revision += 1
        ..store('user', 'A new beginning');
      final viewer = Viewer(rig.app.openChat(ChatRig.ref));
      expect(viewer.said, ['me: Hello', 'agent: Hi']);
      await viewer.sees(['me: A new beginning']);
    });
  });

  group('A chat that cannot be loaded', () {
    RpcError refusal(String reason) =>
        RpcError(4007, reason, data: {'reason': reason});

    test('says that the machine does not have it', () async {
      server.methods['session.resume'] = (_) => throw refusal('not_found');
      final chat = rig.app.openChat(ChatRig.ref);
      await until(() => chat.timeline.value.state == TimelineState.gone);
      expect(chat.timeline.value.trouble?.kind, TroubleKind.notFound);
    });

    test('says why, and is loaded when the user tries again', () async {
      server.methods['session.resume'] = (_) =>
          throw refusal('permission_denied');
      final chat = rig.app.openChat(ChatRig.ref);
      await until(() => chat.timeline.value.state == TimelineState.failed);
      expect(chat.timeline.value.trouble?.kind, TroubleKind.notAllowed);

      server.methods.clear();
      chat.retry();
      await Viewer(chat).sees(['me: Hello', 'agent: Hi']);
      expect(chat.timeline.value.state, TimelineState.current);
      expect(chat.timeline.value.trouble, isNull);
    });

    test('says that it was deleted while it was open', () async {
      final chat = await rig.chat();
      server.tell('session.updated', {
        'session_id': ChatServer.id,
        'operation': 'delete',
        'revision': ++server.revision,
      });
      await until(() => chat.timeline.value.state == TimelineState.gone);
    });
  });

  group('Older messages', () {
    final all = [
      'me: Hello',
      'agent: Hi',
      for (var i = 0; i < 250; i++) ...['me: Question $i', 'agent: Answer $i'],
    ];

    setUp(() {
      for (var i = 0; i < 250; i++) {
        server
          ..store('user', 'Question $i')
          ..store('assistant', 'Answer $i');
      }
    });

    test('come page by page, and nothing that is shown moves', () async {
      final chat = await rig.chat();
      final viewer = Viewer(chat);
      while (chat.timeline.value.hasOlder) {
        final before = [...viewer.items];
        await chat.loadOlder();
        final after = viewer.items;
        expect(after.length, greaterThan(before.length));
        // The first of a page can have been in the middle of a turn.
        expect(
          after.sublist(after.length - before.length + 1),
          before.skip(1).map(same),
        );
      }
      expect(viewer.said, all);
    });

    const summary = {'role': 'user', 'row_kind': 'compaction'};
    const prompt = {'role': 'user', 'display_kind': 'hidden'};
    const hidden = {'role': 'assistant', 'display_kind': 'hidden'};
    for (final (what, added, place) in [
      ('the last page begins with a row that is not shown', [hidden], 1),
      ('another page begins with a row that is not shown', [hidden], 2),
      ('the last page begins with a summary inside a turn', [summary], 1),
      ('another page begins with a summary inside a turn', [summary], 2),
      ('the last page begins with a silent turn', [prompt, hidden], 1),
      ('another page begins with a silent turn', [prompt, hidden], 2),
    ]) {
      test('all come when $what', () async {
        final rows = server.rows;
        for (final (index, row) in rows.indexed) {
          row['turn_id'] = 'turn-${index ~/ 2}';
        }
        // One row comes between a question and its answer, two make a turn.
        final first = rows.length + added.length - 100 * place;
        final turn = added.length == 1 ? rows[first]['turn_id'] : 'silent';
        rows.insertAll(first, [
          for (final row in added) {...row, 'turn_id': turn},
        ]);
        for (final (index, row) in rows.indexed) {
          // A summary is made later than what stands around it.
          row['id'] = row['row_kind'] == null ? index : rows.length;
        }
        final chat = await rig.chat();
        for (var pages = 0; chat.timeline.value.hasOlder; pages++) {
          expect(pages, lessThan(6));
          await chat.loadOlder();
        }
        expect(Viewer(chat).said, all);
      });
    }

    test('come by themselves when nobody sees the last ones', () async {
      for (var i = 0; i < 60; i++) {
        for (final row in [prompt, hidden]) {
          server.rows.add({...row, 'id': server.rows.length + 1});
        }
      }
      final chat = await rig.chat();
      await until(() => chat.timeline.value.items.isNotEmpty);
      expect(Viewer(chat).said.last, 'agent: Answer 249');
    });

    test('are loaded once when they are asked for twice', () async {
      final chat = await rig.chat();
      final pages = server.pagesRead;
      await Future.wait([chat.loadOlder(), chat.loadOlder()]);
      expect(server.pagesRead, pages + 1);
    });

    test('fail while nobody answers, and can be asked for again', () async {
      final chat = await rig.chat();
      server.isCut = true;
      await server.drop();
      await until(() => chat.timeline.value.state == TimelineState.current);
      await expectLater(chat.loadOlder(), throwsA(isA<Trouble>()));
      expect(chat.timeline.value.isLoadingOlder, isFalse);

      server.isCut = false;
      rig.machine.retry();
      await rig.app.connected();
      final count = chat.timeline.value.items.length;
      await chat.loadOlder();
      expect(chat.timeline.value.items.length, greaterThan(count));
    });
  });
}
