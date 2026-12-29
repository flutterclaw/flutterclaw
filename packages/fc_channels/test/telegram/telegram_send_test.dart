import 'dart:io';

import 'package:fc_channels/src/telegram/telegram_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/secrets.dart';
import 'fake_telegram.dart';

void main() {
  late FakeTelegram server;
  late TelegramAdapter adapter;
  late ManualClock clock;

  setUp(() async {
    server = await FakeTelegram.start();
    clock = ManualClock();
    adapter = adapterFor(server, clock: clock);
  });
  tearDown(() => server.close());

  const private = DeliveryTarget(channel: 'telegram', chatId: '7');
  const team = DeliveryTarget(channel: 'telegram', chatId: '-100');

  Future<SendOutcome> send(
    String text, {
    DeliveryTarget target = private,
    bool isSilent = false,
    String? preview,
  }) => adapter.send(
    OutgoingMessage(target: target, text: text, isSilent: isSilent),
    preview: preview,
    cancel: CancelToken(),
  );

  List<JsonMap> entitiesOf(Call call, [String key = 'entities']) =>
      call.params.objects(key);

  String marked(Call call, JsonMap e) => call.params
      .str('text')!
      .substring(
        e.integer('offset')!,
        e.integer('offset')! + e.integer('length')!,
      );

  group('text', () {
    test('is sent with its own entities, never with a parse mode', () async {
      final outcome = await send(
        '**Bold** and `x*y` [link](https://e.test/a_b) <b>not html</b> 2*3',
      );
      expect((outcome as SendSucceeded).externalIds, ['100']);
      final call = server.of('sendMessage').single;
      expect(call.params, isNot(contains('parse_mode')));
      expect(call.params['text'], 'Bold and x*y link <b>not html</b> 2*3');
      expect(
        [for (final e in entitiesOf(call)) (e['type'], marked(call, e))],
        [('bold', 'Bold'), ('code', 'x*y'), ('text_link', 'link')],
      );
      expect(entitiesOf(call).last['url'], 'https://e.test/a_b');
      expect(call.params.object('link_preview_options'), {'is_disabled': true});
    });

    test('a long answer is split and only the first part quotes', () async {
      final outcome = await send(
        List.filled(300, '**word** and some more text here').join('\n'),
        target: const DeliveryTarget(
          channel: 'telegram',
          chatId: '7',
          threadId: '5',
          replyTo: '42',
        ),
        isSilent: true,
      );
      final calls = server.of('sendMessage');
      expect(calls.length, greaterThan(1));
      expect((outcome as SendSucceeded).externalIds, hasLength(calls.length));
      for (final call in calls) {
        expect(call.params.str('text')!.length, lessThanOrEqualTo(4096));
        expect(call.params['message_thread_id'], 5);
        expect(call.params['disable_notification'], isTrue);
        for (final e in entitiesOf(call)) {
          expect(marked(call, e), 'word');
        }
      }
      expect(calls.first.params.object('reply_parameters'), {
        'message_id': 42,
        'allow_sending_without_reply': true,
      });
      expect(calls[1].params, isNot(contains('reply_parameters')));
    });

    test('the General topic is addressed by leaving the topic out', () async {
      const general = DeliveryTarget(
        channel: 'telegram',
        chatId: '-100',
        threadId: '1',
      );
      await send('hi', target: general);
      await adapter.showTyping(general, cancel: CancelToken());
      expect(
        server.of('sendMessage').single.params,
        isNot(contains('message_thread_id')),
      );
      expect(server.of('sendChatAction').single.params['message_thread_id'], 1);
    });

    test('only typing names the General topic', () async {
      const team = DeliveryTarget(channel: 'telegram', chatId: '-100');
      Future<Object?> typing() async {
        await adapter.showTyping(team, cancel: CancelToken());
        return server.of('sendChatAction').last.params['message_thread_id'];
      }

      Future<void> hear(int id, {required bool hasTopics}) {
        server.push(
          message(
            id,
            text: 'Hi',
            chat: groupChat(-100, isForum: hasTopics),
          ),
        );
        return adapter.sync(FakeLink(), CancelToken());
      }

      expect(await typing(), isNull);
      await hear(1, hasTopics: true);
      expect(await typing(), 1);
      await send('hi', target: team);
      expect(
        server.of('sendMessage').single.params,
        isNot(contains('message_thread_id')),
      );
      await hear(2, hasTopics: false);
      expect(await typing(), isNull);
    });

    test('a message is marked as seen', () async {
      const general = DeliveryTarget(channel: 'telegram', chatId: '-100');
      await adapter.markSeen(general, '42', cancel: CancelToken());
      final call = server.of('setMessageReaction').single;
      expect(call.params['message_id'], 42);
      expect(call.params['reaction'], [
        {'type': 'emoji', 'emoji': '\u{1F440}'},
      ]);
    });

    test('nothing to send is refused without a request', () async {
      expect(await send('  \n '), isA<SendRefused>());
      expect(server.calls, isEmpty);
    });
  });

  group('failures', () {
    test('429 waits and is not sent again as plain text', () async {
      server.answer(
        'sendMessage',
        Answer.error(429, 'Too Many Requests', retryAfter: 9),
      );
      final outcome = await send('**x**');
      expect((outcome as SendDeferred).retryAfter, const Duration(seconds: 9));
      expect(server.of('sendMessage'), hasLength(1));
    });

    test('a connection lost after the request may have delivered', () async {
      server.answer('sendMessage', const Answer.drop());
      expect(await send('x'), isA<SendUncertain>());
      expect(server.of('sendMessage'), hasLength(1));
    });

    test('a server error may have delivered', () async {
      server.answer('sendMessage', const Answer(500, null));
      expect(await send('x'), isA<SendUncertain>());
    });

    test('an unreachable server certainly did not', () async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final gone = await FakeTelegram.start();
      final other = adapterFor(gone);
      await gone.close();
      final outcome = await other.send(
        const OutgoingMessage(target: private, text: 'x'),
        cancel: CancelToken(),
      );
      expect(outcome, isA<SendDeferred>(), reason: 'port $port');
      expect((outcome as SendDeferred).reason, isNot(contains('AAHfake')));
    });

    test('a blocked bot is a refusal', () async {
      server.answer(
        'sendMessage',
        Answer.error(403, 'Forbidden: bot was blocked by the user'),
      );
      final outcome = await send('x');
      expect((outcome as SendRefused).reason, contains('blocked'));
    });

    test('a failure after the first part is uncertain', () async {
      for (final failure in [
        Answer.error(400, 'Bad Request: chat not found'),
        Answer.error(429, 'Too Many Requests', retryAfter: 3600),
        const Answer.drop(),
      ]) {
        server
          ..calls.clear()
          ..answer('sendMessage', Answer.ok({'message_id': 1}))
          ..answer('sendMessage', failure);
        expect(await send('a ' * 4000), isA<SendUncertain>());
        expect(server.of('sendMessage'), hasLength(2));
      }
    });

    test('the rest of an answer waits when Telegram asks for it', () async {
      server
        ..answer('sendMessage', Answer.ok({'message_id': 1}))
        ..answer('sendMessage', Answer.error(429, 'Slow down', retryAfter: 0))
        ..answer('sendMessage', Answer.error(429, 'Slow down', retryAfter: 0));
      final outcome = await send('a ' * 4000);
      expect((outcome as SendSucceeded).externalIds, hasLength(2));
      final calls = server.of('sendMessage');
      expect(calls, hasLength(4));
      expect(calls.last.params['text'], calls[1].params['text']);
    });

    test('waiting for the rest ends with the send', () async {
      server
        ..answer('sendMessage', Answer.ok({'message_id': 1}))
        ..answer('sendMessage', Answer.error(429, 'Slow down', retryAfter: 50));
      final cancel = CancelToken();
      final outcome = adapter.send(
        OutgoingMessage(target: private, text: 'a ' * 4000),
        cancel: cancel,
      );
      await until(() => server.of('sendMessage').length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      expect(await outcome, isA<SendUncertain>());
    });

    test('refused entities fall back to the same text without them', () async {
      server.answer(
        'sendMessage',
        Answer.error(400, "Bad Request: can't parse entities"),
      );
      expect(await send('**x**'), isA<SendSucceeded>());
      final calls = server.of('sendMessage');
      expect(calls, hasLength(2));
      expect(calls.last.params['text'], 'x');
      expect(calls.last.params, isNot(contains('entities')));
    });

    test('a deleted topic is left without the refused entities too', () async {
      server
        ..answer('sendMessage', Answer.error(400, "can't parse entities"))
        ..answer('sendMessage', Answer.error(400, 'message thread not found'));
      final outcome = await send(
        '**x**',
        target: const DeliveryTarget(
          channel: 'telegram',
          chatId: '7',
          threadId: '5',
        ),
      );
      expect(outcome, isA<SendSucceeded>());
      final last = server.of('sendMessage').last.params;
      expect(last, isNot(contains('entities')));
      expect(last, isNot(contains('message_thread_id')));
    });

    test('a group that moved gets the message under its new id', () async {
      server.answer(
        'sendMessage',
        Answer.error(
          400,
          'Bad Request: group chat was upgraded to a supergroup chat',
          migrateTo: -1009,
        ),
      );
      expect(await send('x', target: team), isA<SendSucceeded>());
      await send('y', target: team);
      expect(server.of('sendMessage').map((c) => c.params['chat_id']), [
        -100,
        -1009,
        -1009,
      ]);
    });

    test(
      'a deleted private topic falls back to the chat, a group one not',
      () async {
        final missing = Answer.error(
          400,
          'Bad Request: message thread not found',
        );
        server.answer('sendMessage', missing);
        expect(
          await send(
            'x',
            target: const DeliveryTarget(
              channel: 'telegram',
              chatId: '7',
              threadId: '5',
            ),
          ),
          isA<SendSucceeded>(),
        );
        server.answer('sendMessage', missing);
        expect(
          await send(
            'x',
            target: const DeliveryTarget(
              channel: 'telegram',
              chatId: '-100',
              threadId: '5',
            ),
          ),
          isA<SendRefused>(),
        );
        expect(server.of('sendMessage'), hasLength(3));
      },
    );

    test('a cancelled send does not throw', () async {
      final outcome = await adapter.send(
        const OutgoingMessage(target: private, text: 'x'),
        cancel: CancelToken()..cancel(),
      );
      expect(outcome, isA<SendDeferred>());
      expect(server.calls, isEmpty);
    });
  });

  test('the token is in no log, problem or outcome', () async {
    server.isBroken = true;
    final broken = await complaintsOf(adapter, FakeLink(), private);
    await server.close();
    final gone = await complaintsOf(adapter, FakeLink(), private);

    expect('$broken $gone', contains('Connection refused'));
    expect('$broken $gone', isNot(contains(token.split(':').last)));
  });
}
