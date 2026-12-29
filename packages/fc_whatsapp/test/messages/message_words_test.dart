import 'dart:typed_data';

import 'package:fc_whatsapp/src/messages/message_reader.dart';
import 'package:fc_whatsapp/src/messages/message_words.dart';
import 'package:fc_whatsapp/src/messages/stanza_parts.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_control.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:fc_whatsapp/src/proto/message_plan_parts.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

void main() {
  test('what is no text becomes a line', () {
    final lines = {
      const Message(text: 'Hello'): 'Hello',
      const Message(extendedText: ExtendedText(text: 'Hi')): 'Hi',
      const Message(location: LocationPart(latitude: 1.5, longitude: -2)):
          '[Location: 1.5, -2.0]',
      const Message(
        location: LocationPart(latitude: 1, longitude: 2, name: 'Cafe'),
      ): '[Place: Cafe (1.0, 2.0)]',
      const Message(
        contact: ContactPart(
          name: 'Ana',
          vcard:
              'BEGIN:VCARD\r\nFN:Ana\r\n'
              'item1.TEL;waid=12025550101:+1 202 555 0101\r\nEND:VCARD',
        ),
      ): '[Contact: Ana +1 202 555 0101]',
      const Message(
        poll: PollPart(question: 'When?', options: ['Now', 'Later']),
      ): '[Poll: When?]\n- Now\n- Later',
      const Message(
        invite: GroupInvitePart(groupName: 'Trip', code: 'secret'),
      ): '[Invitation to the group Trip]',
      const Message(event: EventPart(name: 'Dinner', startsAt: 1798762000)):
          '[Event: Dinner]\n2027-01-01T00:06:40.000Z',
      const Message(media: MediaMessage(kind: MediaKind.sticker)): '[Sticker]',
    };
    for (final MapEntry(key: message, value: line) in lines.entries) {
      expect(wordsOf(Message.fromBytes(message.toBytes())), line);
      expect(isForPeople(message), isTrue);
      final wrapped = Message(
        wrapper: MessageWrapper.ephemeral,
        wrapped: message,
      );
      expect(wordsOf(wrapped), line);
    }
  });

  test('the button that somebody pressed is what they say', () {
    const message = Message(choice: 'Yes');
    expect(wordsOf(message), 'Yes');
    expect(isForPeople(message), isTrue);
  });

  test('what is for the clients is not for people', () {
    for (final message in const [
      Message(),
      Message(reaction: ReactionPart(emoji: '👍')),
      Message(protocol: ProtocolPart(kind: ProtocolKind.revoke)),
      Message(
        wrapper: MessageWrapper.edited,
        wrapped: Message(text: 'New'),
      ),
    ]) {
      expect(isForPeople(message), isFalse);
    }
  });

  test('padding hides the length and comes off again', () {
    final message = const Message(text: 'Hello').toBytes();
    for (var i = 0; i < 50; i++) {
      final long = padded(message);
      expect(long.length - message.length, inInclusiveRange(1, 16));
      expect(unpadded(long), message);
    }
    for (final wrong in [
      <int>[],
      [0],
      [17, 17],
      [1, 9],
    ]) {
      expect(() => unpadded(Uint8List.fromList(wrong)), throwsFormatException);
    }
  });

  test('the hash of the devices does not depend on their order', () {
    const devices = [
      WaAddress('12025550101'),
      WaAddress('12025550101', device: 3),
      WaAddress('12025550102', device: 12),
    ];
    final hash = participantsHash(devices);
    expect(hash, participantsHash(devices.reversed));
    expect(hash, fakeHashOf(devices));
    expect(hash, matches(RegExp(r'^2:[A-Za-z0-9+/]{8}$')));
    expect(hash, isNot(participantsHash(devices.skip(1))));
  });
}
