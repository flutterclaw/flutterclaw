import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/src/signal/signal_adapter.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/secrets.dart';
import '../telegram/fake_telegram.dart' show FakeLink;
import 'fake_signal.dart';

void main() {
  late FakeSignal server;

  setUp(() async => server = await FakeSignal.start());
  tearDown(() => server.close());

  SignalAdapter open() => const SignalChannel().open(signalSetup(server.url));

  group('sending', () {
    const chat = DeliveryTarget(
      channel: 'signal',
      chatId: friendUuid,
      replyTo: '1800000000000:$friendUuid',
    );

    Future<SendOutcome> send(
      String text, {
      DeliveryTarget target = chat,
      List<MediaPart> media = const [],
      bool isSilent = false,
    }) => open().send(
      OutgoingMessage(
        target: target,
        text: text,
        media: media,
        isSilent: isSilent,
      ),
      cancel: CancelToken(),
    );

    test('styled, quoting, with the id Signal gives', () async {
      final outcome = await send('**Yes**, 2*3', isSilent: true);
      expect((outcome as SendSucceeded).externalIds, ['1800000000000']);
      expect(server.of('/v2/send').single.json, {
        'number': ownNumber,
        'recipients': [friendUuid],
        'message': r'**Yes**, 2\*3',
        'text_mode': 'styled',
        'quote_timestamp': 1800000000000,
        'quote_author': friendUuid,
        'notify_self': false,
      });
    });

    test('files travel with the first part', () async {
      final directory = Directory.systemTemp.createTempSync('fc_signal');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/x')..writeAsBytesSync([1, 2, 3]);
      final outcome = await send(
        'word ' * 900,
        media: [
          MediaPart(
            mimeType: 'application/pdf',
            name: 'my "1/2";.pdf',
            blob: BlobRef(path: file.path, sha256: '', bytes: 3),
          ),
        ],
      );
      expect((outcome as SendSucceeded).externalIds, hasLength(3));
      final [first, second, _] = server.of('/v2/send');
      expect(first.json['base64_attachments'], [
        'data:application/pdf;filename="my _1_2__.pdf";base64,AQID',
      ]);
      expect(second.json, isNot(contains('base64_attachments')));
      expect(second.json, isNot(contains('quote_timestamp')));
    });

    test('a missing file and an empty message send nothing', () async {
      expect(await send('  '), isA<SendRefused>());
      expect(
        await send(
          'x',
          media: const [
            MediaPart(
              mimeType: 'image/png',
              blob: BlobRef(path: '/nowhere', sha256: '', bytes: 1),
            ),
          ],
        ),
        isA<SendRefused>(),
      );
      expect(server.of('/v2/send'), isEmpty);
    });

    test('every failure is an outcome', () async {
      for (final (status, body, outcome) in [
        (429, {'error': 'slow down'}, isA<SendDeferred>()),
        (400, {'error': 'Rate limit exceeded'}, isA<SendDeferred>()),
        (
          400,
          {'error': 'java.net.SocketTimeoutException'},
          isA<SendUncertain>(),
        ),
        (
          400,
          {
            'error':
                'INFO  SignalAccount - ${'waiting ' * 40}\n'
                'Failed to send message: chat.signal.org '
                '(UnknownHostException)',
          },
          isA<SendUncertain>().having(
            (it) => it.reason,
            'reason',
            contains('Details: Failed to send message'),
          ),
        ),
        (
          400,
          {'error': 'Failed to send message: x (AttachmentInvalidException)'},
          isA<SendRefused>(),
        ),
        (
          400,
          {'error': 'The user $friend is not registered.'},
          isA<SendRefused>(),
        ),
        (
          400,
          {'error': 'User $ownNumber is not registered.'},
          isA<SendDeferred>(),
        ),
        (400, {'error': 'Invalid recipient'}, isA<SendRefused>()),
        (401, null, isA<SendDeferred>()),
        (500, null, isA<SendUncertain>()),
        (201, {'nonsense': true}, isA<SendUncertain>()),
        (0, null, isA<SendUncertain>()),
        (
          201,
          [
            {
              'timestamp': '5',
              'errors': {
                'recipients': [
                  {'uuid': friendUuid, 'reason': 'UNREGISTERED_FAILURE'},
                ],
              },
            },
          ],
          isA<SendRefused>(),
        ),
        (
          201,
          [
            {
              'timestamp': '6',
              'errors': {
                'recipients': [
                  {'uuid': friendUuid, 'reason': 'NETWORK_FAILURE'},
                ],
              },
            },
          ],
          isA<SendUncertain>(),
        ),
      ]) {
        server.answer('/v2/send', status, body);
        expect(await send('x'), outcome, reason: '$status $body');
      }
      expect(server.of('/v2/send'), hasLength(14), reason: 'no retries');
    });

    test('a group member that was not reached does not repeat it', () async {
      server.answer('/v2/send', 201, [
        {
          'timestamp': '5',
          'errors': {
            'recipients': [
              {'uuid': 'bo', 'reason': 'UNREGISTERED_FAILURE'},
            ],
          },
        },
      ]);
      expect(
        await send(
          'x',
          target: const DeliveryTarget(channel: 'signal', chatId: 'group.a'),
        ),
        isA<SendSucceeded>(),
      );
    });

    test('a server that cannot be reached has not sent anything', () async {
      final adapter = open();
      await server.close();
      final outcome = await adapter.send(
        const OutgoingMessage(target: chat, text: 'x'),
        cancel: CancelToken(),
      );
      expect(outcome, isA<SendDeferred>());
      server = await FakeSignal.start();
    });

    test('typing is shown to others, not in a note to self', () async {
      server.mode = 'json-rpc';
      final adapter = open();
      await adapter.sync(FakeLink(), CancelToken());
      await adapter.showTyping(chat, cancel: CancelToken());
      await adapter.showTyping(
        const DeliveryTarget(channel: 'signal', chatId: ownNumber),
        cancel: CancelToken(),
      );
      final typing = server.of('/v1/typing-indicator').single;
      expect(typing.method, 'PUT');
      expect(typing.json, {'recipient': friendUuid});
      server.answer('/v1/typing-indicator', 400, {'error': 'no'});
      await adapter.showTyping(chat, cancel: CancelToken());
    });

    test('a message is marked as seen, by its time and author', () async {
      server.mode = 'json-rpc';
      final adapter = open();
      await adapter.sync(FakeLink(), CancelToken());
      await adapter.markSeen(
        chat,
        '1700000000000:$friendUuid',
        cancel: CancelToken(),
      );
      await adapter.markSeen(chat, 'unknown', cancel: CancelToken());
      final sent = server.of('/v1/reactions').single;
      expect(sent.method, 'POST');
      expect(sent.json, {
        'recipient': friendUuid,
        'reaction': '\u{1F440}',
        'target_author': friendUuid,
        'timestamp': 1700000000000,
      });
    });

    test('typing holds no answer back when commands wait in line', () async {
      final adapter = open();
      await adapter.sync(FakeLink(), CancelToken());
      await adapter.showTyping(chat, cancel: CancelToken());
      expect(server.of('/v1/typing-indicator'), isEmpty);
    });

    test('there are no previews and no buttons', () async {
      final adapter = open();
      expect(
        await adapter.showPreview(chat, 'x', cancel: CancelToken()),
        isNull,
      );
      expect(const SignalChannel().traits.hasButtons, isFalse);
      expect(
        () => adapter.ask(chat, 'x', const [], cancel: CancelToken()),
        throwsUnsupportedError,
      );
    });
  });

  test('the sign-in is in no log, problem or outcome', () async {
    final url = server.url.replaceFirst('//', '//owner:hush-in-address@');
    const chat = DeliveryTarget(channel: 'signal', chatId: friendUuid);
    final adapters = [
      const SignalChannel().open(
        signalSetup(server.url, login: 'owner:hush-in-login'),
      ),
      const SignalChannel().open(signalSetup(url)),
    ];
    final said = <String>[];
    for (final isBroken in [false, true]) {
      if (isBroken) await server.close();
      server.isBroken = true;
      for (final adapter in adapters) {
        said.addAll(await complaintsOf(adapter, FakeLink(), chat));
      }
    }

    expect(said.join(), contains('ChannelProblem'));
    expect(said.join(), isNot(contains('hush')));
    expect(
      said.join(),
      isNot(contains(base64.encode('owner:hush-in-login'.codeUnits))),
    );
  });
}
