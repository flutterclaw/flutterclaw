import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/openclaw/chat/gateway_files.dart';
import 'package:fc_client/src/openclaw/chat/row_codec.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' as gateway show ChatMessage;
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

  test('a message that changed shows what it says now', () async {
    final chat = await open();
    Future<void> tell(String text) => rig.event('session.message', {
      'sessionKey': key,
      'messageId': 'a',
      'messageSeq': 1,
      'message': {'role': 'user', 'content': text},
    });
    await tell('');
    await tell('Water the ficus.');
    await settle();
    final item = chat.timeline.value.items.single as UserMessage;
    expect(item.text, 'Water the ficus.');
  });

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

    test('shows every file an agent sends, with its name', () async {
      const base = '/api/chat/media/outgoing/agent%3Amain%3Amain';
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'the report, please',
          '__openclaw': {'id': 'a', 'seq': 1},
        },
        {
          'role': 'assistant',
          'content': [
            {
              'type': 'attachment',
              'attachment': {
                'url': '$base/11111111-1111-4111-8111-111111111111/full',
                'kind': 'document',
                'label': 'Report 2026.pdf',
                'mimeType': 'application/pdf',
                'sizeBytes': 1200,
              },
            },
            {
              'type': 'image',
              'url': '$base/22222222-2222-4222-8222-222222222222/full',
              'openUrl': '$base/22222222-2222-4222-8222-222222222222/full',
              'alt': 'chart.png',
              'mimeType': 'image/png',
              'width': 640,
              'height': 480,
              'sizeBytes': 900,
            },
          ],
          'stopReason': 'stop',
          '__openclaw': {'id': 'b', 'seq': 2, 'runId': 'r'},
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Here it is.'},
            {
              'type': 'video',
              'url': '$base/33333333-3333-4333-8333-333333333333/full',
              'fileName': 'tour.mp4',
              'mimeType': 'video/mp4',
            },
            {
              'type': 'attachment',
              'attachment': {
                'url': 'media://inbound/voice.mp3',
                'kind': 'audio',
                'label': 'voice.mp3',
                'mimeType': 'audio/mpeg',
                'isVoiceNote': true,
              },
            },
            {'type': 'input_image', 'image_url': 'data:image/png;base64,QUJD'},
          ],
          'stopReason': 'stop',
          '__openclaw': {'id': 'c', 'seq': 3, 'runId': 'r'},
        },
      ];
      for (final isRemembered in [false, true]) {
        if (isRemembered) {
          rig.transcripts[key] = [
            for (final row in rig.transcripts[key]!)
              rowOf(gateway.ChatMessage.fromJson(row)),
          ];
        }
        final chat = await open();
        final reply = chat.timeline.value.items.whereType<AgentReply>().single;
        expect(reply.text, 'Here it is.');
        expect(
          [for (final f in reply.files) (f.name, f.mimeType, f.size, f.width)],
          [
            ('chart.png', 'image/png', 900, 640),
            ('Report 2026.pdf', 'application/pdf', 1200, null),
            // Bytes that came inline are not kept.
            if (!isRemembered) ('image.png', 'image/png', 3, null),
            ('tour.mp4', 'video/mp4', null, null),
            ('voice.mp3', 'audio/mpeg', null, null),
          ],
          reason: isRemembered ? 'from memory' : 'loaded',
        );
        expect(
          (reply.files[1] as GatewayFile).path,
          '$base/11111111-1111-4111-8111-111111111111/full',
        );
        chat.close();
      }
    });

    test('a failed run keeps its reason after loading again', () async {
      rig.transcripts[key] = [
        {
          'role': 'user',
          'content': 'go',
          'idempotencyKey': 'r1:user',
          '__openclaw': {'id': 'a', 'seq': 1},
        },
        // As chat.history gives a run that ended before it said anything.
        {
          'role': 'custom',
          'customType': 'run-failed-before-reply',
          'content': 'The provider is out of credit.',
          'openclawRunError': {
            'runId': 'r1',
            'summary': 'The provider is out of credit.',
            'cause': {
              'provider': 'openai',
              'model': 'gpt',
              'failoverReason': 'billing',
            },
          },
          '__openclaw': {'id': 'b', 'seq': 2},
        },
        {
          'role': 'user',
          'content': 'again',
          'idempotencyKey': 'r2:user',
          '__openclaw': {'id': 'c', 'seq': 3},
        },
        {
          'role': 'assistant',
          'content': <Object?>[],
          'stopReason': 'error',
          'errorMessage': '429 rate limit exceeded',
          'provider': 'openai',
          '__openclaw': {'id': 'd', 'seq': 4, 'runId': 'r2'},
        },
      ];
      final chat = await open();
      final failures = chat.timeline.value.items.whereType<ChatFailure>();
      expect(
        [for (final f in failures) (f.kind, f.detail, f.provider)],
        [
          (FailureKind.noCredit, 'The provider is out of credit.', 'openai'),
          (FailureKind.rateLimited, '429 rate limit exceeded', 'openai'),
        ],
      );
    });

    test('a stopped answer stays marked after loading again', () async {
      for (final mark in <JsonMap>[
        {
          'stopReason': 'stop',
          'openclawAbort': {'aborted': true, 'origin': 'rpc', 'runId': 'r1'},
        },
        {'stopReason': 'aborted'},
      ]) {
        rig.transcripts[key] = [
          {
            'role': 'user',
            'content': 'go',
            '__openclaw': {'id': 'a', 'seq': 1},
          },
          {
            'role': 'assistant',
            'content': 'half an ans',
            '__openclaw': {'id': 'b', 'seq': 2, 'runId': 'r1'},
            ...mark,
          },
        ];
        final chat = await open();
        final reply = chat.timeline.value.items.whereType<AgentReply>().single;
        expect(reply.end, ReplyEnd.stopped, reason: '$mark');
        chat.close();
      }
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

  test(
    'a chat that starts over is empty, though its session goes on',
    () async {
      JsonMap row(String id, int seq, JsonMap message) => {
        ...message,
        '__openclaw': {'id': id, 'seq': seq},
      };
      rig.transcripts[key] = [
        row('a', 1, {'role': 'user', 'content': 'before'}),
        row('b', 2, {'role': 'assistant', 'content': 'an answer'}),
      ];
      final chat = await open();
      // A message of this phone, and what its run asked.
      final id = chat.send(const ChatMessage(text: 'and this')).substring(2);
      await rig.until(() => rig.requests('chat.send').isNotEmpty, 'sent');
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'c',
        'messageSeq': 3,
        'message': {
          'role': 'user',
          'content': 'and this',
          'idempotencyKey': '$id:user',
        },
      });
      final now = rig.gateway.nowMs;
      await rig.event('exec.approval.requested', {
        'id': 'ap-1',
        'createdAtMs': now,
        'expiresAtMs': now + 600000,
        'request': {
          'command': 'ls',
          'host': 'gateway',
          'allowedDecisions': ['allow-once', 'deny'],
          'sessionKey': key,
          'agentId': 'main',
          'runId': id,
        },
      });
      await rig.event('exec.approval.resolved', {
        'id': 'ap-1',
        'decision': 'deny',
      });
      await settle();
      const command = {'role': 'user', 'content': '/reset'};
      // The message arrives first, and then the word that the chat is reset.
      await rig.event('session.message', {
        'sessionKey': key,
        'messageId': 'd',
        'messageSeq': 4,
        'message': command,
      });
      expect(chat.timeline.value.items, hasLength(5));
      rig.transcripts[key] = [row('d', 4, command)];
      await rig.event('sessions.changed', {
        'sessionKey': key,
        'reason': 'reset',
      });
      await settle();
      final item = chat.timeline.value.items.single as UserMessage;
      expect(item.text, '/reset');
    },
  );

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
