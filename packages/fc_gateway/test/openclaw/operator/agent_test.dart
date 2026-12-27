import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late ScriptedModel model;
  late Wire wire;

  setUp(() async {
    lab = await Lab.open();
    model = lab.phone.model;
    wire = await lab.operator();
  });

  /// The last of the two answers to an `agent` request.
  Future<JsonMap> outcome(JsonMap first) => wire.frame(
    (f) => f['type'] == 'res' && f['id'] == first['id'] && !identical(f, first),
  );

  Map<String, Object?> run(
    String id, [
    Map<String, Object?> extra = const {},
  ]) => {'message': 'do it', 'idempotencyKey': id, ...extra};

  group('agent', () {
    test('answers when it starts and when it is done', () async {
      model.says('Done it.');
      final first = await wire.ask('agent', run('a1'));
      expect(first['payload'], {
        'runId': 'a1',
        'sessionKey': 'agent:default:main',
        'agentId': 'default',
        'status': 'accepted',
        'acceptedAt': isA<int>(),
      });
      final last = (await outcome(first))['payload']! as JsonMap;
      expect(last['status'], 'ok');
      expect(last['summary'], 'completed');
      final result = last['result']! as JsonMap;
      expect(result['payloads'], [
        {'text': 'Done it.', 'mediaUrl': null},
      ]);
      expect(
        (result['meta']! as JsonMap)['agentMeta'],
        allOf(
          containsPair('provider', 'fake'),
          containsPair('contextTokens', 128000),
        ),
      );
    });

    test('uses another chat, model and instructions', () async {
      model.says('Ok.');
      final first = await wire.ask(
        'agent',
        run('a1', {
          'sessionKey': 'agent:default:job',
          'model': 'fake/other',
          'extraSystemPrompt': 'Speak like a pirate.',
          'timeout': 600,
          'lane': 'x',
        }),
      );
      await outcome(first);
      final request = model.requests.first;
      expect(request.models.first, const ModelRef('fake', 'other'));
      expect(request.messages.map((m) => m.text).join(), contains('pirate'));
      expect(
        lab.phone.runtime.sessions.findByKey('agent:default:job'),
        isNotNull,
      );
      final error = await wire.refusal('agent', run('a2', {'cwd': '/'}));
      expect(error['message'], 'cwd is not supported');
    });

    test('goes on in a chat named by a program', () async {
      model
        ..says('One.')
        ..says('Two.');
      final named = {'sessionId': 'build-7', 'createSessionIfMissing': true};
      final one = await wire.ask('agent', run('a1', named));
      expect(
        one['payload'],
        containsPair('sessionKey', 'agent:default:explicit:build-7'),
      );
      final end = (await outcome(one))['payload']! as JsonMap;
      await outcome(await wire.ask('agent', run('a2', named)));
      expect(model.requests.last.messages.map((m) => m.text), contains('One.'));
      final meta = (end['result']! as JsonMap)['meta']! as JsonMap;
      final id = (meta['agentMeta']! as JsonMap)['sessionId'];
      final three = await wire.ask('agent', run('a3', {'sessionId': id}));
      expect(
        three['payload'],
        containsPair('sessionKey', 'agent:default:explicit:build-7'),
      );
      final error = await wire.refusal('agent', run('a4', {'sessionId': 'no'}));
      expect(error['message'], 'No session found: no');
    });

    test('says when it failed or was stopped', () async {
      model.fails(LlmFailure.contextOverflow);
      final failed = await wire.ask('agent', run('a1'));
      final error = await outcome(failed);
      expect(error['ok'], isFalse);
      expect(error['error'], containsPair('code', 'UNAVAILABLE'));

      final gate = model.waits();
      final stopped = await wire.ask('agent', run('a2'));
      await gate.reached;
      await wire.call('chat.abort', {'sessionKey': 'main'});
      final end = (await outcome(stopped))['payload']! as JsonMap;
      expect(end, containsPair('status', 'timeout'));
      expect(end, containsPair('summary', 'aborted'));
    });
  });

  group('agent.wait', () {
    test('waits for the end, or for as long as it was told', () async {
      final gate = model.waits();
      await wire.ask('agent', run('a1'));
      await gate.reached;
      expect(await wire.call('agent.wait', {'runId': 'a1', 'timeoutMs': 10}), {
        'runId': 'a1',
        'status': 'timeout',
      });
      final waiting = wire.call('agent.wait', {'runId': 'a1'});
      gate.open();
      final end = await waiting;
      expect(end, containsPair('status', 'ok'));
      expect(
        end['endedAt']! as int,
        greaterThanOrEqualTo(end['startedAt']! as int),
      );
      // Later it is still known.
      expect(await wire.call('agent.wait', {'runId': 'a1'}), end);
      expect(await wire.call('agent.wait', {'runId': 'none', 'timeoutMs': 1}), {
        'runId': 'none',
        'status': 'timeout',
      });
    });

    test('knows the outcome of a run nobody watched', () async {
      final gate = model.waits();
      await wire.ask('agent', run('a1'));
      await gate.reached;
      await wire.close();
      await wire.closed;
      gate.open();
      await lab.phone.runtime.events.firstWhere((e) => e is TurnCompleted);
      final back = await lab.operator();
      final end = await back.call('agent.wait', {
        'runId': 'a1',
        'timeoutMs': 1,
      });
      expect(end, {'runId': 'a1', 'status': 'ok'});
    });
  });

  group('send', () {
    late FakeChannels channels;

    setUp(() {
      channels = FakeChannels();
      lab.phone.runtime.attachChannels(channels);
    });

    Map<String, Object?> text(
      String id, [
      Map<String, Object?> extra = const {},
    ]) => {'to': '42', 'message': 'Hi', 'idempotencyKey': id, ...extra};

    test('writes to a chat once', () async {
      final reply = await wire.call(
        'send',
        text('s1', {'channel': 'telegram'}),
      );
      expect(reply, {
        'runId': 's1',
        'messageId': '1',
        'channel': 'telegram',
        'chatId': '42',
      });
      expect(await wire.call('send', text('s1')), reply);
      expect(channels.sent, hasLength(1));
      expect(channels.sent.single.target.chatId, '42');
    });

    test('says what is wrong', () async {
      final unknown = await wire.refusal(
        'send',
        text('s1', {'channel': 'fax'}),
      );
      expect(unknown['message'], 'unsupported channel: fax');
      channels.onSend = (_, _) async => const SendDeferred('busy: secret');
      final busy = await wire.refusal('send', text('s2'));
      expect(busy['retryable'], isTrue);
      expect(busy['message'], isNot(contains('secret')));
      channels.onSend = (_, _) async => const SendSucceeded(['7']);
      expect(
        await wire.call('send', text('s2')),
        containsPair('messageId', '7'),
      );
      channels.isOnline = false;
      final off = await wire.refusal(
        'send',
        text('s3', {'channel': 'telegram'}),
      );
      expect(off['code'], 'UNAVAILABLE');
    });
  });
}
