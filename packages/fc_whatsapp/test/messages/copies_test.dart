import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_association.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// A picture or video can come more than once, and some messages are only a part
/// of another one.
void main() {
  const album = 1, eventCover = 3, hdVideo = 5, hdPicture = 10, motion = 12;

  late World world;
  late Running eva;
  setUp(() async {
    world = await World.start();
    eva = await world.talker();
  });

  Message picture(
    int bytes, {
    String? words,
    MediaKind kind = MediaKind.image,
  }) => Message(
    media: world.server.files
        .add(kind, Uint8List.fromList(List.filled(bytes, 1)))
        .withText(words, null),
  );

  /// [content] in the envelope for messages that belong to [parent].
  Message of(
    String parent,
    Message content, {
    int kind = hdPicture,
    MessageWrapper wrapper = MessageWrapper.associatedChild,
    bool isNamedInside = false,
  }) {
    final info = MessageContextInfo(
      association: MessageAssociation(kind: kind, parentId: parent),
    );
    return Message(
      contextInfo: isNamedInside ? null : info,
      wrapper: wrapper,
      wrapped: Message(
        media: content.media,
        contextInfo: isNamedInside ? info : null,
      ),
    );
  }

  String write(Message message) =>
      world.benjamin.phone.write(world.eva.address, message);

  /// The files of what was handed over, once all before this is.
  Future<List<int?>> sizes() async {
    world.benjamin.phone.say(world.eva.address, 'done');
    await world.until(() => eva.texts.contains('done'));
    return [
      for (final message in eva.messages)
        for (final file in message.files) file.bytes,
    ];
  }

  Future<void> confirmed(String id) => world.until(
    () => world.benjamin.phone.receipts.any((receipt) => receipt['id'] == id),
  );

  test('the copy in HD is no second message, and is confirmed', () async {
    final id = write(picture(2000, words: 'What is this flower?'));
    final outside = write(of(id, picture(9000)));
    final inside = write(of(id, picture(9001), isNamedInside: true));
    expect(await sizes(), [2000]);
    expect(eva.texts.first, 'What is this flower?');
    await confirmed(outside);
    await confirmed(inside);
  });

  test('also of a video, and after the connection was lost', () async {
    final id = write(picture(2000, kind: MediaKind.video));
    await eva.has(1);
    await eva.stop();
    eva = await eva.phone.online();
    write(of(id, picture(9000, kind: MediaKind.video), kind: hdVideo));
    expect(await sizes(), isEmpty);
  });

  test('a copy is the message when the first one never came', () async {
    write(of('3EB0LOST', picture(9000)));
    expect(await sizes(), [9000]);
  });

  test('a copy is the message when the first one had no file', () async {
    final id = world.benjamin.phone.say(world.eva.address, 'Look');
    write(of(id, picture(9000)));
    expect(await sizes(), [9000]);
  });

  test('the pictures of an album and motion photos all count', () async {
    final id = write(picture(1000));
    write(of(id, picture(2000), kind: album));
    write(of(id, picture(3000), kind: album));
    write(of(id, picture(4000), kind: motion));
    expect(await sizes(), [1000, 2000, 3000, 4000]);
  });

  test('a part of another message says nothing itself', () async {
    final cover = write(of('3EB0EVENT', picture(1000), kind: eventCover));
    final option = write(
      of('3EB0POLL', picture(2000), wrapper: MessageWrapper.pollOptionImage),
    );
    expect(await sizes(), isEmpty);
    await confirmed(cover);
    await confirmed(option);
  });

  test('a copy of what the owner sends on another device', () async {
    final to = world.benjamin.address;
    final id = world.eva.phone.write(to, picture(2000));
    world.eva.phone.write(to, of(id, picture(9000)));
    expect(await sizes(), [2000]);
  });
}
