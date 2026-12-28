/// Questions beside a chat with an OpenClaw gateway: `/btw` and `/side`.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/testing/fake_file.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

void main() {
  late Rig rig;

  JsonMap session({List<String> runs = const []}) => {
    'key': key,
    'sessionId': 's-1',
    'agentId': 'main',
    'updatedAt': 3000,
    'hasActiveRun': runs.isNotEmpty,
    if (runs.isNotEmpty) 'activeRunIds': runs,
  };

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = session();
    rig.transcripts[key] = [
      {
        'role': 'user',
        'content': 'hello',
        'timestamp': 1000,
        '__openclaw': {'id': 'u1', 'seq': 1},
      },
      {
        'role': 'assistant',
        'content': 'Hi.',
        'timestamp': 2000,
        '__openclaw': {'id': 'a1', 'seq': 2},
      },
    ];
    await rig.signIn();
  });

  Future<ChatHandle> open({int items = 2}) async {
    final chat = rig.machine.openChat('main', key);
    await rig.until(
      () => chat.timeline.value.items.length == items,
      'the chat',
    );
    return chat;
  }

  List<String> texts(ChatHandle chat) => [
    for (final line in shown(chat.timeline.value))
      line.replaceFirst(RegExp(r'^\w+:\S+ '), ''),
  ];

  /// Asks and gives the id under which the gateway knows the question.
  Future<String> ask(ChatHandle chat, String line) async {
    final before = rig.requests('chat.send').length;
    expect(await chat.run(line), isA<CommandDone>());
    await rig.until(() => rig.requests('chat.send').length > before, 'sent');
    await settle();
    return rig.requests('chat.send').last.str('idempotencyKey')!;
  }

  Future<void> answer(
    String run, {
    String text = 'A test.',
    bool isError = false,
    String question = 'what is it',
  }) async {
    await rig.event('chat.side_result', {
      'kind': 'btw',
      'runId': run,
      'sessionKey': key,
      'question': question,
      'text': text,
      'isError': isError,
      'ts': 4000,
    });
    await rig.event('chat', {
      'runId': run,
      'sessionKey': key,
      'state': 'final',
    });
    await settle();
  }

  /// A turn of the agent, from its first words to its end.
  Future<void> begin(String run) => rig.event('chat', {
    'runId': run,
    'sessionKey': key,
    'seq': 1,
    'state': 'delta',
    'deltaText': 'Work',
  });

  Future<void> end(String run) => rig.event('chat', {
    'runId': run,
    'sessionKey': key,
    'seq': 9,
    'state': 'final',
    'message': {
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': 'Work done.'},
      ],
      'timestamp': 5000,
    },
  });

  Future<void> reconnect() async {
    final before = rig.gateway.peers.length;
    await rig.operator.close(1012);
    await rig.time.advance(const Duration(seconds: 5));
    await rig.until(
      () =>
          rig.gateway.peers.length > before && rig.machine.link.value is LinkUp,
      'reconnect',
    );
    await settle();
  }

  /// The gateway of the test sends no ticks, so the phone hangs up after a minute
  /// and calls again.
  Future<void> twoQuietMinutes() async {
    final before = rig.gateway.peers.length;
    await rig.time.advance(const Duration(minutes: 2));
    await rig.until(
      () =>
          rig.gateway.peers.length > before && rig.machine.link.value is LinkUp,
      'the second call',
    );
    await settle();
  }

  test('a question and its answer stay where they were asked', () async {
    final chat = await open();
    final run = await ask(chat, '/btw what is it');
    expect(rig.requests('chat.send').single['message'], '/btw what is it');
    expect(texts(chat).last, 'what is it > waiting');
    await answer(run);
    expect(texts(chat), [
      '"hello" Sent',
      '"Hi." complete',
      'what is it > A test.',
    ]);
    // The conversation goes on below.
    await begin('r2');
    await end('r2');
    await settle();
    expect(texts(chat)[2], 'what is it > A test.');
    expect(texts(chat).last, contains('Work done.'));
    // Longer than a sent message waits for the transcript.
    await twoQuietMinutes();
    expect(texts(chat)[2], 'what is it > A test.');
  });

  test('it is still there when the chat is loaded anew', () async {
    final chat = await open();
    await answer(await ask(chat, '/btw what is it'));
    await reconnect();
    expect(texts(chat).last, 'what is it > A test.');
    chat.close();
    final again = await open(items: 3);
    expect(texts(again).last, 'what is it > A test.');
    expect(rig.requests('chat.send'), hasLength(1));
  });

  test('while the agent works it neither waits nor steers', () async {
    final chat = await open();
    await begin('r1');
    expect(chat.details.value.isRunning, isTrue);
    final run = await ask(chat, '/side what is it');
    expect(rig.requests('chat.send').single, {
      'sessionKey': key,
      'message': '/btw what is it',
      'idempotencyKey': run,
    });
    await answer(run);
    expect(chat.details.value.isRunning, isTrue);
    await end('r1');
    await settle();
    expect(chat.details.value.isRunning, isFalse);
    // Beside the turn that went on when it was asked.
    expect(texts(chat).last, 'what is it > A test.');
    expect(rig.requests('chat.abort'), isEmpty);
  });

  test('the agent does not seem to work on the conversation', () async {
    final chat = await open();
    final run = await ask(chat, '/btw what is it');
    rig.sessions[key] = session(runs: [run]);
    await rig.event('chat', {
      'runId': run,
      'sessionKey': key,
      'state': 'delta',
      'deltaText': 'A',
    });
    await rig.event('sessions.changed', {
      'sessionKey': key,
      'reason': 'run',
      ...session(runs: [run]),
    });
    await settle();
    expect(chat.details.value.isRunning, isFalse);
    expect(texts(chat).last, 'what is it > waiting');
    // Whoever waits for an answer does not let the connection rest.
    expect(rig.machine.isBusy, isTrue);
    await answer(run);
    expect(rig.machine.isBusy, isFalse);
  });

  test('a failure is told where the answer would be', () async {
    final chat = await open();
    await answer(
      await ask(chat, '/btw what is it'),
      text: 'The model is overloaded.',
      isError: true,
    );
    expect(texts(chat).last, contains('failed: The model is overloaded.'));
    // A gateway without a conversation to look at sends an ordinary message.
    final run = await ask(chat, '/btw and now');
    await rig.event('chat', {
      'runId': run,
      'sessionKey': key,
      'state': 'error',
      'errorMessage': 'There is no active session.',
    });
    await settle();
    expect(
      texts(chat).last,
      contains('and now > failed: There is no active session.'),
    );
  });

  test('a refused question is told as well', () async {
    final chat = await open();
    rig.gateway.methods['chat.send'] = (_, _) =>
        throw const Refusal('INVALID_REQUEST', 'No questions today');
    await chat.run('/btw what is it');
    await rig.until(() => texts(chat).last.contains('failed'), 'the refusal');
    expect(texts(chat).last, contains('what is it > failed'));
  });

  group('when the connection breaks', () {
    test('an answer that can never come is lost', () async {
      final chat = await open();
      final run = await ask(chat, '/btw what is it');
      await reconnect();
      await rig.until(() => texts(chat).last.contains('lost'), 'the loss');
      expect(rig.requests('chat.send'), hasLength(1));
      expect(rig.machine.isBusy, isFalse);
      // Unless it does come.
      await answer(run);
      expect(texts(chat).last, 'what is it > A test.');
    });

    test('one that the gateway still works on is awaited', () async {
      final chat = await open();
      final run = await ask(chat, '/btw what is it');
      rig.sessions[key] = session(runs: [run]);
      await reconnect();
      await rig.until(
        () => rig.operator.paramsOf('sessions.describe').isNotEmpty,
      );
      await settle();
      expect(texts(chat).last, 'what is it > waiting');
      await answer(run);
      expect(texts(chat).last, 'what is it > A test.');
    });

    test('nothing is asked, and the words come back', () async {
      final chat = await open();
      await rig.operator.close(1012);
      await settle();
      await expectLater(chat.run('/btw what is it'), throwsA(isA<Trouble>()));
      expect(texts(chat), hasLength(2));
    });
  });

  test('without a question it waits for the words', () async {
    final chat = await open();
    final reply = await chat.run('/btw');
    expect(reply, isA<CommandFillsComposer>());
    expect((reply as CommandFillsComposer).text, '/btw ');
    expect(rig.requests('chat.send'), isEmpty);
  });

  group('what goes the way of a message', () {
    const picture = FakeFile(
      id: 'f',
      name: 'dot.png',
      mimeType: 'image/png',
      bytes: [1],
    );

    /// Sends a question with a file, and gives the id the gateway knows it by.
    Future<String> send(ChatHandle chat) async {
      rig.gateway.methods['chat.send'] = (params, _) {
        final run = '${params['idempotencyKey']}';
        rig.sessions[key] = session(runs: [run]);
        return {'runId': run, 'status': 'started'};
      };
      chat.send(const ChatMessage(text: '/btw what is it', files: [picture]));
      await rig.until(() => rig.requests('chat.send').isNotEmpty, 'sent');
      await settle();
      return rig.requests('chat.send').single.str('idempotencyKey')!;
    }

    test('is a question beside the chat too when it has a file', () async {
      final chat = await open();
      await begin('r1');
      final run = await send(chat);
      // To steer a turn with it would tell the agent.
      expect(
        rig.requests('chat.send').single.keys,
        isNot(contains('queueMode')),
      );
      expect(texts(chat).last, 'what is it > waiting');
      expect(texts(chat).join(), isNot(contains('/btw')));
      await end('r1');
      await settle();
      expect(chat.details.value.isRunning, isFalse);
      await twoQuietMinutes();
      await answer(run);
      expect(texts(chat).last, 'what is it > A test.');
      expect(rig.machine.isBusy, isFalse);
    });

    test('is told as lost when the answer cannot come any more', () async {
      final chat = await open();
      await send(chat);
      rig.sessions[key] = session();
      await reconnect();
      await rig.until(() => texts(chat).last.contains('lost'), 'the loss');
      expect(texts(chat).last, 'what is it > lost');
    });

    test('can begin a chat', () async {
      final chat = rig.machine.newChat('main');
      await chat.run('/btw what is it');
      await rig.until(() => rig.requests('chat.send').isNotEmpty, 'sent');
      await settle(30);
      final sent = rig.requests('chat.send').single;
      final own = sent.str('sessionKey')!;
      rig.sessions[own] = {...session(), 'key': own};
      expect(texts(chat), hasLength(1));
      expect(texts(chat).single, startsWith('what is it >'));
      await rig.event('chat', {
        'runId': sent['idempotencyKey'],
        'sessionKey': own,
        'state': 'final',
        'message': {'role': 'assistant', 'content': 'No active session.'},
      });
      await settle();
      expect(texts(chat).single, 'what is it > No active session.');
    });
  });

  test('two at the same time get their own answers', () async {
    final chat = await open();
    final first = await ask(chat, '/btw what is it');
    final second = await ask(chat, '/SIDE\nwhat is it');
    expect(first, isNot(second));
    await answer(second, text: 'Second.');
    await answer(first, text: 'First.');
    await answer(first, text: 'Again.');
    expect(texts(chat).skip(2), [
      'what is it > First.',
      'what is it > Second.',
    ]);
  });

  test('stopping the agent leaves a question alone', () async {
    final chat = await open();
    await begin('r1');
    await ask(chat, '/btw what is it');
    await chat.stop();
    expect(rig.requests('chat.abort').single['runId'], 'r1');
    expect(texts(chat).last, 'what is it > waiting');
  });

  test('what was asked on another device is shown', () async {
    final chat = await open();
    await answer('elsewhere', question: 'who is there');
    expect(texts(chat).last, 'who is there > A test.');
    expect(chat.details.value.isRunning, isFalse);
  });

  test('an answer comes while the chat is closed', () async {
    final chat = await open();
    final run = await ask(chat, '/btw what is it');
    chat.close();
    await settle();
    await answer(run);
    final again = await open(items: 3);
    expect(texts(again).last, 'what is it > A test.');
  });
}
