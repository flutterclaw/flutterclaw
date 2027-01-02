import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken, CancelledException;
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/media/media_net.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:test/test.dart';

import '../support/world.dart';

Uint8List contentOf(int length, [int seed = 1]) {
  final random = Random(seed);
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

void main() {
  late World world;
  late Running eva;
  setUp(() async {
    world = await World.start();
    eva = await world.talker();
  });

  Future<Uint8List> fetch(WaFile file, [CancelToken? cancel]) async {
    final parts = BytesBuilder();
    final stream = eva.client.download(file, cancel ?? CancelToken.never);
    await stream.forEach(parts.add);
    return parts.takeBytes();
  }

  /// Benjamin sends [media], and Eva gets it as a file.
  Future<WaFile> receive(MediaMessage media) async {
    world.benjamin.phone.write(world.eva.address, Message(media: media));
    await eva.has(1);
    return eva.messages.single.files.single;
  }

  Future<Uint8List> fetchAfter(void Function(MediaMessage media) change) async {
    final media = world.server.files.add(MediaKind.image, contentOf(5000));
    final file = await receive(media);
    change(media);
    return fetch(file);
  }

  final isDamaged = throwsA(
    isA<WaFileGone>().having((e) => e.isDamaged, 'damaged', isTrue),
  );
  final isGone = throwsA(
    isA<WaFileGone>().having((e) => e.isDamaged, 'damaged', isFalse),
  );

  group('a file that arrives', () {
    test('of any length', () async {
      final lengths = [0, 1, 15, 16, 17, 100000];
      for (final (index, length) in lengths.indexed) {
        final content = contentOf(length, length);
        world.benjamin.phone.write(
          world.eva.address,
          Message(media: world.server.files.add(MediaKind.document, content)),
        );
        await eva.has(index + 1);
        final file = eva.messages.last.files.single;
        expect(file.kind, WaFileKind.document);
        expect(file.bytes, length);
        expect(await fetch(file), content);
      }
    });

    test('with a caption, and as a voice note', () async {
      final files = world.server.files;
      world.benjamin.phone
        ..write(
          world.eva.address,
          Message(
            media: files.add(MediaKind.image, contentOf(9), caption: 'Look'),
          ),
        )
        ..write(
          world.eva.address,
          Message(
            media: files.add(
              MediaKind.audio,
              contentOf(9),
              mimeType: 'audio/ogg; codecs=opus',
              isVoice: true,
            ),
          ),
        );
      await eva.has(2);
      expect(eva.texts, ['Look', '']);
      final voice = eva.messages.last.files.single;
      expect(voice.kind, WaFileKind.voice);
      expect(await fetch(voice), contentOf(9));
    });

    test(
      'is damaged at the beginning',
      () => expectLater(
        fetchAfter((media) => world.server.files.damage(media, 0)),
        isDamaged,
      ),
    );

    test(
      'is damaged in its MAC',
      () => expectLater(
        fetchAfter((media) => world.server.files.damage(media, -1)),
        isDamaged,
      ),
    );

    test(
      'was cut',
      () => expectLater(
        fetchAfter((media) => world.server.files.cut(media, 1000)),
        isDamaged,
      ),
    );

    test(
      'is not there any more',
      () => expectLater(
        fetchAfter((media) => world.server.files.remove(media)),
        isGone,
      ),
    );

    test('is longer than the sender said', () async {
      final media = world.server.files.add(
        MediaKind.image,
        contentOf(200000),
        size: 100,
      );
      await expectLater(fetch(await receive(media)), isDamaged);
    });

    test('is at another server when the first is busy', () async {
      final media = world.server.files.add(MediaKind.image, contentOf(50));
      final file = await receive(media);
      world.server.files.refusals.add(503);
      expect(await fetch(file), contentOf(50));
      expect(world.server.files.lookups, 1);
    });

    test(
      'is gone when every server refuses it, but not when one is busy',
      () async {
        final media = world.server.files.add(MediaKind.image, contentOf(50));
        final file = await receive(media);
        world.server.files.refusals.addAll([403, 403, 403]);
        await expectLater(fetch(file), isGone);
        world.server.files.refusals
          ..clear()
          ..addAll([503, 403, 403]);
        await expectLater(fetch(file), throwsA(isA<IOException>()));
      },
    );

    test('is never fetched from anywhere else', () async {
      const net = MediaNet();
      for (final (host, path) in [
        ('evil.example', '/file'),
        ('whatsapp.net.evil.example', '/file'),
        ('mmg.whatsapp.net@evil.example', '/file'),
        ('mmg.whatsapp.net:80', '/file'),
        ('mmg.whatsapp.net', '@evil.example/file'),
        ('mmg.whatsapp.net', '//evil.example/file'),
        ('mmg.whatsapp.net', '.evil.example/file'),
        ('mmg.whatsapp.net', r'/\evil.example/file'),
      ]) {
        expect(net.place(host, path), isNull, reason: '$host $path');
      }
      expect('${net.place('mmg.whatsapp.net', '/v/a?b=c')}', isNotEmpty);
      expect(net.mayAsk(Uri.parse('http://mmg.whatsapp.net/a')), isFalse);

      final media = world.server.files.add(MediaKind.image, contentOf(50));
      world.server.files.redirects[media.path!] = 'http://127.0.0.2/file';
      await expectLater(fetch(await receive(media)), throwsA(anything));
    });

    test('nobody wants it any more', () async {
      final media = world.server.files.add(MediaKind.image, contentOf(50));
      final file = await receive(media);
      final cancel = CancelToken()..cancel();
      await expectLater(
        fetch(file, cancel),
        throwsA(isA<CancelledException>()),
      );
      expect(world.server.files.requests, isEmpty);
    });
  });

  group('a file that is sent', () {
    Future<WaSent> send(WaUpload upload, {String text = '', String? id}) =>
        eva.send(
          world.benjamin.address,
          WaOutgoing(id: id ?? newWaMessageId(), text: text, file: upload),
        );

    MediaMessage arrived() =>
        world.benjamin.phone.received.last.message.content.media!;

    test('a picture', () async {
      await send(
        WaUpload(
          kind: WaFileKind.image,
          mimeType: 'image/png',
          content: contentOf(300000),
          width: 20,
          height: 10,
        ),
        text: 'Look',
      );
      final media = arrived();
      expect(media.kind, MediaKind.image);
      expect((media.width, media.height), (20, 10));
      expect(media.caption, 'Look');
      expect(world.server.files.open(media), contentOf(300000));
      final stanza = world.eva.linked.single.connection!.heard.lastWhere(
        (stanza) => stanza.tag == 'message',
      );
      expect(stanza['type'], 'media');
      final enc = stanza.child('participants')!.children.first.child('enc')!;
      expect(enc['mediatype'], 'image');
    });

    test('a voice note', () async {
      await send(
        WaUpload(
          kind: WaFileKind.voice,
          mimeType: 'audio/ogg; codecs=opus',
          content: contentOf(100),
          seconds: 3,
        ),
      );
      final media = arrived();
      expect(media.isVoice, isTrue);
      expect(media.seconds, 3);
      expect(world.server.files.open(media), contentOf(100));
    });

    test('goes to the next server, and asks for new places', () async {
      final files = world.server.files;
      final upload = WaUpload(
        kind: WaFileKind.document,
        mimeType: 'application/pdf',
        content: contentOf(100),
        name: 'plan.pdf',
      );
      files.refusals.add(500);
      await send(upload);
      expect(files.requests, hasLength(2));
      expect(arrived().name, 'plan.pdf');

      files.auth = 'another';
      await send(upload);
      expect(files.lookups, 2);

      files.refusals.addAll([500, 500, 500, 500]);
      await expectLater(
        send(upload),
        throwsA(isA<WaNotSent>().having((e) => e.why, 'why', WaRefusal.upload)),
      );
    });

    test('is not brought twice for the same message', () async {
      final upload = WaUpload(
        kind: WaFileKind.image,
        mimeType: 'image/png',
        content: contentOf(100),
      );
      await send(upload, id: 'ONCE');
      final posts = world.server.files.requests.length;
      await send(upload, id: 'ONCE');
      expect(world.server.files.requests, hasLength(posts));
    });
  });
}
