import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'openclaw/openclaw_lab.dart' as openclaw;
import 'support/hermes_lab.dart' as hermes;

/// "Always" for a message covers one recipient, whichever client says it.
void main() {
  /// Writes to Ana, to Ana again, and to Ben, each in a turn of its own.
  void write(ScriptedModel model) {
    for (final (target, text) in const [
      ('telegram:7', 'Hi'),
      ('telegram:7', 'Still there?'),
      ('telegram:8', 'Hello'),
    ]) {
      model
        ..calls('send_message', {'target': target, 'message': text})
        ..says('Sent.');
    }
  }

  List<String> sentTo(FakeChannels channels) => [
    for (final message in channels.sent)
      '${message.target.chatId}: ${message.text}',
  ];

  void expectOneRule(ClawRuntime runtime) {
    final rule = runtime.tools.rules().single;
    expect(rule.toolName, 'send_message');
    expect(
      (rule.scope, rule.label),
      ('telegram:7', 'sending messages to telegram:7'),
    );
  }

  test('a Hermes client', () async {
    final lab = await hermes.Lab.open();
    final channels = FakeChannels();
    lab.phone.runtime.attachChannels(channels);
    write(lab.model);
    final talk = await lab.connect();
    final id = await talk.create();

    final first = await talk.submit(id, 'Greet Ana');
    final asked = await talk.event('approval.request');
    expect(asked.payload['covers'], 'sending messages to telegram:7');
    expect(asked.payload.object('effect')!['recipients'], [
      contains('telegram:7'),
    ]);
    expect(channels.sent, isEmpty);
    await talk.call('approval.respond', {
      'session_id': id,
      'execution_generation': asked.payload['execution_generation'],
      'prompt_id': asked.payload['prompt_id'],
      'choice': 'always',
    });
    await talk.endOf(first);
    expectOneRule(lab.phone.runtime);

    await talk.endOf(await talk.submit(id, 'Ask Ana again'));
    await lab.phone.until(() => channels.sent.length == 2);
    expect(sentTo(channels), ['7: Hi', '7: Still there?']);

    await talk.submit(id, 'Greet Ben');
    final again = await talk.event('approval.request', skip: 1);
    expect(again.payload['covers'], 'sending messages to telegram:8');
    expect(channels.sent, hasLength(2));
  });

  test('an OpenClaw client', () async {
    final lab = await openclaw.Lab.open();
    final channels = FakeChannels();
    final runtime = lab.phone.runtime;
    runtime.attachChannels(channels);
    write(lab.phone.model);
    final wire = await lab.operator();
    Future<void> say(String text, String run) => wire.call('chat.send', {
      'sessionKey': 'main',
      'message': text,
      'idempotencyKey': run,
    });
    Future<JsonMap> endOf(String run) =>
        wire.event('chat', (p) => p['runId'] == run && p['state'] == 'final');

    await say('Greet Ana', 'r1');
    final asked = await wire.event('exec.approval.requested');
    expect(
      asked.object('request')!['warningText'],
      endsWith('“Always” also allows: sending messages to telegram:7'),
    );
    expect(channels.sent, isEmpty);
    await wire.call('exec.approval.resolve', {
      'id': asked['id'],
      'decision': 'allow-always',
    });
    await endOf('r1');
    expectOneRule(runtime);

    await say('Ask Ana again', 'r2');
    await endOf('r2');
    await lab.phone.until(() => channels.sent.length == 2);
    expect(sentTo(channels), ['7: Hi', '7: Still there?']);

    await say('Greet Ben', 'r3');
    final again = await wire.event(
      'exec.approval.requested',
      (p) => p['id'] != asked['id'],
    );
    expect(
      again.object('request')!['warningText'],
      endsWith('“Always” also allows: sending messages to telegram:8'),
    );
    expect(channels.sent, hasLength(2));
  });
}
