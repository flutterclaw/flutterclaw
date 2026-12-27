import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_time.dart';
import 'support/fixtures.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

/// Plays the frames of a recorded run of [runId] through the gateway, keeping
/// the transcript of the fake up to date the way the real one does.
Future<void> play(
  Rig rig,
  List<JsonMap> frames, {
  required String runId,
  required String as,
}) async {
  final transcript = rig.transcripts[key] ??= [];
  for (final frame in frames) {
    final name = frame.str('event');
    if (name == null) continue;
    final payload = _renamed(frame.requireObject('payload'), runId, as);
    if (name == 'session.message') {
      final message = payload.requireObject('message');
      transcript.add({
        ...message,
        '__openclaw': {
          'id': payload['messageId'],
          'seq': payload['messageSeq'],
          ...?message.object('__openclaw'),
        },
      });
    }
    await rig.event(name, payload);
  }
}

JsonMap _renamed(JsonMap payload, String from, String to) {
  Object? walk(Object? value) => switch (value) {
    final Map<String, Object?> map => {
      for (final e in map.entries) e.key: walk(e.value),
    },
    final List<Object?> list => [for (final item in list) walk(item)],
    final String text => text.replaceAll(from, to),
    _ => value,
  };
  return walk(payload)! as JsonMap;
}

String runIdOf(List<JsonMap> frames) => frames
    .map((f) => asJsonMap(f['payload']))
    .firstWhere((p) => p?.text('runId') != null)!
    .requireStr('runId');

