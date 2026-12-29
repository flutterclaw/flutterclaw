import 'dart:io';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

void main() {
  late FakeSlack slack;
  late ChannelAdapter adapter;

  setUp(() async {
    slack = await startSlack();
    adapter = slack.channel.open(
      setupWith({'bot_token': botToken, 'app_token': appToken}),
    );
  });

  const target = DeliveryTarget(channel: 'slack', chatId: 'C1');

  Future<SendOutcome> send(
    String text, {
    DeliveryTarget to = target,
    List<MediaPart> media = const [],
    String? preview,
  }) => adapter.send(
    OutgoingMessage(target: to, text: text, media: media),
    preview: preview,
    cancel: CancelToken(),
  );

  Answer fail(String error, {int status = 200, String? retryAfter}) => Answer(
    {'ok': false, 'error': error},
    status: status,
    headers: {'retry-after': ?retryAfter},
  );

  test('posts Markdown into the thread, without previews of links', () async {
    final outcome = await send(
      '**hi** <!channel> <!subteam^S1> <@U2>',
      to: const DeliveryTarget(
        channel: 'slack',
        chatId: 'C1',
        threadId: '1.0',
        replyTo: '1.5',
      ),
    );

    expect((outcome as SendSucceeded).externalIds, ['170000001.000100']);
    final form = slack.api('chat.postMessage').single.form;
    expect(form['channel'], 'C1');
    expect(form['thread_ts'], '1.0');
    expect(
      form['markdown_text'],
      '**hi** <\u200b!channel> <\u200b!subteam^S1> <@U2>',
    );
    expect(form['unfurl_links'], 'false');
    expect(form['unfurl_media'], 'false');
    expect(form.containsKey('text'), isFalse);
  });

  test('splits at 12000 characters', () async {
    final outcome = await send('word ' * 6000);

    expect((outcome as SendSucceeded).externalIds, hasLength(3));
    for (final post in slack.api('chat.postMessage')) {
      expect(post.form['markdown_text']!.length, lessThanOrEqualTo(12000));
    }
  });

  for (final (error, status, matcher) in [
    ('channel_not_found', 200, isA<SendRefused>()),
    ('not_in_channel', 200, isA<SendRefused>()),
    ('is_archived', 200, isA<SendRefused>()),
    ('msg_too_long', 200, isA<SendRefused>()),
    ('invalid_auth', 200, isA<SendDeferred>()),
    ('missing_scope', 200, isA<SendDeferred>()),
    ('service_unavailable', 200, isA<SendDeferred>()),
    ('request_timeout', 200, isA<SendDeferred>()),
    ('team_added_to_org', 200, isA<SendDeferred>()),
    ('fatal_error', 200, isA<SendUncertain>()),
    ('internal_error', 500, isA<SendUncertain>()),
  ]) {
    test('ok:false $error is $matcher', () async {
      slack.rest = (_) => fail(error, status: status);

      expect(await send('x'), matcher);
    });
  }

  test('waits out a short rate limit', () async {
    var isLimited = true;
    slack.rest = (_) {
      if (!isLimited) return null;
      isLimited = false;
      return fail('ratelimited', status: 429, retryAfter: '0.05');
    };

    expect(await send('x'), isA<SendSucceeded>());
    expect(slack.api('chat.postMessage'), hasLength(2));
  });

  test('defers a long rate limit and does not ask again before', () async {
    slack.rest = (_) => fail('rate_limited', status: 429, retryAfter: '30');

    final first = await send('a');
    final second = await send('b');

    expect((first as SendDeferred).retryAfter, const Duration(seconds: 30));
    expect((second as SendDeferred).retryAfter!.inSeconds, greaterThan(28));
    expect(slack.requests, hasLength(1));
  });

  test('a lost answer is uncertain, no connection is deferred', () async {
    slack.rest = (_) => const Answer.drop();
    expect(await send('x'), isA<SendUncertain>());

    await slack.server.close(force: true);
    expect(await send('x'), isA<SendDeferred>());
  });

  test('an answer that is not from Slack is uncertain', () async {
    slack.rest = (_) => const Answer('<html>');
    expect(await send('x'), isA<SendUncertain>());
  });

  test('the rest of an answer waits out a rate limit', () async {
    var count = 0;
    slack.rest = (_) => ++count > 1 && count < 6
        ? fail('ratelimited', status: 429, retryAfter: '0.02')
        : null;

    final outcome = await send('word ' * 4000);

    expect((outcome as SendSucceeded).externalIds, hasLength(2));
  });

  test('a failure after the first part is uncertain', () async {
    var count = 0;
    slack.rest = (_) => ++count > 1 ? fail('is_archived') : null;

    expect(await send('word ' * 6000), isA<SendUncertain>());
  });

  test('answers a slash command where the bot is not a member', () async {
    final link = RecordingLink();
    final running = Running(adapter, link);
    final socket = await slack.socket();
    await link.onConnected;
    slack.deliver(socket, {
      'command': '/claw',
      'text': 'status',
      'channel_id': 'C9',
      'user_id': 'U1',
      'trigger_id': 't1',
      'response_url': '${slack.http}/respond/secret',
    }, type: 'slash_commands');
    await link.event(0);
    await running.stop();
    slack.rest = (request) => request.path.endsWith('chat.postMessage')
        ? fail('not_in_channel')
        : null;

    const unreachable = DeliveryTarget(channel: 'slack', chatId: 'C9');
    // A preview sent that way could not be edited, so there is none.
    await expectLater(
      adapter.showPreview(unreachable, 'partial', cancel: CancelToken()),
      throwsA(isA<ChannelProblem>()),
    );

    final outcome = await send('fine', to: unreachable);
    final elsewhere = await send('fine');

    expect(outcome, isA<SendSucceeded>());
    final reply = slack.calls('POST', '/respond/secret').single;
    expect(reply.json['text'], 'fine');
    expect(reply.headers, isNot(contains('authorization')));
    expect(elsewhere, isA<SendRefused>());
  });

  test('answers a command only to the person who used it', () async {
    final link = RecordingLink();
    final running = Running(adapter, link);
    final socket = await slack.socket();
    await link.onConnected;
    for (final person in ['U1', 'U2']) {
      slack.deliver(socket, {
        'command': '/claw',
        'text': 'status',
        'channel_id': 'C9',
        'user_id': person,
        'trigger_id': 'by-$person',
        'response_url': '${slack.http}/respond/$person',
      }, type: 'slash_commands');
    }
    await link.event(1);
    await running.stop();
    slack.rest = (request) => request.path.endsWith('chat.postMessage')
        ? fail('not_in_channel')
        : null;

    Future<SendOutcome> answerTo(String? event) => send(
      'private',
      to: DeliveryTarget(channel: 'slack', chatId: 'C9', replyTo: event),
    );
    expect(await answerTo(link.events.first.id), isA<SendSucceeded>());
    expect(await answerTo('1.0'), isA<SendRefused>());
    expect(await answerTo(null), isA<SendRefused>());

    expect(slack.calls('POST', '/respond/U1'), hasLength(1));
    expect(slack.calls('POST', '/respond/U2'), isEmpty);
  });

  Future<MediaPart> file(String name, List<int> bytes) async {
    final directory = await Directory.systemTemp.createTemp('slack');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/$name';
    await File(path).writeAsBytes(bytes);
    return MediaPart(
      mimeType: 'text/plain',
      name: name,
      blob: BlobRef(path: path, sha256: '', bytes: bytes.length),
    );
  }

  test('uploads files with the two step method', () async {
    final outcome = await send(
      'see',
      to: const DeliveryTarget(channel: 'slack', chatId: 'C1', threadId: '1.0'),
      media: [
        await file('a.txt', 'alpha'.codeUnits),
        await file('b.txt', 'beta'.codeUnits),
      ],
    );

    expect((outcome as SendSucceeded).externalIds, [
      '170000001.000100',
      'F2',
      'F3',
    ]);
    final slot = slack.api('files.getUploadURLExternal').first.form;
    expect(slot, {'filename': 'a.txt', 'length': '5'});
    final upload = slack.calls('POST', '/upload/2').single;
    expect(upload.text, 'alpha');
    expect(upload.headers, isNot(contains('authorization')));
    final done = slack.api('files.completeUploadExternal').single.form;
    expect(done['channel_id'], 'C1');
    expect(done['thread_ts'], '1.0');
    expect(
      done['files'],
      '[{"id":"F2","title":"a.txt"},{"id":"F3","title":"b.txt"}]',
    );
  });

  test('an upload that failed shared nothing', () async {
    slack.rest = (request) => request.path.startsWith('/upload')
        ? const Answer('no', status: 500)
        : null;

    expect(
      await send(
        '',
        media: [
          await file('a', [1]),
        ],
      ),
      isA<SendDeferred>(),
    );
    expect(slack.api('files.completeUploadExternal'), isEmpty);
  });

  test('a lost answer to the sharing step is uncertain', () async {
    slack.rest = (request) => request.path.endsWith('completeUploadExternal')
        ? const Answer.drop()
        : null;

    expect(
      await send(
        '',
        media: [
          await file('a', [1]),
        ],
      ),
      isA<SendUncertain>(),
    );
  });

  test('a preview is edited and becomes the first part', () async {
    final cancel = CancelToken();
    final id = await adapter.showPreview(target, 'Thin', cancel: cancel);
    await adapter.showPreview(target, 'Thinking', current: id, cancel: cancel);
    await adapter.showPreview(target, 'Thinking', current: id, cancel: cancel);

    final outcome = await send('Thought.', preview: id);

    final edits = slack.api('chat.update').toList();
    expect(edits.map((it) => it.form['markdown_text']), [
      'Thinking',
      'Thought.',
    ]);
    expect(edits.last.form['ts'], id);
    expect((outcome as SendSucceeded).externalIds, [id]);
    expect(slack.api('chat.postMessage'), hasLength(1));
  });

  test('a preview that stays behind does not spoil a sent file', () async {
    slack.rest = (request) => request.path.endsWith('chat.delete')
        ? fail('cant_delete_message')
        : null;

    final outcome = await send(
      '',
      media: [
        await file('a', [1]),
      ],
      preview: '9.0',
    );

    expect(outcome, isA<SendSucceeded>());
    expect(slack.api('chat.delete'), isNotEmpty);
  });

  for (final error in ['message_not_found', 'edit_window_closed']) {
    test('a preview with $error is replaced by a new message', () async {
      slack.rest = (request) =>
          request.path.endsWith('chat.update') ? fail(error) : null;

      final outcome = await send('final', preview: '9.0');

      expect((outcome as SendSucceeded).externalIds, ['170000001.000100']);
      expect(slack.api('chat.delete').single.form['ts'], '9.0');
    });
  }

  test('a preview that cannot be shown is a problem', () async {
    slack.rest = (_) => fail('is_archived');

    await expectLater(
      adapter.showPreview(target, 'x', cancel: CancelToken()),
      throwsA(isA<ChannelProblem>()),
    );
  });

  test('drops a preview without failing', () async {
    slack.rest = (_) => fail('cant_delete_message');

    await adapter.dropPreview(target, '9.0', cancel: CancelToken());
    await adapter.showTyping(target, cancel: CancelToken());

    expect(slack.requests.map((it) => '$it'), ['POST /api/chat.delete']);
  });

  test('marks a message as seen, also without the permission', () async {
    final reactions = adapter as ChannelReactions;
    await reactions.markSeen(target, '9.0', cancel: CancelToken());
    slack.rest = (_) => fail('missing_scope');
    await reactions.markSeen(target, '9.1', cancel: CancelToken());

    expect(slack.requests.map((it) => '$it'), [
      'POST /api/reactions.add',
      'POST /api/reactions.add',
    ]);
  });
}
