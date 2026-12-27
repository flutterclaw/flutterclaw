import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/lines/chat_line.dart';
import 'package:flutterclaw/features/chat/lines/chat_lines.dart';
import 'package:flutterclaw/features/chat/lines/pending.dart';

import 'support.dart';

const _agent = AgentSummary(machineId: 'm', id: 'a', name: 'Molty');
final _now = DateTime(2026, 3, 18, 9, 41);

Timeline _timeline(List<TimelineItem> items, {bool hasOlder = false}) =>
    Timeline(items: items, hasOlder: hasOlder, state: TimelineState.current);

void main() {
  late ChatLines lines;
  setUp(() => lines = ChatLines(openedAt: _now));

  List<String> update(
    List<TimelineItem> items, {
    bool isRunning = false,
    List<Ask> asks = const [],
    List<String> suggestions = const [],
    bool hasOlder = false,
  }) => lines.update(
    timeline: _timeline(items, hasOlder: hasOlder),
    details: ChatDetails(agent: _agent, isRunning: isRunning),
    asks: asks,
    suggestions: suggestions,
  );
  List<Type> kinds(List<String> ids) => [
    for (final id in ids) lines[id].runtimeType,
  ];

  test('what did not change stays the same object', () {
    const said = UserMessage(id: '1', text: 'Hi');
    const reply = AgentReply(id: '2', text: 'Hello');
    final first = update([said, reply]);
    final before = [for (final id in first) lines[id]];
    final second = update([said, reply]);
    expect(second, same(first));
    expect(
      [for (final id in second) lines[id]],
      [for (final line in before) same(line)],
    );
    update([said, const AgentReply(id: '2', text: 'Hello you')]);
    expect(lines['1'], same(before.first));
    expect(lines['2'], isNot(same(before.last)));
  });

  test('says that the agent has begun, and lets the work take its place', () {
    const said = UserMessage(id: '1', text: 'Hi');
    final start = update([said], isRunning: true);
    expect(kinds(start), [SaidLine, StartLine]);
    final working = update([
      said,
      const Work(id: 'w', isRunning: true),
    ], isRunning: true);
    expect(working, start);
    expect(kinds(working), [SaidLine, WorkLine]);
    final done = update([
      said,
      const Work(
        id: 'w',
        entries: [Interim(id: 'i', text: 'So')],
      ),
      const AgentReply(id: 'r', text: 'Hello'),
    ]);
    expect(done.take(2), start);
    expect(kinds(done), [SaidLine, WorkLine, ReplyLine]);
  });

  test('a second turn has a place of its own', () {
    const said = UserMessage(id: '1', text: 'Hi');
    const reply = AgentReply(id: 'r', text: 'Hello');
    const more = UserMessage(id: '2', text: 'More');
    final first = update([said], isRunning: true).last;
    expect(update([said, reply]).last, first);
    final second = update([said, reply, more], isRunning: true);
    expect(second.toSet(), hasLength(4));
    expect(second.last, isNot(first));
  });

  test('messages in the queue are not part of the conversation', () {
    const queued = UserMessage(id: 'q', text: 'Later', send: Queued());
    expect(update([const UserMessage(id: '1', text: 'Hi'), queued]), ['1']);
    final pending = Pending.of(_timeline([queued]), const []);
    expect(pending.queued, [queued]);
    expect(pending.isHeld, isFalse);
  });

  test('tells the time after a long pause', () {
    final ids = update([
      UserMessage(id: '1', at: _now.subtract(const Duration(days: 1))),
      UserMessage(id: '2', at: _now.subtract(const Duration(hours: 3))),
      UserMessage(id: '3', at: _now.subtract(const Duration(hours: 3))),
    ]);
    expect(ids, ['time 1', '1', 'time 2', '2', '3']);
    lines = ChatLines(openedAt: _now);
    expect(
      update([
        UserMessage(id: '1', at: _now.subtract(const Duration(days: 1))),
      ], hasOlder: true),
      ['1'],
      reason: 'nobody knows how long before it the last message was',
    );
  });

  test('files of a step stand on their own, unless the answer has them', () {
    const file = FakeFile(id: 'f', name: 'a.pdf', mimeType: 'application/pdf');
    const work = Work(
      id: 'w',
      entries: [
        ToolStep(id: 's', tool: 'write_file', files: [file]),
      ],
    );
    expect(kinds(update([work])), [WorkLine, MadeLine]);
    expect(
      kinds(
        update([
          work,
          const AgentReply(id: 'r', text: 'Here', files: [file]),
        ]),
      ),
      [WorkLine, ReplyLine],
    );
  });

  test('a request that has arrived before its message is shown', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    const ask = ApprovalAsk(id: 'x', chat: chat);
    const other = ApprovalAsk(id: 'y', chat: chat);
    final ids = update(
      [const AskItem(id: 'i', ask: ask)],
      asks: [ask, other],
      isRunning: true,
    );
    expect(kinds(ids), [AskLine, AskLine]);
    expect((lines[ids.first] as AskLine).count, 2);
    expect((lines[ids.last] as AskLine).index, 2);
  });

  test('a request keeps its card when its message arrives', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    const ask = ApprovalAsk(id: 'x', chat: chat);
    const item = AskItem(id: 'i', ask: ask);
    final early = update([], asks: [ask]);
    expect(update([item], asks: [ask]), early);
    expect(
      update([
        const AskItem(id: 'i', ask: ask, state: AskOver()),
        const AskItem(id: 'j', ask: ask),
      ]),
      [...early, 'j'],
    );
  });

  test('only the last failure can still be repaired', () {
    final old = failure(FailureKind.timeout);
    final recent = failure(FailureKind.overloaded);
    update([old, const UserMessage(id: '1', text: 'Again'), recent]);
    expect((lines[old.id] as FailureLine).isLast, isFalse);
    expect((lines[recent.id] as FailureLine).isLast, isTrue);
  });

  test('what could be said next is there when the agent rests', () {
    const reply = AgentReply(id: 'r', text: 'Hello');
    expect(update([reply], suggestions: ['Thanks']), ['r', 'next']);
    expect(update([reply], suggestions: ['Thanks'], isRunning: true), ['r']);
  });

  group('a question', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    QuestionAsk ask({bool isSecret = false, bool allowsOther = true}) =>
        QuestionAsk(
          id: 'q',
          chat: chat,
          questions: [
            Question(
              id: '1',
              text: 'Where?',
              isSecret: isSecret,
              allowsOther: allowsOther,
            ),
          ],
        );
    QuestionAsk? answerable(List<Ask> asks) =>
        Pending.of(const Timeline(), asks).question;

    test('is answered by writing', () {
      expect(answerable([ask()]), isNotNull);
    });
    test('about a secret is not', () {
      expect(answerable([ask(isSecret: true)]), isNull);
    });
    test('with fixed answers is not', () {
      expect(answerable([ask(allowsOther: false)]), isNull);
    });
    test('next to a permission is not', () {
      const permission = ApprovalAsk(id: 'p', chat: chat);
      expect(answerable([ask(), permission]), isNull);
    });
    test('that was answered elsewhere is over', () {
      final one = ask();
      final pending = Pending.of(
        _timeline([AskItem(id: 'i', ask: one, state: const AskAnswered())]),
        [one],
      );
      expect(pending.question, isNull);
    });
  });
}
