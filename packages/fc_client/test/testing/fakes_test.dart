import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:test/test.dart';

void main() {
  test('a script plays into one timeline and ends', () async {
    final machine = FakeMachine();
    final chat = machine.addChat(title: 'Plans')
      ..pace = Duration.zero
      ..scripts = [
        [
          const Think('What is tomorrow?'),
          const UseTool('calendar', takes: Duration.zero, summary: '2 events'),
          const Answer('You have two events.'),
        ],
      ];
    chat.send(const ChatMessage(text: 'What is on tomorrow?'));
    await chat.details.changes.firstWhere((details) => !details.isRunning);

    final [message, work, reply] = chat.items;
    expect((message as UserMessage).send, isA<Sent>());
    expect((work as Work).isRunning, isFalse);
    expect(work.entries, [isA<Thought>(), isA<ToolStep>()]);
    expect((reply as AgentReply).text, 'You have two events.');
    expect(reply.isLive, isFalse);
  });

  test('a request is in the chat, on the machine and in the fleet', () async {
    final machine = FakeMachine();
    final fleet = FakeFleet([machine]);
    final chat = machine.addChat()
      ..pace = Duration.zero
      ..scripts = [
        [
          AskUser((id, chat) => ApprovalAsk(id: id, chat: chat, action: 'ls')),
          const Answer('Done.'),
        ],
      ];
    chat.send(const ChatMessage(text: 'Go'));
    final [ask] = await fleet.asks.changes.first;
    expect(
      machine.chats(const ChatFilter()).state.value.chats.single,
      isA<ChatSummary>().having((c) => c.needsAnswer, 'needsAnswer', isTrue),
    );

    expect(
      await machine.decide(ask as ApprovalAsk, ApprovalChoice.once),
      AskOutcome.accepted,
    );
    await chat.details.changes.firstWhere((details) => !details.isRunning);
    expect(fleet.asks.value, isEmpty);
    expect(chat.items.last, isA<AgentReply>());
    expect(await machine.decide(ask, ApprovalChoice.once), AskOutcome.tooLate);
  });

  test('a new chat gets its id with the first message', () async {
    final machine = FakeMachine();
    final feed = machine.chats(const ChatFilter());
    final fresh = ChatRef.unborn(machineId: machine.id, agentId: 'default');
    final chat = machine.openChat('default', fresh.chatId)..scripts = [];
    expect(chat.timeline.value.state, TimelineState.current);
    expect(chat.details.value.ref, isNull);
    expect(feed.state.value.chats, isEmpty);

    chat.send(const ChatMessage(text: 'Hello'));
    final born = chat.details.value.ref!;
    expect(born.isUnborn, isFalse);
    expect(feed.state.value.chats.single.ref, born);
    expect(machine.openChat('default', born.chatId), same(chat));
    expect(machine.openChat('default', fresh.chatId), same(chat));
  });

  test('the feed of all machines is sorted and follows them', () async {
    final a = FakeMachine(id: 'a');
    final b = FakeMachine(id: 'b');
    a.addChat(title: 'old', lastActiveAt: DateTime(2026));
    b.addChat(title: 'new', lastActiveAt: DateTime(2026, 2));
    final feed = FakeFleet([a, b]).chats(const ChatFilter());
    List<String?> titles() => [
      for (final chat in feed.state.value.chats) chat.title,
    ];
    expect(titles(), ['new', 'old']);

    await a.setPinned(a.allChats.single.ref, pinned: true);
    await pumpEventQueue();
    expect(titles(), ['old', 'new']);
    feed.close();
  });

  test('stopping leaves nothing running', () async {
    final chat = FakeMachine().addChat()
      ..scripts = [
        [const UseTool('terminal', takes: Duration(milliseconds: 50))],
      ];
    chat.send(const ChatMessage(text: 'Go'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await chat.stop();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(chat.details.value.isRunning, isFalse);
    expect(chat.items.whereType<Work>().single.isRunning, isFalse);
  });
}
