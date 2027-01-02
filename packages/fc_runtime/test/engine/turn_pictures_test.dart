import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_runtime/src/store/message_store.dart';

import 'support/engine.dart';

const Set<String> _usualTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
};

/// A chat with pictures that are large or in a format of cameras.
void main() {
  late String home;
  setUp(() => home = newHome());

  Attachment pictureOf(
    String name, {
    int kilobytes = 100,
    String type = 'image/jpeg',
  }) {
    final bytes = Uint8List(kilobytes * 1000)..setAll(0, name.codeUnits);
    final hash = '${sha256.convert(bytes)}';
    final file = File('$home/media/${hash.substring(0, 2)}/$hash')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    return Attachment(
      id: hash,
      name: name,
      mimeType: type,
      blob: BlobRef(path: file.path, sha256: hash, bytes: bytes.length),
    );
  }

  /// What a phone makes of any picture: it begins with the name as well.
  List<int> shrink(String path, int side) => Uint8List(side * 200)
    ..setAll(0, const [0xff, 0xd8, 0xff])
    ..setAll(3, File(path).readAsBytesSync().take(12).toList());

  Iterable<MediaPart> mediaIn(LlmRequest request) => request.messages
      .expand((message) => message.parts)
      .expand((part) => part is ToolResultPart ? part.parts : [part])
      .whereType<MediaPart>();

  List<String> sizesIn(LlmRequest request) => [
    for (final part in mediaIn(request))
      '${part.name} ${part.blob.bytes ~/ 1000}',
  ];

  TestEngine engineOf(
    ScriptedReply Function(LlmRequest request) answer, {
    List<FakeTool> tools = const [],
    Set<String> types = _usualTypes,
    bool canCopy = true,
  }) {
    final engine = TestEngine(
      home: home,
      tools: tools,
      llm: FakeLlm(
        fallback: (request) => request.purpose == LlmPurpose.compaction
            ? FakeLlm.say('## Goal\nx')(request)
            : answer(request)(request),
      ),
    );
    engine.models.catalog = FakeCatalog(fileTypes: types);
    if (canCopy) engine.host.copiesPicture = shrink;
    return engine;
  }

  ScriptedReply fine(LlmRequest _) => FakeLlm.say('I see.');

  /// A provider with limits, for one picture and for a whole request.
  ScriptedReply Function(LlmRequest) limited({int one = 1 << 30, int? all}) =>
      (request) {
        final sizes = [for (final part in mediaIn(request)) part.blob.bytes];
        if (sizes.any((size) => size > one)) {
          return FakeLlm.fail(LlmFailure.imageTooLarge);
        }
        return sizes.fold(0, (sum, size) => sum + size) > (all ?? 1 << 30)
            ? FakeLlm.fail(LlmFailure.payloadTooLarge)
            : FakeLlm.say('I see ${sizes.length}.');
      };

  /// Messages of a chat from before there were copies.
  Future<String> oldChat(TestEngine engine, List<Attachment> pictures) async {
    final session = await engine.newSession();
    for (final file in pictures) {
      for (final role in const ['user', 'assistant']) {
        engine.store.messages.append(
          session.id,
          MessageDraft(
            role: role,
            at: engine.clock.now(),
            text: 'About ${file.name}',
            media: [
              if (role == 'user')
                MediaPart(
                  mimeType: file.mimeType,
                  name: file.name,
                  blob: file.blob,
                ),
            ],
          ),
        );
      }
    }
    return session.id;
  }

  test('a large photo is sent as one small copy for as long as the chat '
      'lives', () async {
    final engine = engineOf(fine);
    final session = await engine.newSession();
    final photo = pictureOf('bill.jpg', kilobytes: 9000);
    await engine.ask(session.id, 'How much?', attachments: [photo]);
    await engine.ask(session.id, 'Thanks');
    final sent = [
      for (final request in engine.llm.requests)
        for (final part in mediaIn(request)) part,
    ];
    expect(sent, hasLength(2));
    expect(sent.first.mimeType, 'image/jpeg');
    expect(sent.first.blob.bytes, 2048 * 200);
    expect(sent.last.blob.sha256, sent.first.blob.sha256);
    expect(engine.host.copied, hasLength(1));
    // People and tools have the photo itself.
    final kept = engine.store.messages
        .history(session.id)
        .first
        .message
        .media
        .single;
    expect(kept.blob.sha256, photo.blob.sha256);
    expect(
      engine.store.attachments.referencedHashes,
      containsAll([photo.blob.sha256, sent.first.blob.sha256]),
    );
  });

  test('a photo in a format of cameras is seen', () async {
    final engine = engineOf(fine);
    final session = await engine.newSession();
    final photo = pictureOf('IMG_1.HEIC', type: 'image/heic');
    await engine.ask(session.id, 'What is it?', attachments: [photo]);
    expect(mediaIn(engine.llm.requests.single).single.mimeType, 'image/jpeg');
    expect(engine.lastMessages.join(), isNot(contains('cannot see')));
  });

  test('small pictures and moving ones stay as they are', () async {
    final engine = engineOf(fine);
    final session = await engine.newSession();
    await engine.ask(
      session.id,
      'Look',
      attachments: [
        pictureOf('screen.png', kilobytes: 900, type: 'image/png'),
        pictureOf('cat.gif', kilobytes: 3000, type: 'image/gif'),
      ],
    );
    expect(engine.host.copied, isEmpty);
    expect(sizesIn(engine.llm.requests.single), [
      'screen.png 900',
      'cat.gif 3000',
    ]);
  });

  test('where nothing makes copies, the agent hears why it sees '
      'nothing', () async {
    for (final readsIt in const [false, true]) {
      home = newHome();
      final photo = pictureOf('IMG_1.HEIC', type: 'image/heic');
      final engine = engineOf(
        fine,
        canCopy: false,
        types: {..._usualTypes, if (readsIt) 'image/heic'},
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'What is it?', attachments: [photo]);
      final told = engine.lastMessages.join();
      expect(mediaIn(engine.llm.requests.single), hasLength(readsIt ? 1 : 0));
      expect(told, readsIt ? isNot(contains('format')) : contains('as a JPEG'));
      expect(told, isNot(contains('vision_analyze')));
    }
  });

  test('a large picture of a tool is sent as a copy', () async {
    final photo = pictureOf('map.png', kilobytes: 4000, type: 'image/png');
    final engine = engineOf(
      (request) => request.messages.any((m) => m.role == LlmRole.tool)
          ? FakeLlm.say('I see.')
          : FakeLlm.callTool('look', {}),
      tools: [
        FakeTool(
          'look',
          handler: (_, _) async => ToolResult(
            text: 'Here',
            media: [
              MediaPart(
                mimeType: photo.mimeType,
                blob: photo.blob,
                name: photo.name,
              ),
            ],
          ),
        ),
      ],
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Look');
    expect(sizesIn(engine.llm.requests.last), ['map.png 409']);
  });

  group('After a refusal', () {
    test('an old chat gets copies, and loses nothing', () async {
      final engine = engineOf(limited(all: 32000000));
      final id = await oldChat(engine, [
        for (var i = 0; i < 7; i++) pictureOf('$i.jpg', kilobytes: 5000),
      ]);
      expect((await engine.ask(id, 'Add them up')).text, 'I see 7.');
      expect((await engine.ask(id, 'Again')).text, 'I see 7.');
      expect(engine.llm.requests, hasLength(3));
    });

    test('a smaller copy comes before leaving anything out', () async {
      final engine = engineOf(limited(one: 300000));
      final session = await engine.newSession();
      final photo = pictureOf('bill.jpg', kilobytes: 9000);
      final end = await engine.ask(session.id, 'Look', attachments: [photo]);
      expect(end.text, 'I see 1.');
      expect(
        [for (final request in engine.llm.requests) ...sizesIn(request)],
        ['bill.jpg 409', 'bill.jpg 204'],
      );
    });

    test('only the oldest are left out', () async {
      final engine = engineOf(limited(all: 11000000), canCopy: false);
      final id = await oldChat(engine, [
        for (var i = 0; i < 4; i++) pictureOf('$i.jpg', kilobytes: 5000),
      ]);
      expect((await engine.ask(id, 'Add them up')).text, 'I see 2.');
      expect(sizesIn(engine.llm.requests.last), ['2.jpg 5000', '3.jpg 5000']);
      final told = engine.lastMessages.join('\n');
      expect(told, contains('cannot see "1.jpg" in this message any more'));
      expect('`vision_analyze`'.allMatches(told), hasLength(2));
    });

    test('of one picture, those that are small enough stay', () async {
      final engine = engineOf(limited(one: 7500000), canCopy: false);
      final id = await oldChat(engine, [pictureOf('menu.jpg')]);
      final end = await engine.ask(
        id,
        'And this?',
        attachments: [pictureOf('bill.jpg', kilobytes: 9000)],
      );
      expect(end.text, 'I see 1.');
      expect(sizesIn(engine.llm.requests.last), ['menu.jpg 100']);
      // The tool would only be refused the same picture again.
      expect(engine.lastMessages.join(), isNot(contains('vision_analyze')));
    });
  });
}
