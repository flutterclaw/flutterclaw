import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

/// Clients that do not know which agent is the default one ask for `main`.
void main() {
  late Lab lab;
  late Wire wire;

  setUp(() async {
    lab = await Lab.open();
    wire = await lab.operator();
  });

  Future<String> say(JsonMap to, String id) async {
    lab.phone.model.says('Hello');
    await wire.call('chat.send', {
      ...to,
      'message': 'Hi',
      'idempotencyKey': id,
    });
    final end = await wire.event(
      'chat',
      (p) => p['runId'] == id && p['state'] == 'final',
    );
    return end['sessionKey']! as String;
  }

  test('"main" is the default agent', () async {
    expect((await wire.call('agents.list'))['defaultId'], 'default');
    const own = 'agent:default:main';
    expect(await say({'sessionKey': 'main'}, 'r1'), own);
    expect(await say({'sessionKey': 'agent:main:main'}, 'r2'), own);
    expect(
      await say({'sessionKey': 'agent:default:main', 'agentId': 'main'}, 'r3'),
      own,
    );
    final list = await wire.call('sessions.list', {'agentId': 'main'});
    expect(list['totalCount'], 1);
    for (final (method, params) in [
      ('agent.identity.get', {'agentId': 'main'}),
      ('agent.identity.get', {'sessionKey': 'agent:main:main'}),
      ('skills.status', {'agentId': 'main'}),
      ('chat.metadata', {'agentId': 'main'}),
      ('tools.catalog', {'agentId': 'main'}),
    ]) {
      final answer = await wire.call(method, params);
      if (answer['agentId'] case final id?) expect(id, 'default');
    }
  });

  test('an agent with this id comes first', () async {
    await lab.phone.runtime.agents.create(
      const AgentDraft(name: 'Main', id: 'main'),
    );
    expect(
      await say({'sessionKey': 'agent:main:main'}, 'r1'),
      'agent:main:main',
    );
    expect(await say({'sessionKey': 'main'}, 'r2'), 'agent:default:main');
  });

  test('other unknown agents stay unknown', () async {
    for (final (method, params) in [
      ('chat.history', {'sessionKey': 'agent:ghost:main'}),
      ('skills.status', {'agentId': 'ghost'}),
      ('chat.metadata', {'agentId': 'ghost'}),
    ]) {
      final refused = await wire.refusal(method, params);
      expect('${refused['message']}'.toLowerCase(), contains('agent'));
    }
    final mismatch = await wire.refusal('chat.history', {
      'sessionKey': 'agent:main:main',
      'agentId': 'ghost',
    });
    expect(mismatch['message'], contains('does not match'));
  });
}