void main() {
  late Rig rig;

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = {
      'key': key,
      'sessionId': 'session-1',
      'agentId': 'main',
      'displayName': 'Main',
      'updatedAt': 1798327276000,
      'model': 'mock-1',
      'modelProvider': 'mock',
    };
    await rig.signIn();
  });

  Future<ChatHandle> open() async {
    final chat = rig.machine.openChat('main', key);
    await rig.until(
      () => chat.timeline.value.state == TimelineState.current,
      'history',
    );
    await settle();
    return chat;
  }

  group('a run that is watched', () {
    test('looks like the same run loaded again', () async {
      final chat = await open();
      final frames = recording('run_text.jsonl');
      final recorded = runIdOf(frames);
      final id = chat.send(const ChatMessage(text: 'hello'));
      expect(chat.timeline.value.items.single.id, id);
      await rig.until(() => rig.requests('chat.send').isNotEmpty, 'chat.send');
      await settle();
      final run = id.substring(2);
      await play(rig, frames, runId: recorded, as: run);
      await settle();
      final live = shown(chat.timeline.value);
      expect(chat.timeline.value.items.map((i) => i.id), [id, 'r:$run']);
      chat.close();

      final again = rig.machine.openChat('main', key);
      await rig.until(
        () => again.timeline.value.state == TimelineState.current,
      );
      await settle();
      expect(shown(again.timeline.value), live);
    });

    test('changes the timeline only when something appears or ends', () async {
      final chat = await open();
      final frames = recording('run_text.jsonl');
      final recorded = runIdOf(frames);
      var timelines = 0;
      final words = <String>[];
      chat.timeline.changes.listen((timeline) {
        timelines++;
        for (final item in timeline.items.whereType<AgentReply>()) {
          if (item.live != null && words.isEmpty) {
            words.add(item.live!.text);
            item.live!.changes.listen((_) => words.add(item.live!.text));
          }
        }
      });
      await play(rig, frames, runId: recorded, as: 'r1');
      await settle();
      expect(words.length, greaterThan(2), reason: 'the text grows');
      // The user message, the work, the live reply, its end and the end of the
      // run; never one per word.
      expect(timelines, lessThanOrEqualTo(6));
    });

    test('keeps unchanged items identical', () async {
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'earlier',
          'idempotencyKey': 'old:user',
          '__openclaw': {'id': 'a', 'seq': 1},
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'yes'},
          ],
          'stopReason': 'stop',
          '__openclaw': {'id': 'b', 'seq': 2, 'runId': 'old'},
        },
      ];
      final chat = await open();
      final before = chat.timeline.value.items;
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'c',
        'messageSeq': 3,
        'message': {
          'role': 'user',
          'content': 'more',
          'idempotencyKey': 'next:user',
        },
      });
      final after = chat.timeline.value.items;
      expect(after.length, 3);
      expect(identical(after[0], before[0]), isTrue);
      expect(identical(after[1], before[1]), isTrue);
      await rig.event('health', {'ok': true});
      expect(identical(chat.timeline.value.items, after), isTrue);
    });

    test('shows reasoning before the answer, live and loaded', () async {
      final chat = await open();
      final frames = recording('run_thinking.jsonl');
      final recorded = runIdOf(frames);
      await play(rig, frames, runId: recorded, as: 'r2');
      await settle(30);
      final ids = [for (final item in chat.timeline.value.items) item.id];
      expect(ids, contains('w:r2'));
      final work = chat.timeline.value.items.whereType<Work>().single;
      expect(work.isRunning, isFalse);
      final thought = work.entries.single as Thought;
      expect(thought.id, 'th:r2:0');
      expect(thought.text, contains('First I weigh'));
      final live = shown(chat.timeline.value);
      chat.close();
      final again = await open();
      expect(shown(again.timeline.value), live);
    });

    test('marks a stopped answer', () async {
      final chat = await open();
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'u',
        'messageSeq': 1,
        'message': {
          'role': 'user',
          'content': 'go',
          'idempotencyKey': 'r3:user',
        },
      });
      await rig.event('chat', {
        'runId': 'r3',
        'sessionKey': key,
        'seq': 1,
        'state': 'delta',
        'deltaText': 'half an ans',
      });
      expect(
        chat.timeline.value.items.whereType<AgentReply>().single.isLive,
        isTrue,
      );
      await rig.event('chat', {
        'runId': 'r3',
        'sessionKey': key,
        'seq': 2,
        'state': 'aborted',
      });
      final reply = chat.timeline.value.items.whereType<AgentReply>().single;
      expect(reply.end, ReplyEnd.stopped);
      expect(reply.text, 'half an ans');
      expect(reply.id, 'r:r3');
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'p',
        'messageSeq': 2,
        'message': {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'half an ans'},
          ],
          'model': 'gateway-injected',
          'provider': 'openclaw',
          'stopReason': 'stop',
          'idempotencyKey': 'r3:assistant',
          '__openclaw': {'runId': 'r3'},
        },
      });
      final kept = chat.timeline.value.items.whereType<AgentReply>().single;
      expect(kept.end, ReplyEnd.stopped);
      expect(kept.id, 'r:r3');
    });

    test('says why it failed and remembers that', () async {
      final chat = await open();
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'u',
        'messageSeq': 1,
        'message': {
          'role': 'user',
          'content': 'go',
          'idempotencyKey': 'r4:user',
        },
      });
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'go',
          'idempotencyKey': 'r4:user',
          '__openclaw': {'id': 'u', 'seq': 1},
        },
      ];
      await rig.event('chat', {
        'runId': 'r4',
        'sessionKey': key,
        'seq': 1,
        'state': 'error',
        'errorMessage': 'No API key found for provider anthropic',
        'errorKind': 'unknown',
      });
      await settle(30);
      final failure = chat.timeline.value.items.whereType<ChatFailure>().single;
      expect(failure.id, 'f:r4');
      expect(failure.kind, FailureKind.noAccount);
      expect(failure.canRetry, isTrue);
      chat.close();
      final again = await open();
      expect(
        again.timeline.value.items.whereType<ChatFailure>().single.kind,
        FailureKind.noAccount,
      );
    });
  });

  group('a turn with a tool', () {
    JsonMap row(String id, int seq, JsonMap message) => {
      'sessionKey': key,
      'messageId': id,
      'messageSeq': seq,
      'message': message,
    };

    final call = <String, Object?>{
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': 'Let me look.'},
        {
          'type': 'toolCall',
          'id': 'call-1',
          'name': 'exec',
          'arguments': {'command': 'ls'},
        },
      ],
      'stopReason': 'toolUse',
      '__openclaw': {'runId': 'r5'},
    };

    test('has the same work live and loaded', () async {
      final chat = await open();
      await rig.event(
        'session.message',
        row('u', 1, {
          'role': 'user',
          'content': 'list',
          'idempotencyKey': 'r5:user',
          'timestamp': 1000,
        }),
      );
      await rig.event('chat', {
        'runId': 'r5',
        'sessionKey': key,
        'seq': 1,
        'state': 'delta',
        'deltaText': 'Let me look.',
      });
      await rig.event('agent', {
        'runId': 'r5',
        'sessionKey': key,
        'stream': 'tool',
        'seq': 2,
        'data': {
          'phase': 'start',
          'name': 'exec',
          'toolCallId': 'call-1',
          'args': {'command': 'ls'},
        },
      });
      // The words move into the work; nothing is lost while the row is on its
      // way.
      expect(
        shown(chat.timeline.value).last,
        contains('i:r5:0 "Let me look."'),
      );
      expect(chat.timeline.value.items.whereType<AgentReply>(), isEmpty);
      await rig.event('session.message', row('a', 2, call));
      final running = chat.timeline.value.items.whereType<Work>().single;
      expect(running.entries.map(describeEntry), [
        'i:r5:0 "Let me look."',
        't:call-1 exec running',
      ]);
      await rig.event('agent', {
        'runId': 'r5',
        'sessionKey': key,
        'stream': 'tool',
        'seq': 3,
        'data': {
          'phase': 'result',
          'name': 'exec',
          'toolCallId': 'call-1',
          'result': {
            'content': [
              {'type': 'text', 'text': 'one\ntwo\n'},
            ],
          },
        },
      });
      final done = <String, Object?>{
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': 'Two files.'},
        ],
        'stopReason': 'stop',
        'timestamp': 5000,
        '__openclaw': {'runId': 'r5'},
      };
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'list',
          'idempotencyKey': 'r5:user',
          'timestamp': 1000,
          '__openclaw': {'id': 'u', 'seq': 1},
        },
        {
          ...call,
          '__openclaw': {'id': 'a', 'seq': 2, 'runId': 'r5'},
        },
        {
          'role': 'toolResult',
          'toolCallId': 'call-1',
          'content': [
            {'type': 'text', 'text': 'one\ntwo\n'},
          ],
          '__openclaw': {'id': 't', 'seq': 3, 'runId': 'r5'},
        },
        {
          ...done,
          '__openclaw': {'id': 'z', 'seq': 4, 'runId': 'r5'},
        },
      ];
      await rig.event('session.message', row('z', 4, done));
      await rig.event('chat', {
        'runId': 'r5',
        'sessionKey': key,
        'seq': 4,
        'state': 'final',
        'stopReason': 'stop',
      });
      await settle(30);
      expect(shown(chat.timeline.value), [
        'u:r5 "list" Sent',
        'w:r5 over [i:r5:0 "Let me look."; t:call-1 exec done =one\ntwo]',
        'r:r5 "Two files." complete',
      ]);
      final work = chat.timeline.value.items[1] as Work;
      expect(work.duration, const Duration(seconds: 4));
      final live = shown(chat.timeline.value);
      chat.close();
      final again = await open();
      expect(shown(again.timeline.value), live);
    });

    test('keeps a steering message inside its run', () async {
      final chat = await open();
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'go',
          'idempotencyKey': 'r6:user',
          '__openclaw': {'id': '1', 'seq': 1},
        },
        {
          ...call,
          '__openclaw': {'id': '2', 'seq': 2, 'runId': 'r6'},
        },
        {
          'role': 'user',
          'content': 'also b',
          'idempotencyKey': 's1:user',
          '__openclaw': {'id': '3', 'seq': 3},
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Both done.'},
          ],
          'stopReason': 'stop',
          '__openclaw': {'id': '4', 'seq': 4, 'runId': 'r6'},
        },
      ];
      chat.retry();
      await settle(30);
      expect(chat.timeline.value.items.map((i) => i.id), [
        'u:r6',
        'w:r6',
        'u:s1',
        'r:r6@s1',
      ]);
      expect((chat.timeline.value.items[2] as UserMessage).wasSteering, isTrue);
    });
  });

  group('sending', () {
    test('a new chat is created and keeps its item', () async {
      final chat = rig.machine.newChat('main');
      expect(chat.details.value.ref, isNull);
      final id = chat.send(const ChatMessage(text: 'first'));
      await rig.until(() => chat.details.value.ref != null, 'created');
      await settle(30);
      final ref = chat.details.value.ref!;
      expect(ref.chatId, startsWith('agent:main:dashboard:'));
      expect(rig.requests('sessions.create').single['key'], ref.chatId);
      expect(rig.requests('chat.send').single['sessionKey'], ref.chatId);
      expect(
        rig.requests('chat.send').single['idempotencyKey'],
        id.substring(2),
      );
      expect(chat.timeline.value.items.map((i) => i.id), contains(id));
      expect(rig.machine.openChat('main', ref.chatId), same(chat));
    });

    test('a message for after this one is queued', () async {
      final chat = await open();
      await rig.event('chat', {
        'runId': 'busy',
        'sessionKey': key,
        'seq': 1,
        'state': 'delta',
        'deltaText': 'working',
      });
      final id = chat.send(
        const ChatMessage(text: 'then this'),
        mode: SendMode.afterThis,
      );
      await rig.until(() => rig.outbox.events.length > 1, 'submitted');
      await settle();
      expect(rig.requests('chat.send').single['queueMode'], 'followup');
      final item = chat.timeline.value.items.singleWhere((i) => i.id == id);
      expect((item as UserMessage).send, isA<Queued>());
      expect(await chat.takeBack(id), isNull);
    });

    test('a message said while the agent works steers it', () async {
      final chat = await open();
      await rig.event('chat', {
        'runId': 'busy',
        'sessionKey': key,
        'seq': 1,
        'state': 'delta',
        'deltaText': 'working',
      });
      chat.send(const ChatMessage(text: 'no, the other one'));
      await rig.until(() => rig.requests('chat.send').isNotEmpty);
      expect(rig.requests('chat.send').single['queueMode'], 'steer');
    });

    test('stop aborts the run', () async {
      final chat = await open();
      await chat.stop();
      expect(rig.requests('chat.abort').single['sessionKey'], key);
    });

    test('editing and branching are not offered', () async {
      final chat = await open();
      expect(() => chat.branch('u:x'), throwsA(isA<Object>()));
    });
  });

  test('a reconnection in the middle of a run changes no id', () async {
    final chat = await open();
    final user = <String, Object?>{
      'role': 'user',
      'content': 'go',
      'idempotencyKey': 'r7:user',
    };
    await rig.event('session.message', {
      'sessionKey': key,
      'messageId': 'u',
      'messageSeq': 1,
      'message': user,
    });
    await rig.event('chat', {
      'runId': 'r7',
      'sessionKey': key,
      'seq': 1,
      'state': 'delta',
      'deltaText': 'half',
    });
    final before = [for (final item in chat.timeline.value.items) item.id];
    expect(before, ['u:r7', 'r:r7']);
    rig.transcripts[key] = [
      {
        ...user,
        '__openclaw': {'id': 'u', 'seq': 1},
      },
    ];
    rig.inFlight = {'runId': 'r7', 'text': 'half and more'};
    await rig.operator.close(1012);
    await rig.time.advance(const Duration(seconds: 5));
    await rig.until(() => rig.machine.link.value is LinkUp, 'reconnected');
    await rig.until(
      () => chat.timeline.value.items.whereType<AgentReply>().any(
        (r) => (r.live?.text ?? r.text) == 'half and more',
      ),
      'caught up',
    );
    expect([for (final item in chat.timeline.value.items) item.id], before);
  });

  test('a closed chat is no longer subscribed', () async {
    final chat = await open();
    chat.close();
    await rig.until(
      () => rig.requests('sessions.messages.unsubscribe').isNotEmpty,
      'unsubscribed',
    );
    expect(rig.time.armed, lessThanOrEqualTo(1), reason: 'only the keepalive');
  });

  test('what is remembered shows before the gateway answers', () async {
    rig.transcripts[key] = [
      {
        'role': 'user',
        'content': 'earlier',
        'idempotencyKey': 'old:user',
        '__openclaw': {'id': 'a', 'seq': 1},
      },
    ];
    (await open()).close();
    await rig.machine.rest();
    final chat = rig.machine.openChat('main', key);
    expect(chat.timeline.value.state, TimelineState.remembered);
    expect(chat.timeline.value.items.single.id, 'u:old');
  });
}
