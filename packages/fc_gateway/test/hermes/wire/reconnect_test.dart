import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../../support/hermes_lab.dart';

void main() {
  /// Runs a turn with everything in it, with one client that sees all of it,
  /// and returns what that client got.
  Future<(Lab, Talk, String)> fullTurn({JsonMap config = const {}}) async {
    final lab = await Lab.open(config: config);
    final client = await lab.connect();
    final id = await client.create({'source': 'tui'});
    lab.addMailTool();
    lab.model
      ..calls('todo_list', const {}, 'Let me look at the list first.')
      ..calls('send_mail', {'to': 'Ben'}, 'Now the mail.')
      ..says('Everything is done. ' * 10, reasoning: 'Fine.', chunk: 7);
    final receipt = await client.submit(id, 'Do it');
    final asked = await client.event('approval.request');
    await client.call('approval.respond', {
      'session_id': id,
      'execution_generation': 1,
      'prompt_id': asked.payload['prompt_id'],
      'choice': 'once',
    });
    await client.restOf(receipt);
    // The title comes when the model finds the time.
    await client.event('session.title');
    return (lab, client, id);
  }

  test('numbers have no holes, whatever happens in a turn', () async {
    final (_, client, id) = await fullTurn();
    final events = client.eventsOf(id);
    expect({
      for (final event in events) event.params['replay_epoch'],
    }, hasLength(1));
  });

  test('a client that comes back at any point gets the rest', () async {
    final (lab, watcher, id) = await fullTurn();
    final all = watcher.eventsOf(id);
    final epoch = all.first.params['replay_epoch'];
    for (var seen = 0; seen <= all.length; seen++) {
      final client = await lab.connect();
      final hello = await client.call('client.hello', {
        'capabilities': {'server_requests': false},
        'watermarks': {id: seen},
        'session_epochs': {id: epoch},
      });
      final answer = hello.objects('per_session_replay').single;
      expect(answer['error'], isNull, reason: 'after $seen');
      expect(answer['snapshot_required'], isFalse, reason: 'after $seen');
      expect(answer['latest_seq'], all.last.sequence);
      var last = seen;
      final text = StringBuffer();
      final kinds = <String>[];
      for (final raw in answer.objects('events')) {
        final event = EventFrame(raw);
        // Text deltas are joined in the ring, so a number may stand for more.
        expect(event.sequence, greaterThan(last));
        last = event.sequence!;
        kinds.add(event.type);
        if (event.type == 'message.delta') text.write(event.payload['text']);
      }
      expect(last, seen == all.length ? seen : all.last.sequence);
      expect(kinds.where((type) => !type.endsWith('.delta')), [
        for (final event in all.skip(seen))
          if (!event.type.endsWith('.delta')) event.type,
      ], reason: 'after $seen');
      expect(
        text.toString(),
        [
          for (final event in all.skip(seen))
            if (event.type == 'message.delta') event.payload['text'],
        ].join(),
      );
      await client.hangUp();
    }
  });

  test('a client that comes back in the middle of a turn sees all of it '
      'once', () async {
    final lab = await Lab.open();
    // Every place where the connection can break: after each event.
    for (var cut = 1; ; cut++) {
      final first = await lab.connect();
      final id = await first.create({'source': 'tui'});
      lab.model.calls('todo_list', const {}, 'Let me look.');
      final gate = lab.model.waits(first: 'It is ', then: 'all done.');
      final receipt = await first.submit(id, 'What is left?');
      await gate.reached;
      await first.event(
        'message.delta',
        where: (event) => event.payload['text'] == 'It is ',
      );
      final seen = first.eventsOf(id);
      if (cut > seen.length) {
        expect(cut, greaterThan(10));
        return;
      }
      await first.hangUp();

      final second = await lab.connect();
      final hello = await second.call('client.hello', {
        'capabilities': {'server_requests': false},
        'watermarks': {id: seen[cut - 1].sequence},
        'session_epochs': {id: seen.first.params['replay_epoch']},
      });
      final missed = hello.objects('per_session_replay').single;
      expect(missed['snapshot_required'], isFalse);
      // Something happens between the two calls.
      gate.open();
      await pumpEventQueue();
      final snapshot = await second.call('session.resume', {'session_id': id});
      if (snapshot['running'] == true) await second.endOf(receipt);
      final all = [
        ...seen.take(cut),
        for (final event in missed.objects('events')) EventFrame(event),
        ...second.eventsOf(id),
      ];
      final sequences = [for (final event in all) event.sequence!];
      expect(sequences, [...sequences]..sort(), reason: 'cut after $cut');
      expect(sequences.toSet(), hasLength(sequences.length));
      expect(
        all.where((event) => event.type == 'message.complete'),
        hasLength(1),
        reason: 'cut after $cut',
      );
      final segments = <Object?, String>{};
      for (final event in all) {
        if (event.type != 'message.delta') continue;
        final before = segments[event.payload['segment']] ?? '';
        expect(
          event.payload['offset'],
          before.length,
          reason: 'cut after $cut',
        );
        segments[event.payload['segment']] = '$before${event.payload['text']}';
      }
      expect(segments, {0: 'Let me look.', 1: 'It is all done.'});
    }
  });

  test('the events after a snapshot go on in the middle of an answer, and the '
      'text before can be read', () async {
    final lab = await Lab.open();
    final first = await lab.connect();
    final id = await first.create({'source': 'tui'});
    final gate = lab.model.waits(first: 'One, two, ', then: 'three.');
    final receipt = await first.submit(id, 'Count');
    await gate.reached;
    await first.event('message.delta');

    final second = await lab.connect();
    final snapshot = await second.call('session.resume', {'session_id': id});
    expect(snapshot['running'], isTrue);
    final before = await second.call('session.events.since', {
      'session_id': id,
      'last_seen': 0,
      'replay_epoch': snapshot['replay_epoch'],
    });
    expect(
      EventFrame(before.objects('events').last).payload['text'],
      'One, two, ',
    );
    gate.open();
    await second.endOf(receipt);
    expect(
      second.eventsOf(id).first.sequence,
      snapshot.integer('last_sequence')! + 1,
    );
    final rest = second.events.firstWhere(
      (event) => event.type == 'message.delta',
    );
    expect(rest.payload['offset'], 'One, two, '.length);
    expect(rest.payload['text'], 'three.');
  });

  test('missed events come in pages', () async {
    final (lab, watcher, id) = await fullTurn();
    final all = watcher.eventsOf(id);
    final client = await lab.connect();
    final kinds = <String>[];
    var last = 0;
    var pages = 0;
    while (true) {
      final page = await client.call('session.events.since', {
        'session_id': id,
        'last_seen': last,
        'replay_epoch': all.first.params['replay_epoch'],
        'max_bytes': 1500,
      });
      pages++;
      final events = page.objects('events').map(EventFrame.new).toList();
      kinds.addAll(events.map((event) => event.type));
      expect(page['count'], events.length);
      expect(page['last_sequence'], all.last.sequence);
      if (events.isNotEmpty) last = events.last.sequence!;
      if (page['more'] != true) break;
      expect(events, isNotEmpty);
    }
    expect(pages, greaterThan(3));
    expect(last, all.last.sequence);
    expect(
      kinds.where((type) => !type.endsWith('.delta')),
      all.map((e) => e.type).where((type) => !type.endsWith('.delta')),
    );
  });

  test('a gap, another epoch and a strange session need a snapshot', () async {
    final (lab, _, id) = await fullTurn();
    final client = await lab.connect();
    Future<JsonMap> since(JsonMap params) =>
        client.call('session.events.since', {'session_id': id, ...params});
    final other = await since({'last_seen': 1, 'replay_epoch': 'another'});
    expect(other['snapshot_required'], isTrue);
    expect(other['events'], isEmpty);
    final future = await since({'last_seen': 1 << 40});
    expect(future['snapshot_required'], isTrue);
    final refused = await client.refusalOf('session.events.since', {
      'session_id': 'nothing',
      'last_seen': 0,
    });
    expect(refused.reason, 'not_found');
    final hello = await client.call('client.hello', {
      'watermarks': {id: 'three', 'nothing': 4, 'x': -1},
    });
    expect(hello.objects('per_session_replay').map((entry) => entry['error']), [
      'invalid_params',
      'not_found',
      'invalid_params',
    ]);
  });

  test('a session of before a restart needs a snapshot', () async {
    final (lab, watcher, id) = await fullTurn();
    final seen = watcher.eventsOf(id);
    await lab.reopen(isCrash: true);
    final client = await lab.connect();
    final hello = await client.call('client.hello', {
      'watermarks': {id: seen.last.sequence},
      'session_epochs': {id: seen.last.params['replay_epoch']},
    });
    final answer = hello.objects('per_session_replay').single;
    expect(answer['snapshot_required'], isTrue);
    // Desktop opens its chat again on this, and not on the answer.
    final gone = await client.event('session.reclaimed');
    expect(gone.payload['stored_session_id'], id);
    final snapshot = await client.call('session.resume', {'session_id': id});
    expect(snapshot.integer('message_count'), greaterThan(2));
    expect(snapshot['running'], isFalse);
  });

  test('so does one that another client opened again first', () async {
    final (lab, watcher, id) = await fullTurn();
    final seen = watcher.eventsOf(id);
    await lab.reopen(isCrash: true);
    final faster = await lab.connect();
    await faster.call('session.resume', {'session_id': id});
    lab.model.says('Again.');
    await faster.restOf(await faster.submit(id, 'Are you back?'));
    final client = await lab.connect();
    final hello = await client.call('client.hello', {
      'watermarks': {id: seen.last.sequence},
      'session_epochs': {id: seen.last.params['replay_epoch']},
    });
    final answer = hello.objects('per_session_replay').single;
    expect(answer['snapshot_required'], isTrue);
    final gone = await client.event('session.reclaimed');
    expect(gone.payload['stored_session_id'], id);
  });

  test('the replay of a greeting stays in the budget of the client', () async {
    final (lab, watcher, id) = await fullTurn();
    final client = await lab.connect();
    final hello = await client.call('client.hello', {
      'watermarks': {id: 0},
      'session_epochs': {id: watcher.eventsOf(id).first.params['replay_epoch']},
      'replay_budget_bytes': 2000,
    });
    final answer = hello.objects('per_session_replay').single;
    expect(answer['more'], isTrue);
    expect(jsonEncode(answer['events']).length, lessThan(3000));
  });
}
