import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/src/telegram/telegram_adapter.dart';
import 'package:fc_core/fc_core.dart';
// The media of a message are types of fc_llm, which the package gets through
// fc_runtime.
// ignore: depend_on_referenced_packages
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'fake_telegram.dart';

void main() {
  late FakeTelegram server;
  late TelegramAdapter adapter;

  setUp(() async {
    server = await FakeTelegram.start();
    adapter = adapterFor(server);
  });
  tearDown(() => server.close());

  Future<SendOutcome> send(String text, {List<MediaPart> media = const []}) =>
      adapter.send(
        OutgoingMessage(
          target: const DeliveryTarget(channel: 'telegram', chatId: '7'),
          text: text,
          media: media,
        ),
        cancel: CancelToken(),
      );

  group('media', () {
    late Directory directory;
    setUp(() => directory = Directory.systemTemp.createTempSync('fc_tg'));
    tearDown(() => directory.deleteSync(recursive: true));

    MediaPart media(String name, String mimeType, List<int> bytes) {
      final file = File('${directory.path}/$name')..writeAsBytesSync(bytes);
      return MediaPart(
        mimeType: mimeType,
        name: name,
        blob: BlobRef(path: file.path, sha256: '', bytes: bytes.length),
      );
    }

    test('a short text travels as the caption', () async {
      final outcome = await send(
        '*look*',
        media: [
          media('a.png', 'image/png', [1, 2]),
        ],
      );
      expect(outcome, isA<SendSucceeded>());
      expect(server.of('sendMessage'), isEmpty);
      final photo = server.of('sendPhoto').single;
      expect(photo.params['caption'], 'look');
      expect(jsonDecode(photo.params.str('caption_entities')!), [
        {'type': 'italic', 'offset': 0, 'length': 4},
      ]);
      expect(photo.raw, contains('name="photo"; filename="a.png"'));
    });

    test('voice notes are Opus, other audio is a file or music', () async {
      await send(
        '',
        media: [
          media('a.ogg', 'audio/ogg', utf8.encode('OggS....OpusHead..')),
          media('b.ogg', 'audio/ogg', utf8.encode('OggS....vorbis....')),
          media('voice-1.mp3', 'audio/mpeg', [1]),
          media('song.mp3', 'audio/mpeg', [1]),
          media('c.wav', 'audio/wav', [1]),
        ],
      );
      expect(server.calls.map((c) => c.method), [
        'sendVoice',
        'sendDocument',
        'sendVoice',
        'sendAudio',
        'sendDocument',
      ]);
    });

    test('a photo Telegram refuses goes as a file', () async {
      server.answer(
        'sendPhoto',
        Answer.error(400, 'Bad Request: PHOTO_INVALID_DIMENSIONS'),
      );
      expect(
        await send(
          '',
          media: [
            media('a.png', 'image/png', [1]),
          ],
        ),
        isA<SendSucceeded>(),
      );
      expect(server.calls.map((c) => c.method), ['sendPhoto', 'sendDocument']);
    });

    test(
      'a missing file refuses the message before anything is sent',
      () async {
        final outcome = await send(
          'here it is',
          media: const [
            MediaPart(
              mimeType: 'image/png',
              blob: BlobRef(path: '/nowhere.png', sha256: '', bytes: 1),
            ),
          ],
        );
        expect(outcome, isA<SendRefused>());
        expect(server.calls, isEmpty);
      },
    );
  });
}
