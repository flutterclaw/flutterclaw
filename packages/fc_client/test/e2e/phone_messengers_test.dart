/// A chat of the agent with somebody in a messenger, in which the owner writes.
library;

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show NewSession, Principal, SendRefused, SendSucceeded;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  late FakeChannels whatsapp;
  late ChatRef ref;
  late ChatHandle chat;
  late Viewer viewer;

  Future<void> open() async {
    chat = rig.openChat(ref);
    viewer = Viewer(chat);
    await until(() => chat.details.value.messenger != null);
  }

  setUp(() async {
    rig = await PhoneRig.open();
    whatsapp = FakeChannels(id: 'whatsapp');
    rig.phone.runtime.attachChannels(whatsapp);
    final session = await rig.phone.runtime.sessions.create(
      const NewSession(
        requestId: 'ana',
        source: 'whatsapp',
        key: 'agent:default:whatsapp:direct:34600111222',
        chatId: '34600111222',
        chatType: 'direct',
        contactName: 'Ana',
      ),
      by: Principal.system,
    );
    ref = ChatRef(machineId: 'phone', agentId: 'default', chatId: session.id);
    await open();
  });

  void write(String text) =>
      chat.send(ChatMessage(text: text, isShared: chat.details.value.isShared));

  List<String> sent() => [for (final message in whatsapp.sent) message.text];

  Undelivered? undelivered() =>
      viewer.items.whereType<AgentReply>().lastOrNull?.delivery;

  test('nothing leaves the app until the owner chooses it', () async {
    final details = chat.details.value;
    expect(
      details.messenger,
      const MessengerChat(channel: 'whatsapp', name: 'Ana'),
    );
    expect(details.isShared, isFalse);
    rig.model
      ..says('An old friend.')
      ..says('Good morning, Ana.');
    write('Who is she?');
    await viewer.sees(['me: Who is she?', 'agent: An old friend.']);
    expect(sent(), isEmpty);

    chat.setShared(isShared: true);
    expect(chat.details.value.isShared, isTrue);
    write('Greet her');
    await until(() => sent().isNotEmpty);
    expect(sent(), ['Good morning, Ana.']);
    expect(undelivered(), isNull);
  });

  test('the choice is remembered, and only for this chat', () async {
    chat.setShared(isShared: true);
    await rig.restartApp();
    await open();
    expect(chat.details.value.isShared, isTrue);

    final own = rig.newChat()..setShared(isShared: true);
    expect(own.details.value.messenger, isNull);
    expect(own.details.value.isShared, isFalse);

    chat.setShared(isShared: false);
    await rig.restartApp();
    await open();
    expect(chat.details.value.isShared, isFalse);
  });

  test('a message keeps the choice it was written with', () async {
    chat.setShared(isShared: true);
    rig.model.hangs();
    write('Look for a table');
    await until(() => chat.details.value.isRunning);

    // It does not become a part of what Ana gets.
    chat.setShared(isShared: false);
    rig.model.says('She will like it.');
    write('What do you think?');
    await until(
      () => viewer.items.whereType<UserMessage>().last.send is Queued,
    );
    expect(viewer.items.whereType<UserMessage>().last.wasSteering, isFalse);
    chat.setShared(isShared: true);
    await chat.stop();
    await until(
      () => switch (viewer.items.whereType<UserMessage>().last.send) {
        Queued(:final isHeld) => isHeld,
        _ => false,
      },
    );
    await chat.goOn();
    await viewer.sees([
      'me: Look for a table',
      'agent: ',
      'me: What do you think?',
      'agent: She will like it.',
    ]);
    expect(sent(), isEmpty);
  });

  test('also when it waits on this phone, over a restart', () async {
    chat.setShared(isShared: true);
    rig.isCut = true;
    await rig.drop();
    write('Greet her');
    chat.setShared(isShared: false);
    await rig.restartApp();
    rig.model.says('Good morning, Ana.');
    rig.isCut = false;
    await rig.drop();
    await until(() => sent().isNotEmpty);
    expect(sent(), ['Good morning, Ana.']);
  });

  test('another answer to the same words stays here', () async {
    chat.setShared(isShared: true);
    rig.model
      ..says('Good morning, Ana.')
      ..says('Hello, Ana.');
    write('Greet her');
    await until(() => sent().isNotEmpty && !chat.details.value.isRunning);
    await chat.regenerate();
    await viewer.sees(['me: Greet her', 'agent: Hello, Ana.']);
    expect(sent(), ['Good morning, Ana.']);
  });

  test('says at the answer that it did not arrive, until it does', () async {
    whatsapp.onSend = (_, _) async => const SendRefused('Blocked');
    chat.setShared(isShared: true);
    rig.model.says('Good morning, Ana.');
    write('Greet her');
    await until(() => undelivered() != null);
    expect(
      undelivered(),
      const Undelivered(
        channel: 'whatsapp',
        state: UndeliveredState.failed,
        reason: 'Blocked',
      ),
    );
    whatsapp.onSend = (_, _) async => const SendSucceeded(['1']);
    final deliveries = rig.phone.runtime.deliveries;
    await deliveries.retry(deliveries.open.single.id);
    await until(() => undelivered() == null);
    expect(sent(), hasLength(2));
  });
}
