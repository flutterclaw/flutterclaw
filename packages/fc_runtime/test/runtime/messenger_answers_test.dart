import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What the conversation says about an answer that is for a messenger too.
void main() {
  late TestRuntime phone;
  late FakeChannels channels;
  late String chat;

  const ana = DeliveryTarget(channel: 'whatsapp', chatId: 'ana');

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    channels = FakeChannels(id: 'whatsapp');
    phone.runtime.attachChannels(channels);
    chat = (await phone.newSession(source: 'whatsapp')).id;
  });

  JsonMap? fate() => phone.runtime.sessions
      .messages(chat, const MessageQuery())
      .messages
      .lastWhere((message) => message.role == 'assistant')
      .displayData
      .object('delivery');

  Future<void> revised([int count = 1]) async {
    while (phone.events.whereType<MessageRevised>().length < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('nothing, when it went out', () async {
    phone.model.says('We are open.');
    await phone.ask('Are we open?', sessionId: chat, deliver: ana);
    while (phone.runtime.deliveries.open.isNotEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(channels.sent.single.text, 'We are open.');
    expect(fate(), isNull);
    expect(phone.events.whereType<MessageRevised>(), isEmpty);
  });

  test('that it was refused, and why', () async {
    channels.onSend = (_, _) async => const SendRefused('Blocked');
    phone.model.says('We are open.');
    await phone.ask('Are we open?', sessionId: chat, deliver: ana);
    await revised();
    expect(fate(), {
      'channel': 'whatsapp',
      'status': 'failed',
      'reason': 'Blocked',
    });

    channels.onSend = (_, _) async => const SendSucceeded(['1']);
    await phone.runtime.deliveries.retry(
      phone.runtime.deliveries.open.single.id,
    );
    await revised(3);
    expect(fate(), isNull);
  });

  test('that it waits, for as long as the messenger is away', () async {
    channels.isOnline = false;
    phone.model.says('We are open.');
    await phone.ask('Are we open?', sessionId: chat, deliver: ana);
    await revised();
    expect(fate(), {'channel': 'whatsapp', 'status': 'waiting'});
    channels.isOnline = true;
    await revised(2);
    expect(fate(), isNull);
    expect(channels.sent, hasLength(1));
  });

  test('that nobody knows, at the answer it is about', () async {
    channels.onSend = (_, _) async => const SendUncertain('No answer');
    phone.model
      ..says('We are open.')
      ..says('Only for you.');
    await phone.ask('Are we open?', sessionId: chat, deliver: ana);
    await revised();
    await phone.ask('And who is Ana?', sessionId: chat);
    expect(fate(), isNull);
    final first = phone.runtime.sessions
        .messages(chat, const MessageQuery())
        .messages
        .firstWhere((message) => message.role == 'assistant');
    expect(first.displayData.object('delivery')?['status'], 'unknown');
    expect(channels.sent, hasLength(1));
  });
}
