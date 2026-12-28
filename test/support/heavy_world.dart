import 'app_harness.dart';

/// A phone that was used for years, for measurements and for tests that count
/// what is built.
extension HeavyWorld on TestApp {
  /// Many chats, spread over all machines and all agents.
  void addManyChats([int count = 500]) {
    final machines = fleet.machines.value.cast<FakeMachine>();
    for (var i = 0; i < count; i++) {
      final machine = machines[i % machines.length];
      final agents = machine.agents.all.value;
      machine.addChat(
        agentId: agents[i % agents.length].id,
        chatId: 'many-$i',
        title: 'Chat $i about the garden and the roof',
        items: [
          UserMessage(id: 'q$i', text: 'What does the roof cost?'),
          AgentReply(id: 'a$i', text: 'About **12,000** for this size.'),
        ],
        lastActiveAt: now.subtract(Duration(hours: i + 1)),
        isUnread: i % 7 == 0,
      );
    }
  }

  /// A chat that began long ago. Every eighth item is a long answer.
  FakeChat addLongChat([int count = 2000, String id = 'long']) =>
      machine.addChat(
        chatId: id,
        title: 'The house',
        lastActiveAt: now,
        items: longConversation(count),
      );
}

/// [count] items with work, thoughts, code, tables and lists.
List<TimelineItem> longConversation(int count) => [
  for (var i = 0; i < count; i++)
    switch (i % 4) {
      0 => UserMessage(id: 'i$i', text: 'Question $i about the garden?'),
      1 => Work(
        id: 'i$i',
        duration: const Duration(seconds: 8),
        entries: [
          Thought(id: 'i$i-t', text: 'The garden faces south, so $i matters.'),
          for (var step = 0; step < 4; step++)
            ToolStep(id: 'i$i-$step', tool: 'read_file', target: 'notes.md'),
        ],
      ),
      2 when i % 8 == 2 => AgentReply(id: 'i$i', text: longAnswer),
      2 => AgentReply(
        id: 'i$i',
        text: 'Answer **$i**: water it twice a week.\n\n- early\n- not at noon',
      ),
      _ => ChatNotice(id: 'i$i', kind: NoticeKind.message, text: 'Note $i'),
    },
];

/// Two kilobytes with everything a technical answer has.
const longAnswer = '''
## What makes the list slow

The list builds **every row** again when *one* of them changes, because the page
listens to the whole list. Three things follow from that:

1. The work grows with the number of rows, not with what changed.
2. Pictures are decoded again when their row was thrown away.
3. The frame is late, and the finger notices it first.

| What | Before | After |
|---|---:|---:|
| Rows built | 500 | 1 |
| Time for a frame | 21 ms | 3 ms |
| Memory of the pictures | 84 MB | 12 MB |

The change is small. Give each row its own `ValueListenable`, and let the page
only know the names:

```dart
Widget build(BuildContext context) {
  final names = widget.names;
  return ListView.builder(
    itemCount: names.length,
    // One row listens to one value.
    itemBuilder: (context, index) => ValueListenableBuilder(
      valueListenable: widget.valueOf(names[index]),
      builder: (context, value, child) => Row(
        children: [Text(names[index]), Text('\$value')],
      ),
    ),
  );
}
```

> A list that knows less is a list that does less.

- Measure on a phone in *profile* mode, never in debug mode.
- Look at the [guide](https://docs.flutter.dev/perf) for the names of the tools.
- What is not on the screen needs no work at all, which is why `itemCount` with a
  builder is better than a list of children.
''';

/// The words of [text] in pieces as a model sends them, about four characters
/// each.
Iterable<String> piecesOf(String text) sync* {
  for (var i = 0; i < text.length; i += 4) {
    yield text.substring(i, i + 4 > text.length ? text.length : i + 4);
  }
}
