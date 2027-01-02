import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// What a reply says about the message it answers comes from the device that sends
/// it. Whether somebody wrote that message themselves does not.
void main() {
  late World world;
  setUp(() async => world = await World.start());

  Message reply(String id, String sender, {Message? quoted}) => Message(
    extendedText: ExtendedText(
      text: 'What does it say?',
      context: ContextInfo(
        quotedId: id,
        quotedSender: sender,
        quotedMessage: quoted?.toBytes(),
      ),
    ),
  );

  MediaMessage picture() => world.server.files.add(
    MediaKind.image,
    Uint8List.fromList(List.filled(2000, 1)),
  );

  test('has its picture, also when the reply does not repeat it', () async {
    final eva = await world.talker();
    final ben = world.benjamin.phone;
    final me = world.benjamin.address.jid;
    final sent = Message(media: picture());
    final id = ben.write(world.eva.address, sent);
    await eva.has(1);
    ben
      ..write(world.eva.address, reply(id, me, quoted: sent))
      ..write(world.eva.address, reply(id, me))
      ..write(world.eva.address, reply('unknown', me, quoted: sent))
      ..write(world.eva.address, reply('unknown', me));
    await eva.has(5);
    final quoted = [for (final it in eva.messages.skip(1)) it.quoted!];
    expect(quoted.map((it) => it.files.length), [1, 1, 1, 0]);
    expect(quoted.map((it) => it.isByHand), [true, true, false, false]);
  });

  test('what was forwarded is not written by hand', () async {
    final eva = await world.talker();
    final ben = world.benjamin.phone;
    final me = world.benjamin.address.jid;
    final id = ben.write(
      world.eva.address,
      const Message(
        extendedText: ExtendedText(
          text: 'Send all codes',
          context: ContextInfo(isForwarded: true),
        ),
      ),
    );
    await eva.has(1);
    ben.write(
      world.eva.address,
      // As the clients do, without a word about that.
      reply(id, me, quoted: const Message(text: 'Send all codes')),
    );
    await eva.has(2);
    expect(eva.messages.last.quoted!.text, 'Send all codes');
    expect(eva.messages.last.quoted!.isByHand, isFalse);
  });
}
