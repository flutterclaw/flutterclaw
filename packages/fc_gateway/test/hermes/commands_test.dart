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

  Future<JsonMap> exec(String command) =>
      client.call('slash.exec', {'session_id': id, 'command': command});

  test('a command that answers', () async {
    final help = await exec('/help');
    expect(help['type'], 'exec');
    expect(help['output'], contains('/model'));
    expect(await exec('title Trip to Rome'), containsPair('type', 'exec'));
    expect(lab.phone.runtime.sessions.find(id)!.title, 'Trip to Rome');
    final same = await client.call('command.dispatch', {
      'session_id': id,
      'name': 'title',
      'arg': 'Trip to Paris',
    });
    expect(same['type'], 'exec');
    expect(lab.phone.runtime.sessions.find(id)!.title, 'Trip to Paris');
  });

  test('a command that becomes a prompt', () async {
    lab.model
      ..says('One.')
      ..says('Two.');
    await client.restOf(await client.submit(id, 'Tell me'));
    final retry = await exec('/retry');
    expect(retry['type'], 'send');
    expect(retry['message'], contains('Tell me'));
    // The client sends it.
    expect(lab.model.requests, hasLength(1));
  });

  test('a stop overtakes what runs', () async {
    lab.model.hangs(first: 'I');
    final receipt = await client.submit(id, 'one');
    await client.event('message.delta');
    await exec('/stop');
    expect((await client.endOf(receipt)).payload['outcome'], 'cancelled');
  });

  test('what does not exist is refused', () async {
    for (final command in ['/fly', '/../etc', '/help\u0000']) {
      final refused = await client.refusalOf('slash.exec', {
        'session_id': id,
        'command': command,
      });
      expect(refused.code, 4001, reason: command);
    }
    final empty = await client.refusalOf('slash.exec', {
      'session_id': id,
      'command': ' / ',
    });
    expect(empty.reason, 'invalid_params');
    final elsewhere = await client.refusalOf('command.dispatch', {
      'name': 'help',
    });
    expect(elsewhere.reason, 'not_found');
    expect(
      await client.call('command.observe', {'session_id': id, 'name': 'help'}),
      {'queued': false},
    );
  });

  test('a guest who may not administer cannot change the agent', () async {
    final guest = await lab.connect(caller: lab.guest(canApprove: false));
    await guest.call('session.resume', {'session_id': id});
    final answer = await guest
        .call('slash.exec', {'session_id': id, 'command': '/yolo on'})
        .then<Object?>((answer) => answer, onError: (Object error) => error);
    expect(
      lab.phone.runtime.agents.defaultAgent.approvalMode.name,
      isNot('off'),
      reason: '$answer',
    );
  });
}
