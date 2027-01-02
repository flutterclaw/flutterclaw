import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

const _up = '👍🏽';
const _down = '👎';

JsonMap _ask(List<String> choices) => {
  'questions': [
    {'question': 'Shall I book it?', 'choices': choices},
  ],
};

/// A reaction is an answer where the agent waits for a yes or a no, and
/// otherwise nothing that it has to do with.
void main() {
  Future<void> react(
    Bench bench,
    String emoji, {
    String? to,
    String from = 'me',
    String? group,
  }) => bench.channel.deliver(
    ReactionGiven(
      id: bench.channel.nextId(),
      chat: FakeChannel.chat(from: from, group: group),
      sender: SenderRef(id: from),
      at: DateTime.now().toUtc(),
      messageId: to ?? bench.channel.questions.last.id,
      emoji: emoji,
    ),
  );
  List<OpenPrompt> open(Bench bench) => bench.phone.runtime.interactions.open();
  int calls(Bench bench) => bench.phone.host.tools.calls.length;

  Future<Bench> needsPermission() async {
    final bench = await openWithLight();
    bench.phone.model
      ..calls('flash')
      ..says('It is on.');
    await bench.channel.receive('Light!', from: 'me');
    await bench.until(() => bench.channel.questions.isNotEmpty);
    await pumpEventQueue();
    return bench;
  }

  for (final (emoji, count) in [(_up, 1), (_down, 0)]) {
    test('$emoji answers a question for permission', () async {
      final bench = await needsPermission();
      await react(bench, emoji);
      await bench.until(() => open(bench).isEmpty);
      await bench.until(() => bench.texts.contains('It is on.'));
      expect(calls(bench), count);
      // Only this once, like a yes.
      expect(
        bench.channel.questions.single.closedWith,
        endsWith(count == 1 ? 'Allowed once.' : 'Not allowed.'),
      );
    });
  }

  test('anything else allows nothing and starts nothing', () async {
    final bench = await needsPermission();
    final requests = bench.phone.model.requests.length;
    await react(bench, '❤️');
    await react(bench, _up, to: 'another');
    await react(bench, _up, from: 'ana');
    await react(bench, _up, group: 'g');
    await pumpEventQueue();
    expect(open(bench), hasLength(1));
    expect(calls(bench), 0);
    expect(bench.phone.model.requests, hasLength(requests));
  });

  test('on a message that asks nothing starts no turn', () async {
    final bench = await openWithLight();
    bench.phone.model.says('Shall I?');
    await bench.channel.receive('Hi', from: 'me');
    await bench.sent(1);
    await react(bench, _up, to: '1');
    // Neither does a stranger, who gets no card for it.
    await react(bench, _up, to: '1', from: 'nobody');
    await pumpEventQueue();
    expect(bench.phone.model.requests, hasLength(1));
    expect(bench.texts, hasLength(1));
  });

  test('chooses between yes and no', () async {
    final bench = await openWithLight();
    bench.phone.model
      ..calls('clarify', _ask(['No', 'Yes']))
      ..says('Booked.');
    await bench.channel.receive('The table');
    await bench.until(() => bench.channel.questions.isNotEmpty);
    await pumpEventQueue();
    await react(bench, _up, from: 'ana');
    final result = await bench.phone.next<ToolCompleted>();
    expect(result.result.text, contains('"user_response":"Yes"'));
  });

  test('says nothing between other choices', () async {
    final bench = await openWithLight();
    bench.phone.model.calls('clarify', _ask(['At 8', 'At 9']));
    await bench.channel.receive('The table');
    await bench.until(() => bench.channel.questions.isNotEmpty);
    await pumpEventQueue();
    await react(bench, _up, from: 'ana');
    await pumpEventQueue();
    expect(open(bench), hasLength(1));
  });
}
