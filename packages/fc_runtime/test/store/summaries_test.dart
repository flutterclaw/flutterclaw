import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:test/test.dart';

final DateTime _t0 = DateTime.utc(2027, 1, 4, 9);

void main() {
  late StateStore store;
  setUp(() {
    store = StateStore.memory();
    store.sessions.create(
      const NewSession(requestId: 'a'),
      id: 'a',
      agentId: 'default',
      workspace: '/w',
      principalId: 'owner',
      now: _t0,
    );
  });
  tearDown(() => store.close());

  int say(String role, String text, {List<ToolCallPart> calls = const []}) =>
      store.messages.append(
        'a',
        MessageDraft(role: role, at: _t0, text: text, toolCalls: calls),
      );

  void summarise(String text, {required int firstKeptId}) =>
      store.messages.compact(
        'a',
        firstKeptId: firstKeptId,
        summary: MessageDraft(
          role: 'user',
          at: _t0,
          text: text,
          displayKind: 'compaction',
        ),
      );

  List<String> seenByModel([String id = 'a']) => [
    for (final row in store.messages.history(id)) row.message.text,
  ];

  List<String> seenByPeople([String id = 'a']) => [
    for (final message
        in store.messages.page(id, const MessageQuery()).messages)
      message.text,
  ];

  group('Two summaries, one after the other', () {
    late int q1, a1, q2, q4, q5;
    setUp(() {
      q1 = say('user', 'q1');
      a1 = say('assistant', 'a1');
      q2 = say('user', 'q2');
      say('assistant', 'a2');
      summarise('S1', firstKeptId: say('user', 'q3'));
      say('assistant', 'a3');
      q4 = say('user', 'q4');
      say('assistant', 'a4');
      q5 = say('user', 'q5');
      summarise('S2', firstKeptId: q5);
      expect(seenByModel(), ['S2', 'q5']);
    });

    test('going back behind the second brings back what it replaced', () {
      store.messages.rewind('a', q4);
      expect(seenByModel(), ['S1', 'q3', 'a3']);
      expect(seenByPeople(), ['q1', 'a1', 'q2', 'a2', 'S1', 'q3', 'a3']);
      // The first one still replaces what it replaced then.
      summarise('S3', firstKeptId: say('user', 'q6'));
      expect(seenByModel(), ['S3', 'q6']);
    });

    test('going back behind the first brings back the originals', () {
      store.messages.rewind('a', q2);
      expect(seenByModel(), ['q1', 'a1']);
      expect(seenByPeople(), ['q1', 'a1']);
    });

    test('going back to the start leaves nothing', () {
      store.messages.rewind('a', q1);
      expect(seenByModel(), isEmpty);
      expect(seenByPeople(), isEmpty);
    });

    void branch(int through) {
      store.sessions.fork('a', newId: 'b', now: _t0, title: 'Branch');
      store.messages.copy('a', 'b', throughId: through);
    }

    test('a branch from what a summary replaced starts from the originals', () {
      branch(a1);
      expect(seenByModel('b'), ['q1', 'a1']);
      expect(store.sessions.require('b').messageCount, 2);
      expect(seenByModel(), ['S2', 'q5'], reason: 'the source is unchanged');
    });

    test('a branch from between the summaries has the first', () {
      branch(q4);
      expect(seenByModel('b'), ['S1', 'q3', 'a3', 'q4']);
    });

    test('a branch from after both has the second', () {
      branch(q5);
      expect(seenByModel('b'), ['S2', 'q5']);
      expect(seenByPeople('b'), seenByPeople());
    });
  });

  test('a rewind and a branch count the messages and calls that are left', () {
    const call = ToolCallPart(id: 'c', name: 'read', argumentsJson: '{}');
    say('user', 'q1');
    final answer = say('assistant', 'a1', calls: const [call]);
    final q2 = say('user', 'q2');
    say('assistant', 'a2', calls: const [call, call]);
    expect(store.sessions.require('a').toolCallCount, 3);
    store.sessions.fork('a', newId: 'b', now: _t0, title: 'Branch');
    store.messages
      ..copy('a', 'b', throughId: answer)
      ..rewind('a', q2);
    for (final id in ['a', 'b']) {
      expect(store.sessions.require(id).messageCount, 2);
      expect(store.sessions.require(id).toolCallCount, 1);
    }
  });
}
