import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:fc_whatsapp/src/proto/proto_writer.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// What a program in place of WhatsApp can put into a message that is encrypted
/// as it should be.
void main() {
  test('no content of a message holds back the next one', () async {
    final world = await World.start();
    final eva = await world.talker();
    final random = Random(7);
    final context = ContextInfo(
      quotedId: 'Q',
      quotedSender: world.eva.address.jid,
      quotedMessage: const Message(text: 'Before').toBytes(),
      mentions: [world.eva.address.jid, 'nonsense', ''],
      expiration: 7,
    );
    final samples = [
      const Message(text: 'Hello'),
      Message(
        extendedText: ExtendedText(text: 'Hello', context: context),
        contextInfo: MessageContextInfo(secret: fakeBytes(32)),
      ),
      Message(
        media: MediaMessage(
          kind: MediaKind.document,
          mimeType: 'text/plain',
          name: '../../etc/passwd',
          key: fakeBytes(32),
          hash: fakeBytes(32),
          encryptedHash: fakeBytes(32),
          path: '/v/t62',
          size: 12,
        ),
      ),
      Message(
        reaction: ReactionPart(
          key: MessageKey(chat: world.eva.address.jid, isFromMe: true, id: 'R'),
          emoji: 'x',
        ),
      ),
    ].map((message) => message.toBytes()).toList();
    Uint8List broken() {
      final bytes = Uint8List.fromList(samples[random.nextInt(samples.length)]);
      for (var i = random.nextInt(4) + 1; i > 0; i--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      return random.nextInt(4) > 0
          ? bytes
          : bytes.sublist(0, random.nextInt(bytes.length) + 1);
    }

    for (var i = 0; i < 400; i++) {
      world.benjamin.phone.writeBytes(world.eva.address, broken());
    }
    var nested = Uint8List.fromList(samples.first);
    for (var i = 0; i < 200; i++) {
      nested =
          (ProtoWriter()
                ..bytes(37, (ProtoWriter()..bytes(1, nested)).toBytes()))
              .toBytes();
    }
    world.benjamin.phone
      ..writeBytes(world.eva.address, nested)
      ..say(world.eva.address, 'The end');
    await world.until(
      () =>
          eva.texts.contains('The end') &&
          world.eva.linked.single.queue.isEmpty,
    );
    expect(eva.isOver, isFalse);
    expect(eva.phone.db.select('SELECT 1 FROM inbox'), isEmpty);
  });
}
