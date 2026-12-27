import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/fixtures.dart';
import 'support/setup.dart';

void main() {
  late Bench bench;
  late FakeGateway gateway;
  late OpenClawConnection connection;
  late JsonMap history;

  setUp(() async {
    bench = await Bench.create();
    gateway = bench.gateway;
    history = {'sessionKey': 'main', 'messages': <Object?>[]};
    gateway.methods.addAll({
      'sessions.messages.subscribe': (_, _) => {'subscribed': true},
      'sessions.messages.unsubscribe': (_, _) => {'subscribed': false},
      'chat.history': (_, _) => history,
      'chat.send': (p, _) => {
        'runId': p['idempotencyKey'],
        'status': 'started',
      },
    });
    connection = bench.connection();
    addTearDown(connection.close);
  });

  Future<(OpenClawChat, List<ChatUpdate>)> open([String key = 'main']) async {
    connection.start();
    final chat = SessionApi(connection).open(key);
    addTearDown(chat.close);
    final updates = <ChatUpdate>[];
    chat.updates.listen(updates.add, onError: (Object _) {});
    await settle();
    return (chat, updates);
  }

  void replay(String name) {
    for (final frame in recording(name)) {
      if (frame.str('type') == 'event') {
        gateway.peer.broadcast(frame.requireStr('event'), frame['payload']);
      }
    }
  }

  JsonMap message(String id, String role, String text, {String? key}) =>
      withoutNulls({
        'role': role,
        'content': [
          {'type': 'text', 'text': text},
        ],
        'idempotencyKey': key,
        '__openclaw': {'id': id, 'seq': 1},
      });

  group('a recorded run', () {
    test('with plain text', () async {
      final (chat, updates) = await open();
      replay('run_text.jsonl');
      await settle();

      expect(updates.first, isA<ChatLoaded>());
      final texts = updates.whereType<ChatRunText>().toList();
      // Every token is an append: the empty replacement that the gateway sends
      // before the end must not make the answer blink.
      expect(texts.map((t) => t.appended), everyElement(isNotNull));
      final ended = updates.whereType<ChatRunEnded>().single;
      expect(texts.map((t) => t.appended).join(), ended.run.text);
      expect(ended.run.text, startsWith('Mock reply to:'));
      expect(ended.run.outcome, isA<RunCompleted>());
      expect(updates.whereType<ChatMessageAdded>().map((m) => m.message.role), [
        ChatRole.user,
        ChatRole.assistant,
      ]);
      expect(chat.runs, isEmpty);
    });

    test('with reasoning, which only agent events carry', () async {
      final (_, updates) = await open();
      replay('run_thinking.jsonl');
      await settle();
      final run = updates.whereType<ChatRunEnded>().single.run;
      final thinking = updates.whereType<ChatRunThinking>();
      expect(thinking, isNotEmpty);
      expect(run.thinking.join(), thinking.map((t) => t.appended).join());
    });

    test('with a tool that needs approval', () async {
      final (_, updates) = await open();
      final waiting = <String?>[];
      updates.clear();
      for (final frame in recording('run_tool_approval.jsonl')) {
        if (frame.str('type') != 'event') continue;
        gateway.peer.broadcast(frame.requireStr('event'), frame['payload']);
        await settle(2);
        final last = updates.lastOrNull;
        if (last is ChatRunStatus) waiting.add(last.run.waitingForApprovalId);
      }
      expect(waiting.nonNulls, isNotEmpty);
      final run = updates.whereType<ChatRunEnded>().single.run;
      expect(run.waitingForApprovalId, isNull);
      final tool = run.tools.single;
      expect(tool.name, 'exec');
      expect(tool.arguments['command'], isNotEmpty);
      expect(tool.output, contains('approved-ran'));
      expect(tool.isRunning, isFalse);
      expect(tool.isError, isFalse);
      expect(run.text, 'Tool said: approved-ran');
    });

    test('that is stopped keeps what was written', () async {
      final (_, updates) = await open();
      replay('run_aborted.jsonl');
      await settle();
      final run = updates.whereType<ChatRunEnded>().single.run;
      expect(run.outcome, isA<RunAborted>());
      expect(run.text, isNotEmpty);
    });
  });

  test('other chats do not show up', () async {
    final (_, updates) = await open('agent:main:other');
    updates.clear();
    replay('run_text.jsonl');
    await settle();
    expect(updates, isEmpty);
  });

  test('an entry that arrives while loading is neither lost nor shown '
      'twice', () async {
    connection.start();
    await settle();
    late String requestId;
    gateway.methods['chat.history'] = (_, peer) {
      requestId = peer.requests.last.id;
      return noAnswer;
    };
    final (_, updates) = await open();
    for (final id in ['a', 'b']) {
      gateway.peer.broadcast('session.message', {
        'sessionKey': 'agent:main:main',
        'messageId': id,
        'message': message(id, 'user', id),
      });
    }
    await settle();
    expect(updates, isEmpty);
    gateway.peer.respond(requestId, {
      'messages': [message('a', 'user', 'a')],
    });
    await settle();
    expect(updates, [isA<ChatLoaded>(), isA<ChatMessageAdded>()]);
    expect((updates.last as ChatMessageAdded).message.id, 'b');
  });

  group('sending', () {
    test('announces the run under the key of the message', () async {
      final (chat, updates) = await open();
      final receipt = await chat.send(
        'hi',
        thinkingLevel: 'low',
        attachments: const [
          ChatAttachment(base64: 'QUJD', mimeType: 'image/png', fileName: 'a'),
        ],
      );
      await settle();
      expect(receipt.wasRepeated, isFalse);
      expect(chat.runs.single.runId, receipt.runId);
      expect(updates.last, isA<ChatRunStatus>());
      final sent = gateway.peer.paramsOf('chat.send').single;
      expect(sent['idempotencyKey'], receipt.runId);
      expect(sent['message'], 'hi');
    });

    test('is not repeated if the message had arrived', () async {
      final (chat, _) = await open();
      gateway.methods['chat.send'] = (p, peer) {
        history = {
          'messages': [
            message('m', 'user', 'hi', key: '${p['idempotencyKey']}:user'),
          ],
        };
        peer.close(1006);
        return noAnswer;
      };
      final sending = chat.send('hi');
      await bench.time.advance(const Duration(seconds: 1));
      final receipt = await sending;
      expect(receipt.wasRepeated, isTrue);
      expect(gateway.peers, hasLength(2));
      expect(gateway.peer.paramsOf('chat.send'), isEmpty);
    });

    test('is repeated with the same key if it had not', () async {
      final (chat, _) = await open();
      final keys = <Object?>[];
      gateway.methods['chat.send'] = (p, peer) {
        keys.add(p['idempotencyKey']);
        if (keys.length == 1) {
          peer.close(1012);
          return noAnswer;
        }
        return {'runId': p['idempotencyKey'], 'status': 'started'};
      };
      final sending = chat.send('hi');
      await bench.time.advance(const Duration(seconds: 1));
      await sending;
      expect(keys, hasLength(2));
      expect(keys.toSet(), hasLength(1));
    });

    test('is repeated while the gateway is still busy taking it', () async {
      final (chat, _) = await open();
      final keys = <Object?>[];
      gateway.methods['chat.send'] = (p, peer) {
        keys.add(p['idempotencyKey']);
        return switch (keys.length) {
          // The first answer never comes.
          1 => noAnswer,
          2 || 3 => throw const Refusal(
            'UNAVAILABLE',
            'Chat input is being admitted; retry the same request.',
            retryable: true,
          ),
          _ => {'runId': p['idempotencyKey'], 'status': 'in_flight'},
        };
      };
      final sending = chat.send('hi');
      await bench.time.advance(const Duration(seconds: 32));
      final receipt = await sending;
      expect(receipt.wasRepeated, isTrue);
      expect(keys, hasLength(4));
      expect(keys.toSet(), hasLength(1));
    });

    test('names the reason if the gateway stays busy', () async {
      final (chat, _) = await open();
      gateway.methods['chat.send'] = (_, _) => throw const Refusal(
        'UNAVAILABLE',
        'The session is busy',
        retryable: true,
        retryAfterMs: 1000,
      );
      Object? problem;
      final sending = chat
          .send('hi')
          .then<void>((_) {}, onError: (Object error) => problem = error);
      await bench.time.advance(const Duration(seconds: 29));
      expect(problem, isNull);
      await bench.time.advance(const Duration(seconds: 1));
      await sending;
      expect(problem, isA<GatewayRejected>());
    });

    test('a refusal is final', () async {
      final (chat, _) = await open();
      gateway.methods['chat.send'] = (_, _) =>
          throw const Refusal('INVALID_REQUEST', 'message too large');
      await expectLater(chat.send('hi'), throwsA(isA<GatewayRejected>()));
      expect(gateway.peer.paramsOf('chat.send'), hasLength(1));
      expect(chat.runs, isEmpty);
    });

    test('a message known already does not start a run on screen', () async {
      final (chat, _) = await open();
      gateway.methods['chat.send'] = (p, _) => {
        'runId': p['idempotencyKey'],
        'status': 'in_flight',
      };
      final receipt = await chat.send('hi', idempotencyKey: 'k');
      expect(receipt.wasRepeated, isTrue);
      expect(chat.runs, isEmpty);
    });
  });

  group('a message that had arrived', () {
    for (final status in ['ok', 'error', 'aborted']) {
      test('and whose run is over with "$status" starts none', () async {
        final (chat, updates) = await open();
        gateway.methods['chat.send'] = (p, _) => {
          'runId': p['idempotencyKey'],
          'status': status,
        };
        final receipt = await chat.send('hi', idempotencyKey: 'k');
        await settle();
        expect(receipt.wasRepeated, isTrue);
        expect(chat.runs, isEmpty);
        expect(updates.whereType<ChatRunUpdate>(), isEmpty);
      });
    }

    test('is told apart from one that had to be sent again', () async {
      final (chat, _) = await open();
      var isLost = true;
      gateway.methods['chat.send'] = (p, peer) {
        if (isLost) {
          isLost = false;
          peer.close(1006);
          return noAnswer;
        }
        return {'runId': p['idempotencyKey'], 'status': 'started'};
      };
      final sending = chat.send('hi');
      await bench.time.advance(const Duration(seconds: 1));
      expect((await sending).wasRepeated, isFalse);
    });
  });

  group('a run', () {
    void agent(String stream, JsonMap data, {String run = 'r'}) =>
        gateway.peer.broadcast('agent', {
          'runId': run,
          'sessionKey': 'agent:main:main',
          'stream': stream,
          'data': data,
        });

    test('that is over is not brought back by its last events', () async {
      final (chat, updates) = await open();
      agent('lifecycle', {'phase': 'finishing'});
      agent('lifecycle', {'phase': 'end'});
      agent('lifecycle', {'phase': 'approval-resolved'});
      await settle();
      expect(chat.runs, isEmpty);
      expect(updates.whereType<ChatRunUpdate>(), isEmpty);
    });

    test('joined in the middle shows all of its reasoning', () async {
      final (chat, updates) = await open();
      agent('thinking', {'text': 'one two', 'delta': ' two'});
      await settle();
      final joined = updates.last as ChatRunThinking;
      expect(joined.appended, isNull);
      expect(chat.runs.single.thinking, ['one two']);
      agent('thinking', {'text': 'one two three', 'delta': ' three'});
      await settle();
      expect((updates.last as ChatRunThinking).appended, ' three');
      // Two events were merged by the gateway.
      agent('thinking', {'text': 'one two three four five', 'delta': ' five'});
      await settle();
      expect((updates.last as ChatRunThinking).appended, ' four five');
      expect(chat.runs.single.thinking, ['one two three four five']);
    });

    test('forgets what its last stage said', () async {
      final (chat, _) = await open();
      final at = bench.time.clock.now().millisecondsSinceEpoch + 5000;
      agent('run_status', {
        'phase': 'retrying',
        'message': 'The provider is busy',
        'retryAt': at,
      });
      await settle();
      final run = chat.runs.single;
      expect(run.phaseMessage, 'The provider is busy');
      expect(run.retryAt, isNotNull);
      gateway.peer.broadcast('chat', {
        'runId': 'r',
        'sessionKey': 'agent:main:main',
        'state': 'status',
        'phase': 'waiting_for_model',
      });
      await settle();
      expect(run.phase, 'waiting_for_model');
      expect(run.phaseMessage, isNull);
      expect(run.retryAt, isNull);
    });

    test('taken up again shows what happened meanwhile', () async {
      final (chat, updates) = await open();
      agent('lifecycle', {'phase': 'waiting-approval', 'approvalId': 'a'});
      agent('tool', {'phase': 'start', 'toolCallId': 't', 'name': 'exec'});
      await settle();
      expect(chat.runs.single.waitingForApprovalId, 'a');
      history = {
        'messages': <Object?>[],
        'inFlightRun': {
          'runId': 'r',
          'text': 'Done',
          'events': [
            {
              'runId': 'r',
              'stream': 'tool',
              'data': {
                'phase': 'result',
                'toolCallId': 't',
                'name': 'exec',
                'result': 'ok',
              },
            },
            {
              'runId': 'r',
              'stream': 'tool',
              'data': {'phase': 'start', 'toolCallId': 'u', 'name': 'read'},
            },
          ],
        },
      };
      updates.clear();
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      final run = chat.runs.single;
      expect(run.waitingForApprovalId, isNull);
      expect(
        [for (final t in run.tools) (t.name, t.isRunning)],
        [('exec', false), ('read', true)],
      );
      expect(updates.whereType<ChatRunTool>().map((u) => u.tool.callId), [
        't',
        'u',
      ]);
    });
  });

  group('after an interruption', () {
    test('a run that goes on takes up its text', () async {
      final (chat, updates) = await open();
      final receipt = await chat.send('hi');
      gateway.peer.broadcast('chat', {
        'runId': receipt.runId,
        'sessionKey': 'agent:main:main',
        'state': 'delta',
        'deltaText': 'one',
      });
      history = {
        'messages': <Object?>[],
        'inFlightRun': {'runId': receipt.runId, 'text': 'one two'},
      };
      await settle();
      updates.clear();
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));

      expect(updates.first, isA<ChatLoaded>());
      expect(chat.runs.single.text, 'one two');
      gateway.peer.broadcast('chat', {
        'runId': receipt.runId,
        'sessionKey': 'agent:main:main',
        'state': 'delta',
        'deltaText': ' three',
      });
      await settle();
      expect(chat.runs.single.text, 'one two three');
      expect((updates.last as ChatRunText).appended, ' three');
    });

    test('a run that is over is taken off the screen', () async {
      final (chat, updates) = await open();
      await chat.send('hi');
      await gateway.peer.close(1006);
      await bench.time.advance(const Duration(seconds: 1));
      expect(chat.runs, isEmpty);
      final ended = updates.whereType<ChatRunEnded>().single;
      expect(ended.run.outcome, isA<RunSettledUnseen>());
    });

    test('a gap in the events loads the chat again', () async {
      final (_, updates) = await open();
      gateway.peer.broadcast('presence', const <String, Object?>{});
      await settle();
      expect(updates.whereType<ChatLoaded>(), hasLength(1));
      gateway.peer.broadcast('presence', const <String, Object?>{}, skip: 3);
      await bench.time.advance(const Duration(seconds: 1));
      expect(updates.whereType<ChatLoaded>(), hasLength(2));
    });
  });

  test('aborting names the run', () async {
    gateway.methods['chat.abort'] = (p, _) => {'ok': true, 'aborted': true};
    final (chat, _) = await open();
    expect(await chat.abort(runId: 'r'), isTrue);
    expect(gateway.peer.paramsOf('chat.abort').single, {
      'sessionKey': 'main',
      'runId': 'r',
    });
  });

  test('closing ends the subscription on the gateway', () async {
    final (chat, _) = await open();
    await chat.close();
    await settle();
    expect(
      gateway.peer.paramsOf('sessions.messages.unsubscribe'),
      hasLength(1),
    );
    gateway.peer.broadcast('session.message', const <String, Object?>{});
    await settle();
  });

  test('closing one of two views of a chat leaves the other alone', () async {
    connection.start();
    final sessions = SessionApi(connection);
    final first = sessions.open('main');
    final second = sessions.open('agent:main:main');
    await settle();
    await first.close();
    await settle();
    List<JsonMap> ended() =>
        gateway.peer.paramsOf('sessions.messages.unsubscribe');
    expect(ended(), isEmpty);
    await second.close();
    await settle();
    expect(ended(), hasLength(1));
  });

  test('closing does not wait for the gateway', () async {
    final (chat, _) = await open();
    gateway.methods['sessions.messages.unsubscribe'] = (_, _) => noAnswer;
    await chat.close().timeout(const Duration(milliseconds: 50));
  });
}
