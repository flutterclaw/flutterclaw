/// A chat of the app against the gateway and the runtime of the phone. Only the
/// model is scripted.
library;

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolRisk;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  setUp(() async => rig = await PhoneRig.open());

  test(
    'a new chat: the message shows at once, and the reply is written',
    () async {
      final gate = rig.model.waits(first: 'It is ', then: 'four.');
      final chat = rig.newChat();
      final viewer = Viewer(chat);
      expect(chat.timeline.value.state, TimelineState.current);
      expect(chat.details.value.ref, isNull);

      final id = chat.send(const ChatMessage(text: 'What is two and two?'));
      expect(chat.timeline.value.items.single.id, id);

      await viewer.sees(['me: What is two and two?', 'agent: It is …']);
      expect(chat.details.value.isRunning, isTrue);
      expect(chat.details.value.ref, isNotNull);

      gate.open();
      await viewer.sees(['me: What is two and two?', 'agent: It is four.']);
      await until(() => !chat.details.value.isRunning);
      expect(chat.timeline.value.items.first.id, id);
    },
  );

  test('a chat that is opened again looks the same', () async {
    rig.phone.runtime.tools.register(FakeTool('look'));
    rig.model
      ..calls('look', {'at': 'a'}, 'Let me look.')
      ..says('There it is.');
    final chat = rig.newChat();
    final viewer = Viewer(chat);
    chat.send(const ChatMessage(text: 'Where is it?'));
    const all = [
      'me: Where is it?',
      'work: "Let me look.", look done',
      'agent: There it is.',
    ];
    await viewer.sees(all);
    final ids = [for (final item in viewer.items) item.id];
    final ref = chat.details.value.ref!;
    chat.close();
    await until(() => rig.memory.page(ref) != null);

    final again = rig.openChat(ref);
    expect(again.timeline.value.state, TimelineState.remembered);
    expect([for (final item in again.timeline.value.items) item.id], ids);
    await until(() => again.timeline.value.state == TimelineState.current);
    expect(Viewer(again).said, all);
    expect([for (final item in again.timeline.value.items) item.id], ids);
  });

  test('an approval is answered in the chat', () async {
    final tool = FakeTool(
      'send_mail',
      risk: ToolRisk.outbound,
      scope: 'mail to Ben',
    );
    rig.phone.runtime.tools.register(tool);
    rig.model
      ..calls('send_mail')
      ..says('Sent.');
    final chat = rig.newChat();
    final viewer = Viewer(chat);
    chat.send(const ChatMessage(text: 'Mail Ben'));

    await until(() => viewer.items.whereType<AskItem>().isNotEmpty);
    final item = viewer.items.whereType<AskItem>().single;
    expect(item.state, isA<AskOpen>());
    expect(
      await chat.decide(item.ask as ApprovalAsk, ApprovalChoice.once),
      AskOutcome.accepted,
    );
    await viewer.sees([
      'me: Mail Ben',
      'work: send_mail done',
      'ask: AskAnswered',
      'agent: Sent.',
    ]);
    expect(tool.calls, hasLength(1));
  });

  test('what the user did not allow has not failed', () async {
    rig.phone.runtime.tools.register(
      FakeTool('send_mail', risk: ToolRisk.outbound, scope: 'mail to Ben'),
    );
    rig.model
      ..calls('send_mail')
      ..says('Then I leave it.');
    final chat = rig.newChat();
    final viewer = Viewer(chat);
    chat.send(const ChatMessage(text: 'Mail Ben'));
    await until(() => viewer.items.whereType<AskItem>().isNotEmpty);
    final item = viewer.items.whereType<AskItem>().single;
    await chat.decide(item.ask as ApprovalAsk, ApprovalChoice.deny);
    await viewer.sees([
      'me: Mail Ben',
      'work: send_mail skipped',
      'ask: AskAnswered',
      'agent: Then I leave it.',
    ]);
  });

  test('a turn is stopped, and what waits goes out afterwards', () async {
    rig.model
      ..hangs(first: 'Once upon a time')
      ..says('Fine.');
    final chat = rig.newChat();
    final viewer = Viewer(chat);
    chat.send(const ChatMessage(text: 'Tell me a story'));
    await viewer.sees(['me: Tell me a story', 'agent: Once upon a time…']);

    chat.send(const ChatMessage(text: 'Thank you'), mode: SendMode.afterThis);
    await viewer.sees([
      'me: Tell me a story',
      'agent: Once upon a time…',
      'me: Thank you (queued)',
    ]);

    await chat.stop();
    await viewer.sees([
      'me: Tell me a story',
      'agent: Once upon a time',
      'me: Thank you (held)',
    ]);

    await chat.goOn();
    await viewer.sees([
      'me: Tell me a story',
      'agent: Once upon a time',
      'me: Thank you',
      'agent: Fine.',
    ]);
  });

  test(
    'a connection that breaks in a turn loses and doubles nothing',
    () async {
      rig.phone.runtime.tools.register(FakeTool('look'));
      rig.model.calls('look', {}, 'One moment.');
      final gate = rig.model.waits(first: 'Half of', then: ' it.');
      final chat = rig.newChat();
      final viewer = Viewer(chat);
      chat.send(const ChatMessage(text: 'Go'));
      await viewer.sees([
        'me: Go',
        'work: "One moment.", look done',
        'agent: Half of…',
      ]);
      final ids = [for (final item in viewer.items) item.id];

      await rig.drop();
      await viewer.sees([
        'me: Go',
        'work: "One moment.", look done',
        'agent: Half of…',
      ]);
      gate.open();
      await viewer.sees([
        'me: Go',
        'work: "One moment.", look done',
        'agent: Half of it.',
      ]);
      expect([for (final item in viewer.items) item.id], ids);
    },
  );
}
