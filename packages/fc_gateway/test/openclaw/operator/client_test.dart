import 'package:fc_gateway/fc_gateway.dart' show PairingRequested;
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolRisk;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

/// The OpenClaw client of this project against this gateway, over a socket.
void main() {
  late Lab lab;
  late OpenClawConnection connection;
  late OpenClawOperator client;

  setUp(() async {
    lab = await Lab.open();
    connection = OpenClawConnection(
      target: GatewayTarget(
        id: 'gw',
        addresses: [GatewayAddress.parse('ws://127.0.0.1:${lab.port}')],
      ),
      identity: await identityOf(7),
      client: ClientIdentity.android(
        appVersion: '2.0.0',
        deviceName: 'Test Pixel',
        osVersion: '16',
      ),
      profile: const OperatorProfile(scopes: allScopes),
      tokens: DeviceTokenStore(MemorySecretStore()),
      credential: SharedToken(lab.key),
      timings: const ConnectionTimings(
        pairingChecks: [Duration(milliseconds: 20)],
      ),
    );
    client = OpenClawOperator(connection);
    addTearDown(connection.close);
    addTearDown(client.close);
    // A key alone does not let a new phone in; the owner has to agree.
    final pairing = lab.gateway.context.pairing;
    final news = pairing.news.listen((news) {
      if (news is! PairingRequested) return;
      pairing.approve(news.request.id, canApprove: true, canAdminister: true);
    });
    addTearDown(news.cancel);
    connection.start();
    await connection.whenReady();
  });

  Future<T> next<T extends ChatUpdate>(OpenClawChat chat) => chat.updates
      .firstWhere((update) => update is T)
      .timeout(const Duration(seconds: 5))
      .then((update) => update as T);

  test('a conversation from the first message to the reset', () async {
    final key = await client.sessions.create(label: 'Lab');
    final chat = client.sessions.open(key);
    addTearDown(chat.close);
    expect((await next<ChatLoaded>(chat)).history.messages, isEmpty);

    lab.phone.model.says(
      'Hello there, my friend.',
      reasoning: 'Be nice.',
      chunk: 6,
    );
    final updates = <ChatUpdate>[];
    chat.updates.listen(updates.add);
    final ended = next<ChatRunEnded>(chat);
    final receipt = await chat.send('hi');
    final run = (await ended).run;
    expect(run.runId, receipt.runId);
    expect(run.outcome, isNotNull);
    expect(run.thinking, ['Be nice.']);
    final pieces = updates.whereType<ChatRunText>();
    expect(pieces, isNotEmpty);
    final added = updates.whereType<ChatMessageAdded>().map((u) => u.message);
    expect(added.map((m) => m.text), ['hi', 'Hello there, my friend.']);

    final page = await client.sessions.list();
    expect(page.sessions.single.key, key);
    final loaded = next<ChatLoaded>(chat);
    await client.sessions.reset(key);
    await chat.reload();
    expect((await loaded).history.messages, isEmpty);
    expect(await client.sessions.delete(key), isTrue);
    expect(await client.sessions.describe(key), isNull);
  });

  test('a run is stopped, an approval and a question answered', () async {
    final chat = client.sessions.open('agent:default:main');
    addTearDown(chat.close);
    await next<ChatLoaded>(chat);
    final model = lab.phone.model;

    final gate = model.waits(first: 'Once');
    final stopped = next<ChatRunEnded>(chat);
    await chat.send('story');
    await gate.reached;
    expect(await chat.abort(), isTrue);
    expect((await stopped).run.text, contains('Once'));

    final tool = FakeTool('send_it', risk: ToolRisk.outbound);
    lab.phone.runtime.tools.register(tool);
    model
      ..calls('send_it', {'to': 'Ann'})
      ..says('Sent.');
    final sent = next<ChatRunEnded>(chat);
    final asked = client.approvals.changes.firstWhere((p) => p.isNotEmpty);
    await chat.send('send it');
    final request = (await asked).single;
    expect(request.command, contains('Ann'));
    await client.approvals.resolve(request, ApprovalDecision.allowOnce);
    final run = (await sent).run;
    expect(run.tools.single.name, 'send_it');
    expect(run.tools.single.output, contains('done'));
    expect(tool.calls, hasLength(1));

    model
      ..calls('clarify', {
        'questions': [
          {
            'question': 'Which?',
            'choices': ['A', 'B'],
          },
        ],
      })
      ..says('A it is.');
    final done = next<ChatRunEnded>(chat);
    final questions = client.questions.changes.firstWhere((q) => q.isNotEmpty);
    await chat.send('choose');
    final question = (await questions).single;
    await client.questions.answer(question, {
      'q1': ['A'],
    });
    await done;
    expect(client.questions.pending, isEmpty);
  });

  test('the lists of the client are understood', () async {
    expect((await client.catalog.agents()).agents, isNotEmpty);
    expect(await client.catalog.models(), isNotEmpty);
    await client.catalog.skills();
    expect(await client.cron.list(), isEmpty);
    final devices = await client.devices.devices();
    expect(devices.paired, isNotEmpty);
  });
}
