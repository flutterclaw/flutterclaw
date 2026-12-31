import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/telegram/telegram_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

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

  group('previews and questions', () {
    test('a private chat gets a draft that can be stopped', () async {
      final first = await adapter.showPreview(
        private,
        '',
        cancel: CancelToken(),
      );
      final second = await adapter.showPreview(
        private,
        'so **far**',
        current: first,
        cancel: CancelToken(),
      );
      expect(second, first);
      final drafts = server.of('sendMessageDraft');
      expect(drafts.first.params['text'], '');
      expect(drafts.last.params['draft_id'], drafts.first.params['draft_id']);
      expect(drafts.last.params['draft_id'], isNot(0));
      expect(drafts.last.params['can_stop'], isTrue);
      // The draft is no message: the answer is sent anew.
      await send('so far', preview: first);
      expect(server.of('sendMessage'), hasLength(1));
      expect(server.of('editMessageText'), isEmpty);
    });

    test('a group gets one message, edited not too often', () async {
      Future<String?> show(String text, String? current) => adapter.showPreview(
        team,
        text,
        current: current,
        cancel: CancelToken(),
      );
      final preview = await show('a', null);
      await show('ab', preview);
      expect(server.of('editMessageText'), isEmpty);
      clock.advance(const Duration(seconds: 3));
      await show('abc', preview);
      expect(server.of('editMessageText').single.params['text'], 'abc');

      final outcome = await send('abcd', target: team, preview: preview);
      expect((outcome as SendSucceeded).externalIds, ['100']);
      expect(server.of('sendMessage'), hasLength(1));
      expect(server.of('editMessageText').last.params['text'], 'abcd');
    });

    test('a preview that is gone is replaced by a new message', () async {
      server.answer(
        'editMessageText',
        Answer.error(400, 'Bad Request: message to edit not found'),
      );
      final outcome = await send('done', target: team, preview: 'm:5');
      expect(outcome, isA<SendSucceeded>());
      expect(server.of('sendMessage'), hasLength(1));
    });

    test('a preview that already holds the answer is success', () async {
      server.answer(
        'editMessageText',
        Answer.error(400, 'Bad Request: message is not modified'),
      );
      final outcome = await send('done', target: team, preview: 'm:5');
      expect((outcome as SendSucceeded).externalIds, ['5']);
    });

    test('a question has buttons and loses them when closed', () async {
      final id = await adapter.ask(private, 'Run `rm`?', const [
        ChannelButton(
          label: 'Allow',
          value: 'y:1',
          style: ButtonStyle.positive,
        ),
        ChannelButton(
          label: 'Deny',
          value: 'n:1',
          style: ButtonStyle.destructive,
        ),
      ], cancel: CancelToken());
      await adapter.closeQuestion(
        private,
        id,
        'Allowed',
        cancel: CancelToken(),
      );
      expect(server.of('sendMessage').single.params.object('reply_markup'), {
        'inline_keyboard': [
          [
            {'text': 'Allow', 'callback_data': 'y:1', 'style': 'success'},
            {'text': 'Deny', 'callback_data': 'n:1', 'style': 'danger'},
          ],
        ],
      });
      final closed = server.of('editMessageText').single.params;
      expect(closed['message_id'], int.parse(id));
      expect(closed.object('reply_markup'), {'inline_keyboard': <Object?>[]});
    });

    test('closing a long question keeps the end of it', () async {
      final question = '${'word ' * 1000}Run it?';
      final id = await adapter.ask(private, question, const [
        ChannelButton(label: 'Yes', value: 'y'),
      ], cancel: CancelToken());
      await adapter.closeQuestion(
        private,
        id,
        '$question\n\nAllowed',
        cancel: CancelToken(),
      );
      final sent = server.of('sendMessage');
      expect(sent, hasLength(2));
      expect(sent.first.params, isNot(contains('reply_markup')));
      final closed = server.of('editMessageText').single.params;
      expect(closed['message_id'], int.parse(id));
      expect(closed.str('text'), endsWith('Run it?\n\nAllowed'));
      expect(closed.str('text')!.length, lessThan(2000));
    });

    test('a draft that is refused is tried without its formatting', () async {
      server.answer('sendMessageDraft', Answer.error(400, 'Bad Request: no'));
      await adapter.showPreview(private, 'so **far**', cancel: CancelToken());
      final drafts = server.of('sendMessageDraft');
      expect(drafts, hasLength(2));
      expect(drafts.last.params, isNot(contains('entities')));
    });

    test('a frame that comes too soon is left out', () async {
      server.answer(
        'sendMessageDraft',
        Answer.error(429, 'Too Many Requests: retry after 3', retryAfter: 3),
      );
      final shown = await adapter.showPreview(
        private,
        'so far',
        cancel: CancelToken(),
      );
      expect(shown, startsWith('d:'));
      expect(server.of('sendMessageDraft'), hasLength(1));
    });

    test('a preview that fails is a channel problem', () async {
      server
        ..answer('sendMessageDraft', Answer.error(400, 'Bad Request: no'))
        ..answer('sendMessageDraft', Answer.error(400, 'Bad Request: no'));
      await expectLater(
        adapter.showPreview(private, 'x', cancel: CancelToken()),
        throwsA(isA<ChannelProblem>()),
      );
    });
  });

  test('finishing a preview can be tried again', () async {
    final preview = await adapter.showPreview(
      team,
      'Thinking',
      cancel: CancelToken(),
    );
    server.answer('editMessageText', const Answer.drop());

    // The second attempt finds that the first one had arrived.
    expect(
      await send('x', target: team, preview: preview),
      isA<SendDeferred>(),
    );
    server.answer(
      'editMessageText',
      Answer.error(400, 'Bad Request: message is not modified'),
    );
    final outcome = await send('x', target: team, preview: preview);

    expect((outcome as SendSucceeded).externalIds, [preview!.substring(2)]);
    expect(server.of('sendMessage'), hasLength(1));
  });
}
