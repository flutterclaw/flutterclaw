/// What a chat shows when the app, the server or the connection goes away.
library;

import 'dart:async';

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult, ToolRisk;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  late ChatHandle chat;
  late Viewer viewer;
  setUp(() async {
    rig = await PhoneRig.open();
    chat = rig.newChat();
    viewer = Viewer(chat);
  });

  String say(String text, {ChatHandle? to}) =>
      (to ?? chat).send(ChatMessage(text: text));

  List<String> idsOf(Viewer viewer) => [
    for (final item in viewer.items) item.id,
  ];

  /// Closes the chat, starts the app again and opens the chat.
  Future<Viewer> restart() async {
    final ref = chat.details.value.ref!;
    chat.close();
    await rig.restartApp();
    return Viewer(rig.openChat(ref));
  }

  /// A tool with effects that begins and never ends.
  Future<void> beginMail() async {
    final started = Completer<void>();
    rig.phone.runtime.tools.register(
      FakeTool(
        'send_mail',
        risk: ToolRisk.outbound,
        handler: (_, context) {
          started.complete();
          return context.cancel.race(Completer<ToolResult>().future);
        },
      ),
    );
    rig.model.calls('send_mail');
    say('Write to Ben');
    await until(() => viewer.items.whereType<AskItem>().isNotEmpty);
    final ask = viewer.items.whereType<AskItem>().single.ask as ApprovalAsk;
    expect(await chat.decide(ask, ApprovalChoice.once), AskOutcome.accepted);
    await started.future;
  }

  group('the app is started again', () {
    test('while the agent writes', () async {
      final gate = rig.model.waits(first: 'One, ', then: 'two.');
      say('Count');
      await viewer.sees(['me: Count', 'agent: One, …']);
      final ids = idsOf(viewer);

      final again = await restart();
      await again.sees(['me: Count', 'agent: One, …']);
      expect(idsOf(again), ids);
      gate.open();
      await again.sees(['me: Count', 'agent: One, two.']);
      await until(() => !again.chat.details.value.isRunning);
      expect(idsOf(again), ids);
    });

    test('while a tool works', () async {
      final result = Completer<ToolResult>();
      rig.phone.runtime.tools.register(
        FakeTool('look', handler: (_, _) => result.future),
      );
      rig.model
        ..calls('look', {}, 'Let me see.')
        ..says('It rains.');
      say('How is the weather?');
      const running = [
        'me: How is the weather?',
        'work: "Let me see.", look running…',
      ];
      await viewer.sees(running);
      final ids = idsOf(viewer);

      final again = await restart();
      await again.sees(running);
      expect(idsOf(again), ids);
      result.complete(const ToolResult(text: 'Rain'));
      await again.sees([
        'me: How is the weather?',
        'work: "Let me see.", look done',
        'agent: It rains.',
      ]);
      expect(idsOf(again).take(2), ids);
    });

    test('while it waits for an approval', () async {
      rig.phone.runtime.tools.register(
        FakeTool('send_mail', risk: ToolRisk.outbound),
      );
      rig.model
        ..calls('send_mail')
        ..says('Sent.');
      say('Write to Ben');
      await until(() => viewer.items.whereType<AskItem>().isNotEmpty);
      final ids = idsOf(viewer);

      final again = await restart();
      await until(() => again.items.whereType<AskItem>().isNotEmpty);
      expect(idsOf(again), ids);
      final ask = again.items.whereType<AskItem>().single.ask as ApprovalAsk;
      expect(
        await again.chat.decide(ask, ApprovalChoice.once),
        AskOutcome.accepted,
      );
      await again.sees([
        'me: Write to Ben',
        'work: send_mail done',
        'ask: AskAnswered',
        'agent: Sent.',
      ]);
    });
  });

  group('the server dies', () {
    test('while the model talks: the turn is taken up again', () async {
      final gate = rig.model.waits(first: 'The answer ');
      final id = say('Why?');
      await gate.reached;
      await viewer.sees(['me: Why?', 'agent: The answer …']);
      rig.model.says('The answer is 42.');
      await rig.crashServer();
      await viewer.sees(['me: Why?', 'agent: The answer is 42.']);
      await until(() => !chat.details.value.isRunning);
      expect(viewer.items.first.id, id);
      expect(idsOf(await restart()), idsOf(viewer));
    });

    test('with messages in line: they are still in line', () async {
      final gate = rig.model.waits(first: 'Fir');
      say('One');
      await gate.reached;
      final second = chat.send(
        const ChatMessage(text: 'Two'),
        mode: SendMode.afterThis,
      );
      await viewer.sees(['me: One', 'agent: Fir…', 'me: Two (queued)']);
      rig.model
        ..says('First.')
        ..says('Second.');
      await rig.crashServer();
      await viewer.sees([
        'me: One',
        'agent: First.',
        'me: Two',
        'agent: Second.',
      ]);
      expect(viewer.items[2].id, second);
    });

    test('in a tool with effects: the user says what becomes of it', () async {
      await beginMail();
      await rig.crashServer();
      await until(
        () => viewer.said.firstOrNull == 'me: Write to Ben (uncertain)',
      );
      expect(chat.details.value.isRunning, isFalse);
      expect(viewer.said.where((line) => line.contains('running')), isEmpty);

      rig.model.says('It may have been sent.');
      final id = viewer.items.first.id;
      chat.resend(id);
      await until(() => viewer.said.last == 'agent: It may have been sent.');
      await until(() => !chat.details.value.isRunning);
      expect(viewer.said.where((line) => line.contains('uncertain')), isEmpty);
      expect(
        rig.model.requests.last.messages.where(
          (message) => message.text.contains('Write to Ben'),
        ),
        isNotEmpty,
      );
    });
  });

  group('nobody answers', () {
    test('messages wait, and can be taken back', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      await until(() => !chat.details.value.isRunning);
      rig.isCut = true;
      await rig.drop();
      final first = say('First');
      final second = say('Second');
      await viewer.sees([
        'me: Hello',
        'agent: ok',
        'me: First (waiting)',
        'me: Second (waiting)',
      ]);
      expect((await chat.takeBack(first))?.text, 'First');
      await viewer.sees(['me: Hello', 'agent: ok', 'me: Second (waiting)']);

      rig.isCut = false;
      rig.machine.retry();
      await viewer.sees(['me: Hello', 'agent: ok', 'me: Second', 'agent: ok']);
      expect(viewer.items[2].id, second);
    });

    test('a new chat waits, also when the app is started again', () async {
      rig.isCut = true;
      await rig.drop();
      final id = say('Hello');
      await viewer.sees(['me: Hello (waiting)']);
      final waiting = rig.outbox.unborn('phone').value.single;
      expect(waiting.isUnborn, isTrue);
      chat.close();

      await rig.restartApp();
      rig.isCut = false;
      rig.machine.retry();
      final again = Viewer(rig.openChat(waiting));
      expect(again.items.single.id, id);
      await again.sees(['me: Hello', 'agent: ok']);
      expect(again.items.first.id, id);
      final ref = again.chat.details.value.ref!;
      expect(ref.isUnborn, isFalse);
      final other = Viewer(rig.openChat(ref));
      expect(other.said, again.said);
    });

    test('a lost answer does not send a message twice', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      for (final word in ['one', 'two', 'three', 'four', 'five']) {
        say(word);
        await rig.drop();
      }
      await until(
        () =>
            viewer.items.whereType<UserMessage>().length == 6 &&
            viewer.items.whereType<UserMessage>().every(
              (message) => message.send is Sent,
            ) &&
            !chat.details.value.isRunning,
      );
      expect(
        [
          for (final item in viewer.items)
            if (item is UserMessage) item.text,
        ],
        ['Hello', 'one', 'two', 'three', 'four', 'five'],
      );
      final again = await restart();
      await until(
        () => again.chat.timeline.value.state == TimelineState.current,
      );
      expect(again.said, viewer.said);
    });
  });

  test('two places that show one chat share it', () async {
    say('Hello');
    await viewer.sees(['me: Hello', 'agent: ok']);
    final ref = chat.details.value.ref!;
    final other = rig.openChat(ref);
    expect(other.timeline.value, same(chat.timeline.value));
    chat.close();
    other.send(const ChatMessage(text: 'Still here?'));
    await Viewer(other)
        .sees(['me: Hello', 'agent: ok', 'me: Still here?', 'agent: ok']);
  });

  test('a long chat is loaded page by page', () async {
    final session = await rig.phone.newSession();
    for (var i = 0; i < 90; i++) {
      await rig.phone.ask('Message $i', sessionId: session.id);
    }
    final ref = ChatRef(
      machineId: 'phone',
      agentId: 'default',
      chatId: session.id,
    );
    final long = Viewer(rig.openChat(ref));
    await until(() => long.chat.timeline.value.state == TimelineState.current);
    expect(long.chat.timeline.value.hasOlder, isTrue);
    expect(long.items.length, lessThan(180));
    expect(long.said.last, 'agent: ok');
    while (long.chat.timeline.value.hasOlder) {
      final before = [...long.items];
      await long.chat.loadOlder();
      expect(long.items.length, greaterThan(before.length));
      expect(
        long.items.sublist(long.items.length - before.length),
        orderedEquals([for (final item in before) same(item)]),
      );
    }
    expect(long.said, [
      for (var i = 0; i < 90; i++) ...['me: Message $i', 'agent: ok'],
    ]);
  });
}
