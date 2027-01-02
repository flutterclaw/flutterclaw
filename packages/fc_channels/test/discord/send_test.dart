import 'dart:io';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late ChannelAdapter adapter;

  setUp(() async {
    discord = await startDiscord();
    adapter = discord.channel.open(setupWith({'token': token}));
  });

  const target = DeliveryTarget(channel: 'discord', chatId: '42');

  Future<SendOutcome> send(
    String text, {
    DeliveryTarget to = target,
    List<MediaPart> media = const [],
    bool isSilent = false,
    String? preview,
  }) => adapter.send(
    OutgoingMessage(target: to, text: text, media: media, isSilent: isSilent),
    preview: preview,
    cancel: CancelToken(),
  );

  test('posts without pinging everyone, here or roles', () async {
    final outcome = await send('@everyone <@&5> hi');

    expect((outcome as SendSucceeded).externalIds, ['9001']);
    final body = discord.posts('42').single.json;
    expect(body['content'], '@everyone <@&5> hi');
    expect(body['allowed_mentions'], {
      'parse': ['users'],
      'replied_user': true,
    });
    expect(body['enforce_nonce'], isTrue);
    expect((body['nonce']! as String).length, lessThanOrEqualTo(25));
    // No embeds: Discord would fetch the addresses in the answer.
    expect(body['flags'], 4);
  });

  test('replies to the message and can be silent', () async {
    await send(
      'quiet',
      to: const DeliveryTarget(
        channel: 'discord',
        chatId: '42',
        threadId: '43',
        replyTo: '500',
      ),
      isSilent: true,
    );

    final body = discord.posts('43').single.json;
    expect(body['flags'], 4096 | 4);
    expect(body['message_reference'], {
      'message_id': '500',
      'fail_if_not_exists': false,
    });
  });

  test('splits long text at 2000 characters', () async {
    final outcome = await send('word ' * 1000);

    expect((outcome as SendSucceeded).externalIds, hasLength(3));
    for (final post in discord.posts('42')) {
      expect((post.json['content']! as String).length, lessThanOrEqualTo(2000));
    }
  });

  test('a lost answer is retried with the same nonce', () async {
    var isBroken = true;
    discord.rest = (request) => isBroken ? const Answer.drop() : null;

    final first = await send('once');
    isBroken = false;
    final second = await send('once');
    final third = await send('once');

    expect(first, isA<SendDeferred>(), reason: 'safe to repeat');
    expect([second, third], everyElement(isA<SendSucceeded>()));
    final nonces = [for (final it in discord.posts('42')) it.json['nonce']];
    expect(nonces[1], nonces[0]);
    expect(
      nonces[2],
      isNot(nonces[1]),
      reason: 'an answer given twice is posted twice',
    );
  });

  test('what Discord may have forgotten is not sent twice', () async {
    final clock = ManualClock();
    adapter = discord.channel.open(setupWith({'token': token}, clock: clock));
    var isBroken = true;
    discord.rest = (request) => isBroken ? const Answer.drop() : null;

    expect(await send('once'), isA<SendDeferred>());
    clock.advance(const Duration(minutes: 4));
    isBroken = false;

    expect(await send('once'), isA<SendUncertain>());
    expect(discord.posts('42'), hasLength(1));
    expect(await send('once'), isA<SendSucceeded>(), reason: 'asked for again');
  });

  test('what certainly did not arrive is sent however late', () async {
    final clock = ManualClock();
    adapter = discord.channel.open(setupWith({'token': token}, clock: clock));
    discord.rest = (_) => const Answer({'message': '401'}, status: 401);

    expect(await send('later'), isA<SendDeferred>());
    clock.advance(const Duration(hours: 1));
    discord.rest = null;

    expect(await send('later'), isA<SendSucceeded>());
  });

  test('waits out a short rate limit', () async {
    var isLimited = true;
    discord.rest = (request) {
      if (!isLimited) return null;
      isLimited = false;
      return const Answer({'retry_after': 0.05, 'global': false}, status: 429);
    };
    final watch = Stopwatch()..start();

    final outcome = await send('patient');

    expect(outcome, isA<SendSucceeded>());
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(45));
    expect(discord.posts('42'), hasLength(2));
  });

  test('defers a long rate limit and does not ask again before', () async {
    discord.rest = (request) =>
        const Answer({'retry_after': 30, 'global': true}, status: 429);

    final first = await send('a');
    final second = await send(
      'b',
      to: const DeliveryTarget(channel: 'discord', chatId: '99'),
    );

    expect((first as SendDeferred).retryAfter, const Duration(seconds: 30));
    expect((second as SendDeferred).retryAfter!.inSeconds, greaterThan(28));
    expect(discord.requests, hasLength(1), reason: 'the limit is global');
  });

  test('waits when the bucket announced it is empty', () async {
    final watch = Stopwatch()..start();
    final asked = <int>[];
    discord.rest = (request) {
      asked.add(watch.elapsedMilliseconds);
      return const Answer(
        {'id': '1'},
        headers: {
          'x-ratelimit-bucket': 'abc',
          'x-ratelimit-remaining': '0',
          'x-ratelimit-reset-after': '0.06',
        },
      );
    };
    await send('a');

    await send('b');

    expect(asked[1] - asked[0], greaterThanOrEqualTo(55));
  });

  for (final (status, matcher) in [
    (403, isA<SendRefused>()),
    (404, isA<SendRefused>()),
    (400, isA<SendRefused>()),
    (401, isA<SendDeferred>()),
    (500, isA<SendDeferred>()),
  ]) {
    test('HTTP $status is reported as $matcher', () async {
      discord.rest = (_) => Answer({'message': 'nope'}, status: status);

      expect(await send('x'), matcher);
    });
  }

  test('a failure after the first part is uncertain', () async {
    var count = 0;
    discord.rest = (request) =>
        ++count > 1 ? const Answer({'message': 'no'}, status: 403) : null;

    expect(await send('word ' * 1000), isA<SendUncertain>());
  });

  test('the rest of an answer waits out a rate limit', () async {
    var count = 0;
    // More often than one request is repeated.
    discord.rest = (request) => switch (++count) {
      2 ||
      3 ||
      4 ||
      5 => const Answer({'retry_after': 0.01, 'global': false}, status: 429),
      _ => null,
    };

    final outcome = await send('word ' * 1000);

    expect((outcome as SendSucceeded).externalIds, hasLength(3));
  });

  test('no connection is deferred', () async {
    await discord.server.close(force: true);

    expect(await send('x'), isA<SendDeferred>());
  });

  Future<MediaPart> file(String name, List<int> bytes) async {
    final directory = await Directory.systemTemp.createTemp('discord');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/$name';
    await File(path).writeAsBytes(bytes);
    return MediaPart(
      mimeType: 'text/plain',
      name: name,
      blob: BlobRef(path: path, sha256: '', bytes: bytes.length),
    );
  }

  test('sends files along with the last part', () async {
    final outcome = await send(
      'see attached',
      media: [await file('a.txt', 'alpha'.codeUnits)],
    );

    expect(outcome, isA<SendSucceeded>());
    final post = discord.posts('42').single;
    expect(post.headers['content-type'], startsWith('multipart/form-data'));
    expect(post.text, contains('name="payload_json"'));
    expect(post.text, contains('name="files[0]"; filename="a.txt"'));
    expect(post.text, contains('"attachments":[{"id":0,"filename":"a.txt"}]'));
    expect(post.text, contains('"content":"see attached"'));
    expect(post.text, contains('alpha'));
  });

  test('files follow a preview that becomes the text', () async {
    final outcome = await send(
      'see attached',
      media: [await file('a.txt', 'alpha'.codeUnits)],
      preview: '55',
    );

    expect((outcome as SendSucceeded).externalIds, hasLength(2));
    expect(discord.calls('PATCH', '/api/channels/42/messages/55'), isNotEmpty);
    expect(discord.posts('42').single.text, contains('alpha'));
  });

  test('more than ten files take two messages', () async {
    final media = [
      for (var i = 0; i < 12; i++) await file('$i', [i]),
    ];

    final outcome = await send('', media: media);

    expect((outcome as SendSucceeded).externalIds, hasLength(2));
  });

  test('a file that is too large is named instead', () async {
    final big = await file('big.bin', List.filled(21 << 20, 0));

    final outcome = await send('here', media: [big]);
    final alone = await send('', media: [big]);

    expect(outcome, isA<SendSucceeded>());
    expect(
      discord.posts('42').single.json['content'],
      'here\n\n[big.bin is too large for Discord]',
    );
    expect(alone, isA<SendRefused>());
  });

  test('a preview is edited and becomes the first part', () async {
    final cancel = CancelToken();
    final id = await adapter.showPreview(target, 'Thin', cancel: cancel);
    await adapter.showPreview(target, 'Thinking', current: id, cancel: cancel);
    await adapter.showPreview(target, 'Thinking', current: id, cancel: cancel);

    final outcome = await send('word ' * 500, preview: id);

    final edits = discord.calls('PATCH', '/api/channels/42/messages/$id');
    expect(edits.map((it) => it.json['content']), hasLength(2));
    expect((outcome as SendSucceeded).externalIds.first, id);
    expect(discord.posts('42'), hasLength(2), reason: 'preview and the rest');
  });

  test('a table, which Discord does not draw, is text everywhere', () async {
    const table = '| Hotel | Price |\n|---|---:|\n| Sol | 95<br>quiet |';
    const drawn = '```\nHotel | Price\n------+---------\nSol   | 95 quiet\n```';
    final cancel = CancelToken();
    final id = await adapter.showPreview(target, table, cancel: cancel);
    expect(discord.posts('42').single.json['content'], drawn);
    await send(table);
    expect(discord.posts('42').last.json['content'], drawn);
    await send('$table\n\nDone', preview: id);
    final edits = discord.calls('PATCH', '/api/channels/42/messages/$id');
    expect(edits.last.json['content'], '$drawn\n\nDone');
  });

  test('a preview that stays behind does not spoil a sent file', () async {
    discord.rest = (request) => request.method == 'DELETE'
        ? const Answer({'message': 'no'}, status: 500)
        : null;

    final outcome = await send(
      '',
      media: [
        await file('a', [1]),
      ],
      preview: '55',
    );

    expect(outcome, isA<SendSucceeded>());
    expect(discord.calls('DELETE', '/api/channels/42/messages/55'), isNotEmpty);
  });

  test('a preview that is gone is replaced by a new message', () async {
    discord.rest = (request) => request.method == 'PATCH'
        ? const Answer({'code': 10008}, status: 404)
        : null;

    final outcome = await send('final', preview: '123');

    expect((outcome as SendSucceeded).externalIds, ['9001']);
  });

  test('a preview that cannot be shown is a problem', () async {
    discord.rest = (_) => const Answer({'message': 'no'}, status: 403);

    await expectLater(
      adapter.showPreview(target, 'x', cancel: CancelToken()),
      throwsA(isA<ChannelProblem>()),
    );
  });

  test('drops a preview and shows typing without failing', () async {
    await adapter.dropPreview(target, '55', cancel: CancelToken());
    await adapter.showTyping(target, cancel: CancelToken());
    await discord.server.close(force: true);
    await adapter.dropPreview(target, '56', cancel: CancelToken());
    await adapter.showTyping(target, cancel: CancelToken());

    expect(discord.requests.map((it) => '$it'), [
      'DELETE /api/channels/42/messages/55',
      'POST /api/channels/42/typing',
    ]);
  });

  test('marks a message as seen, but not a command', () async {
    final reactions = adapter as ChannelReactions;
    await reactions.markSeen(target, '55', cancel: CancelToken());
    await reactions.markSeen(target, 'interaction:9', cancel: CancelToken());

    final request = discord.requests.single;
    expect(request.method, 'PUT');
    expect(
      Uri.decodeComponent(request.path),
      '/api/channels/42/messages/55/reactions/\u{1F440}/@me',
    );
  });
}
