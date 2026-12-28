import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  late Lab lab;
  late Talk client;
  late String id;

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
    id = await client.create();
  });

  test('a helper is seen from its start to its end', () async {
    lab.model.calls('delegate_task', {
      'tasks': [
        {'goal': 'Count the stars'},
      ],
    });
    final gate = lab.model.waits(first: 'One, ', then: 'two.');
    lab.model.says('There are two.');
    final receipt = await client.submit(id, 'How many?');
    await gate.reached;
    final started = await client.event('subagent.start');
    final helper = started.payload.str('subagent_id')!;

    final list = await client.call('subagent.list', {'session_id': id});
    final row = list.objects('subagents').single;
    expect(row['subagent_id'], helper);
    expect(row['status'], 'running');
    final roster = await client.call('subagent.roster');
    expect(roster.objects('sessions').single['session_id'], id);
    final tail = await client.call('subagent.tail', {
      'session_id': id,
      'subagent_id': helper,
    });
    expect(tail['available'], isTrue);
    expect(tail['text'], contains('One, '));
    final read = await client.call('session.transcript', {
      'session_id': id,
      'subagent_id': helper,
    });
    expect(read['child_session_id'], helper);
    expect(read['running'], isTrue);

    gate.open();
    final done = await client.event('subagent.complete');
    expect(done.payload['subagent_id'], helper);
    expect((await client.endOf(receipt)).payload['text'], 'There are two.');
    final after = await client.call('subagent.list', {'session_id': id});
    expect(after['subagents'], isEmpty);
  });

  test('a helper can be stopped, and only by its own session', () async {
    lab.model
      ..calls('delegate_task', {
        'tasks': [
          {'goal': 'Count the stars'},
        ],
      })
      ..hangs(first: 'One, ')
      ..says('I gave up.');
    final receipt = await client.submit(id, 'How many?');
    final started = await client.event('subagent.start');
    final helper = started.payload['subagent_id'];
    final other = await client.create();
    expect(
      await client.call('subagent.interrupt', {
        'session_id': other,
        'subagent_id': helper,
      }),
      {'found': false, 'subagent_id': helper},
    );
    final steer = await client.call('subagent.steer', {
      'session_id': other,
      'subagent_id': helper,
      'text': 'Faster',
    });
    expect(steer['status'], 'rejected');
    expect(
      await client.call('subagent.interrupt', {
        'session_id': id,
        'subagent_id': helper,
      }),
      {'found': true, 'subagent_id': helper},
    );
    expect((await client.endOf(receipt)).payload['outcome'], 'completed');
  });

  test('/stop of a client reaches the helpers too', () async {
    lab.model.calls('delegate_task', {
      'tasks': [
        {'goal': 'Count the stars'},
      ],
    });
    final gate = lab.model.waits(first: 'One, ', then: 'two.');
    lab.model.says('I gave up.');
    final receipt = await client.submit(id, 'How many?');
    await gate.reached;
    expect(await client.call('process.stop', {'session_id': id}), {
      'killed': 0,
      'delegations': 1,
    });
    await client.endOf(receipt);
    expect(await client.call('process.stop', {'session_id': id}), {
      'killed': 0,
      'delegations': 0,
    });
  });

  test('there are no programs to stop', () async {
    expect(await client.call('process.list', {'session_id': id}), {
      'processes': <Object?>[],
    });
    final refused = await client.refusalOf('process.kill', {
      'session_id': id,
      'process_id': 'p1',
    });
    expect(refused.reason, 'process_not_found');
  });

  test('the to-do list reaches the clients', () async {
    lab.model
      ..calls('todo_list', {
        'todos': [
          {'id': '1', 'content': 'Pack', 'status': 'in_progress'},
          {'id': '2', 'content': 'Leave', 'status': 'pending'},
        ],
      })
      ..says('Planned.');
    await client.restOf(await client.submit(id, 'Plan'));
    final updated = await client.event('todo.updated');
    expect(updated.payload.objects('todos').map((todo) => todo['content']), [
      'Pack',
      'Leave',
    ]);
    final snapshot = await client.call('session.resume', {'session_id': id});
    expect(
      snapshot.object('todo_state')!.objects('todos').first['status'],
      'in_progress',
    );
  });
}
