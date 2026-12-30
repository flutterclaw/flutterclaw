import 'dart:io';
import 'dart:typed_data';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/shared/markdown.dart';
import 'package:fc_channels/src/shared/written_out.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_files.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_format.dart';
import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_llm/fc_llm.dart' show BlobRef, MediaPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show FakeTime;
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:test/test.dart';

import 'support.dart';

String shown(String markdown) =>
    whatsAppMarkup(writtenOut(parseMarkdown(markdown)));

void main() {
  group('The marks of WhatsApp', () {
    test('stand for the styles', () {
      expect(
        shown('**bold** and *thin* and ~~gone~~'),
        '*bold* and _thin_ and ~gone~',
      );
      expect(shown('# Title\n\nText'), '*Title*\n\nText');
      expect(shown('`a*b*c`'), '`a*b*c`');
      expect(shown('```dart\nfinal a = 1;\n```'), '```final a = 1;```');
      expect(shown('***both***'), anyOf('*_both_*', '_*both*_'));
      expect(shown('- one\n- two'), '• one\n• two');
      expect(shown('> said\n> twice'), '> said\n> twice');
    });

    test('show where a link leads', () {
      expect(
        shown('[the site](https://example.org)'),
        'the site (https://example.org)',
      );
    });

    test('are left out where they would be shown as they are', () {
      expect(shown('un**believ**able'), 'unbelievable');
      expect(shown('**two\nlines**'), '*two*\n*lines*');
    });
  });

  group('With a number for the agent', () {
    late Connected agent;

    setUp(() async => agent = await Connected.open({'mode': 'number'}));

    test('a long answer goes out in parts', () async {
      final outcome = await agent.send(
        [for (var i = 0; i < 300; i++) 'Line $i of a long answer'].join('\n\n'),
      );
      final texts = [for (final it in agent.client.sent) it.message.text];
      expect(texts, hasLength(greaterThan(1)));
      expect(texts.every((text) => text.length <= 4000), isTrue);
      expect((outcome as SendSucceeded).externalIds, [
        for (final it in agent.client.sent) it.message.id,
      ]);
    });

    test('an answer in a group quotes the message it is for', () async {
      await agent.client.receive(
        'What is it?',
        from: anaNumber,
        group: const WaChatId(familyId),
        id: 'G1',
      );
      await agent.send('Rain', to: familyId, replyTo: 'G1:$anaId');
      expect(agent.sent.quoted?.key.id, 'G1');
      expect(agent.sent.quoted?.key.sender.value, anaId);
      expect(agent.sent.quoted?.text, 'What is it?');
    });

    test('takes a number in any form', () async {
      await agent.send('Hello', to: '+34 611-111-111');
      expect(agent.client.sent.single.chat.value, anaId);
      expect(await agent.send('Hello', to: 'Ana'), isA<SendRefused>());
    });

    test('finds an account that WhatsApp keeps under the other form', () async {
      final asked = <String>[];
      agent.client.onSend = (chat, _) async {
        asked.add(chat.value);
        if (chat.number != '5491123456789') {
          throw const WaNotSent(WaRefusal.noRecipient);
        }
      };
      expect(
        await agent.send('Hello', to: '+54 11 2345-6789'),
        isA<SendSucceeded>(),
      );
      expect(agent.client.sent.single.chat.number, '5491123456789');

      asked.clear();
      expect(await agent.send('Hello'), isA<SendRefused>());
      expect(asked, [anaId]);
      agent.client.onSend = (chat, _) async {
        asked.add(chat.value);
        throw const WaNotSent(WaRefusal.offline);
      };
      asked.clear();
      expect(
        await agent.send('Hello', to: '+54 11 2345-6789'),
        isA<SendDeferred>(),
      );
      expect(asked, hasLength(1));
    });

    test('says what became of a message', () async {
      Future<SendOutcome> after(WaRefusal why) {
        agent.client.onSend = (_, _) async => throw WaNotSent(why);
        return agent.send('Hello');
      }

      expect(await after(WaRefusal.offline), isA<SendDeferred>());
      expect(await after(WaRefusal.unknown), isA<SendUncertain>());
      expect(await after(WaRefusal.noRecipient), isA<SendRefused>());
      expect(
        (await after(WaRefusal.notAllowed) as SendRefused).reason,
        contains('write first'),
      );
      expect(
        (await after(WaRefusal.tooMany) as SendDeferred).retryAfter,
        isNotNull,
      );
      expect(await after(WaRefusal.upload), isA<SendDeferred>());
    });

    test('sends the same message again over the next connection when the first '
        'one ended too early', () async {
      final ids = <String>[];
      var isLost = true;
      final link = RecordingLink();
      final cancel = CancelToken();
      addTearDown(cancel.cancel);
      agent.client.onSend = (_, message) async {
        ids.add(message.id);
        if (!isLost) return;
        if (ids.length > 1) throw const WaNotSent(WaRefusal.offline);
        agent.client.drop(const WaClosed(WaEnd.lost));
        throw const WaNotSent(WaRefusal.unknown);
      };
      final sending = agent.send('Hello');
      await expectLater(agent.run, throwsA(isA<ChannelProblem>()));
      isLost = false;
      agent.adapter.run(link, cancel).ignore();
      expect(await sending, isA<SendSucceeded>());
      expect(ids.toSet(), hasLength(1));
      expect(agent.client.sent, hasLength(1));
    });

    test('is uncertain when only a part arrived', () async {
      var count = 0;
      agent.client.onSend = (_, _) async {
        if (++count >= 2) throw const WaNotSent(WaRefusal.unknown);
      };
      final outcome = await agent.send('A paragraph of words. ' * 400);
      expect(outcome, isA<SendUncertain>());
      expect(agent.client.sent, hasLength(1));
    });
  });

  test('nobody writes more than a person could', () async {
    final time = FakeTime();
    final agent = await Connected.open({'mode': 'number'}, clock: time.clock);
    for (var i = 0; i < 20; i++) {
      expect(await agent.send('$i'), isA<SendSucceeded>());
    }
    final outcome = await agent.send('too much');
    expect((outcome as SendDeferred).retryAfter, const Duration(minutes: 1));
    await time.elapse(const Duration(minutes: 1));
    expect(await agent.send('again'), isA<SendSucceeded>());
  });

  test('the agent signs in the chat with oneself, if it should', () async {
    final signed = await Connected.open({'sign_answers': true});
    await signed.send('**Done**', to: ownId);
    expect(signed.sent.text, '*Claw*\n*Done*');

    final plain = await Connected.open({'sign_answers': false});
    await plain.send('Done', to: ownId);
    expect(plain.sent.text, 'Done');

    expect(signatureOf('A*b*\n_c_  d'), '*A b c d*\n');
    expect(signatureOf(' * '), isEmpty);
  });

  group('Files', () {
    late Directory folder;
    late Connected agent;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('whatsapp');
      addTearDown(() => folder.delete(recursive: true));
      agent = await Connected.open({'mode': 'number'});
    });

    MediaPart media(String name, String mimeType, List<int> bytes) {
      final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
      return MediaPart(
        mimeType: mimeType,
        blob: BlobRef(sha256: name, path: file.path, bytes: bytes.length),
        name: name,
      );
    }

    test('a picture has its size, and the text below it', () async {
      await agent.send(
        'Look',
        media: [media('a.png', 'image/png', _png(3, 2))],
      );
      expect(agent.sent.text, 'Look');
      expect(agent.sent.file!.kind, WaFileKind.image);
      expect((agent.sent.file!.width, agent.sent.file!.height), (3, 2));
    });

    test('a recording in Opus is a voice note, with its length', () async {
      await agent.send('Listen', media: [media('a.ogg', 'audio/ogg', _ogg(3))]);
      final [text, voice] = agent.client.sent;
      expect(text.message.text, 'Listen');
      expect(voice.message.file!.kind, WaFileKind.voice);
      expect(voice.message.file!.seconds, 3);
      expect(voice.message.text, isEmpty);
    });

    test('everything else is a file with its name', () async {
      await agent.send(
        '',
        media: [
          media('r.pdf', 'application/pdf', [1]),
        ],
      );
      expect(agent.sent.file!.kind, WaFileKind.document);
      expect(agent.sent.file!.name, 'r.pdf');
      await agent.send(
        '',
        media: [
          media('x.png', 'image/png', [1, 2, 3]),
        ],
      );
      expect(agent.client.sent.last.message.file!.kind, WaFileKind.document);
    });

    test('one that is gone or empty is said', () async {
      final empty = media('e.txt', 'text/plain', const []);
      expect(await agent.send('Hi', media: [empty]), isA<SendRefused>());
      final gone = media('g.txt', 'text/plain', [1]);
      File(gone.blob.path).deleteSync();
      expect(await agent.send('Hi', media: [gone]), isA<SendRefused>());
      expect(agent.client.sent, isEmpty);
    });

    test('the size of a JPEG is found, and damage ends the search', () {
      final jpeg = Uint8List.fromList([
        0xff, 0xd8, //
        0xff, 0xe0, 0, 4, 1, 2,
        0xff, 0xc0, 0, 17, 8, 1, 0, 2, 0, 3, 0, 0, 0,
      ]);
      expect(imageSizeOf(jpeg), (512, 256));
      for (var i = 0; i < jpeg.length; i++) {
        imageSizeOf(Uint8List.sublistView(jpeg, 0, i));
      }
      expect(
        imageSizeOf(
          Uint8List.fromList([
            0xff,
            0xd8,
            0xff,
            0xe0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
          ]),
        ),
        isNull,
      );
    });
  });
}

List<int> _png(int width, int height) => [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
  0, 0, 0, width, 0, 0, 0, height,
  8, 6, 0, 0, 0,
];

/// The two pages that say how long the recording is.
List<int> _ogg(int seconds) {
  List<int> page(int samples, List<int> body) => [
    ...'OggS'.codeUnits, 0, 0, //
    ...(ByteData(8)..setUint32(0, samples, Endian.little)).buffer.asUint8List(),
    ...List.filled(12, 0),
    1, body.length,
    ...body,
  ];
  return [
    ...page(0, [...'OpusHead'.codeUnits, 1, 1, 0x38, 1, ...List.filled(7, 0)]),
    ...page(seconds * 48000 + 312, [1, 2, 3]),
  ];
}
