import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  late Lab lab;
  setUp(() async => lab = await Lab.open());

  test('two clients see the same events with the same numbers', () async {
    final one = await lab.connect();
    final two = await lab.connect(takesRequests: true);
    final id = await one.create();
    await two.call('session.resume', {'session_id': id});
    lab.model.says('A longer answer than one word.', chunk: 4);
    final receipt = await one.submit(id, 'hi');
    await one.restOf(receipt);
    await two.restOf(receipt);
    lab.model.says('Again.');
    final second = await two.submit(id, 'and again');
    await one.restOf(second);
    await two.restOf(second);
    expect(two.eventsOf(id), one.eventsOf(id));
  });

  test('a client that joins in the middle and one that leaves', () async {
    final one = await lab.connect();
    final id = await one.create();
    final gate = lab.model.waits(first: 'One, ', then: 'two.');
    final receipt = await one.submit(id, 'Count');
    await gate.reached;
    final two = await lab.connect();
    final snapshot = await two.call('session.resume', {'session_id': id});
    await one.hangUp();
    gate.open();
    await two.restOf(receipt);
    final events = two.eventsOf(id);
    final first = snapshot.integer('last_sequence')! + 1;
    expect(
      events.map((event) => event.sequence),
      Iterable<int>.generate(events.length, (index) => first + index),
    );
    expect(lab.context.connections.all, hasLength(1));
  });

  test('events of a session go only to those who opened it', () async {
    final one = await lab.connect();
    final two = await lab.connect();
    final id = await one.create();
    lab.model.says('Hello.');
    await one.restOf(await one.submit(id, 'hi'));
    // News about the list go to everybody, without the conversation.
    final news = await two.event('sessions.changed');
    expect(news.sessionId, '');
    expect(news.sequence, isNull);
    expect(two.eventsOf(id), isEmpty);
    expect('${two.frames}', isNot(contains('Hello.')));
  });

  test('what the phone does is seen too', () async {
    final client = await lab.connect();
    final id = await client.create();
    lab.model.says('From the phone.');
    await lab.phone.runtime.prompts.submit(
      PromptSubmission(sessionId: id, submissionId: 'own', text: 'hi'),
      by: Principal.owner,
    );
    final end = await client.event('message.complete');
    expect(end.payload['text'], 'From the phone.');
  });

  test('the same id of two clients means two prompts', () async {
    final one = await lab.connect();
    final guest = await lab.connect(caller: lab.guest());
    final id = await one.create();
    await guest.call('session.resume', {'session_id': id});
    lab.model
      ..says('One.')
      ..says('Two.');
    final first = await one.submit(id, 'first', id: 'p');
    final second = await guest.submit(id, 'second', id: 'p');
    expect(second['admission_id'], isNot(first['admission_id']));
    await one.endOf(first);
    await one.endOf(second);
  });

  test('news about schedules and skills reach everybody', () async {
    final client = await lab.connect();
    await lab.phone.runtime.cron.create(
      CronDraft(
        agentId: lab.phone.runtime.agents.defaultAgent.id,
        prompt: 'Water the plants',
        schedule: const RunEvery(Duration(hours: 2)),
      ),
      by: Principal.owner,
    );
    final news = await client.event('cron.changed');
    expect(news.sessionId, '');
    expect(news.sequence, isNull);
  });
}
