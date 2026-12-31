import 'package:fc_runtime/src/services/delivery/local_deliveries.dart';
import 'package:fc_runtime/src/tools/agent/send_message_tool.dart';

import '../support/tool_fixture.dart';

/// `send_message` to people who have not written, in a messenger where a person
/// is a phone number.
void main() {
  late ToolFixture fixture;
  late FakeChannels messenger;

  setUp(() {
    fixture = ToolFixture.create();
    messenger = FakeChannels(id: 'whatsapp')
      ..onChatMeant = (text) {
        final digits = text.replaceAll(RegExp('[^0-9]'), '');
        return digits.length < 7
            ? null
            : (id: '$digits@s.whatsapp.net', name: '+$digits');
      };
    fixture.kernel.channels = messenger;
    final deliveries = fixture.kernel.deliveries as LocalDeliveries..start();
    addTearDown(deliveries.stop);
  });

  Future<ToolResult> send(String target) =>
      fixture.call('send_message', {'target': target, 'message': 'I am late.'});

  test('says that it can, and where the number comes from', () {
    final description = SendMessageTool(fixture.kernel).descriptor.description;
    expect(description, contains('whatsapp:+34600000000'));
    expect(description, contains('contacts of the phone'));
    fixture.kernel.channels = FakeChannels();
    expect(
      SendMessageTool(fixture.kernel).descriptor.description,
      isNot(contains('phone number')),
    );
  });

  test('names the number and the text, and then may go out', () async {
    final result = await send('whatsapp:+34 611 111 111');
    expect(result.isError, isFalse, reason: result.text);
    final action = fixture.gate.requests.single.action;
    expect(action.action, contains('+34611111111'));
    expect(action.action, contains('I am late.'));
    expect(messenger.sent.single.target.chatId, '34611111111@s.whatsapp.net');
    expect(messenger.sent.single.isApproved, isTrue);
    expect(result.text, contains('was sent'));
  });

  test('one person has one scope, however the number is written', () async {
    await send('whatsapp:+34 611 111 111');
    await send('whatsapp:34611111111');
    await send('whatsapp:34611111111@s.whatsapp.net');
    expect(
      {for (final request in fixture.gate.requests) request.action.scope},
      {'whatsapp:34611111111@s.whatsapp.net'},
    );
  });

  test('finds the chat with somebody by their number', () async {
    fixture.session(
      source: 'whatsapp',
      chatId: '34611111111@s.whatsapp.net',
      contact: 'Ana',
    );
    await send('whatsapp:+34 611 111 111');
    expect(fixture.gate.requests.single.action.action, contains('Ana'));
  });

  test('finds the user by any id of theirs', () async {
    await fixture.configure({
      'channels': {
        'whatsapp': {
          'owners': ['34600000000@s.whatsapp.net'],
        },
      },
    });
    for (final (chat, name) in [('111@lid', 'Me'), ('222@lid', 'Ana')]) {
      fixture.session(
        source: 'whatsapp',
        chatId: chat,
        chatType: 'direct',
        contact: name,
        key: 'agent:default:whatsapp:direct:$chat',
      );
    }
    expect((await send('whatsapp')).text, contains('Say to whom'));
    messenger.onIdsOf = (_) => {'34600000000@s.whatsapp.net', '111@lid'};
    final result = await send('whatsapp');
    expect(result.isError, isFalse, reason: result.text);
    expect(fixture.gate.requests.last.action.action, contains('Me'));
    expect(messenger.sent.single.target.chatId, '111@lid');
  });

  test('says why a message did not go out', () async {
    messenger.onSend = (_, _) async =>
        const SendRefused('This number is not on WhatsApp.');
    final result = await send('whatsapp:+34611111111');
    expect(result.isError, isTrue);
    expect(result.text, contains('This number is not on WhatsApp.'));
    expect(messenger.sent, hasLength(1));
  });

  test('does not wait for a messenger that is not connected', () async {
    messenger.isOnline = false;
    final result = await send('whatsapp:+34611111111');
    expect(result.isError, isFalse);
    expect(result.text, contains('as soon as whatsapp is connected'));
    expect(messenger.sent, isEmpty);
  });

  test('attaches a file to the answer without sending or asking', () async {
    fixture.file('a.jpg').writeAsStringSync('x');
    final result = await fixture.call('send_message', {
      'action': 'attach',
      'files': ['a.jpg'],
    });
    expect(result.isError, isFalse, reason: result.text);
    expect(result.isForUser, isTrue);
    expect(result.media.single.name, 'a.jpg');
    expect(messenger.sent, isEmpty);
    expect(fixture.gate.requests, isEmpty);
  });
}
