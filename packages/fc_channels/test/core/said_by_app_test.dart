import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';
import 'support/wrapped_runtime.dart';

/// What the app says in a chat by itself, such as what a command answers. It is
/// of no agent and of no stranger: nobody has to be told of it, and it must not
/// make the agent ask for what it may do.
void main() {
  const note = <String, Object?>{
    'target': 'memory',
    'operations': [
      {'action': 'add', 'content': 'The bins go out on Tuesday.'},
    ],
  };

  /// Waits until [count] messages went out and the ledger knows of it.
  Future<void> sent(Bench bench, int count) async {
    await bench.sent(count);
    await bench.until(() => bench.phone.runtime.deliveries.open.isEmpty);
    await bench.until(() => bench.phone.runtime.sessions.active.isEmpty);
  }

  /// Everything people have written, as the model reads it.
  String heard(Bench bench) => [
    for (final request in bench.phone.model.requests)
      request.messages.last.text,
  ].join('\n');

  /// Lets the owner ask for something that needs a permission only behind text
  /// of strangers.
  Future<void> remember(Bench bench) async {
    bench.phone.model
      ..calls('memory', note)
      ..says('Noted.');
    await bench.channel.receive(
      'Remember that the bins go out on Tuesday',
      from: 'me',
    );
    await bench.until(
      () =>
          bench.texts.last == 'Noted.' ||
          bench.phone.runtime.interactions.open().isNotEmpty,
    );
    expect(bench.phone.runtime.interactions.open(), isEmpty);
    expect(heard(bench), isNot(contains('Sent to this chat')));
  }

  test('the greeting leaves no trace, and no empty conversation', () async {
    final bench = await Bench.open();
    await bench.channel.receive('/start', from: 'me');
    await sent(bench, 1);
    expect(bench.texts.single, startsWith('Hello, I am'));
    expect(
      bench.phone.runtime.sessions.list(const SessionQuery()).sessions,
      isEmpty,
    );
    await remember(bench);
  });

  for (final command in ['/new', '/approve', '/deny']) {
    test('what $command answers leaves no trace', () async {
      final bench = await Bench.open();
      await bench.channel.receive('Hi', from: 'me');
      await sent(bench, 1);
      await bench.channel.receive(command, from: 'me');
      await sent(bench, 2);
      await remember(bench);
    });
  }

  test('nor does what somebody hears who is let in', () async {
    final bench = await Bench.open(rules: {'owners': null});
    await bench.channel.receive('Hi', from: 'me');
    await sent(bench, 1);
    await bench.hub.decide(
      bench.hub.requests.single.id,
      allow: true,
      isOwner: true,
    );
    await sent(bench, 2);
    expect(bench.texts.last, startsWith('Now I know that it is you.'));
    await remember(bench);
  });

  test('nor that a message could not be read', () async {
    late RefusingPrompts prompts;
    final bench = await Bench.open(
      wrap: (runtime) => WrappedRuntime(
        runtime,
        prompts: prompts = RefusingPrompts(runtime.prompts, StateError('bug')),
      ),
    );
    await bench.channel.receive('Hi', from: 'me');
    await sent(bench, 1);
    expect(bench.texts, ['I cannot read this message.']);
    prompts.problem = null;
    await remember(bench);
  });

  test('/approve always holds, also where there are no buttons', () async {
    final bench = await openWithLight(hasButtons: false);
    for (var i = 0; i < 2; i++) {
      bench.phone.model
        ..calls('flash')
        ..says('It is on.');
    }
    await bench.channel.receive('Light!', from: 'me');
    await bench.sent(1);
    await bench.channel.receive('/approve always', from: 'me');
    await sent(bench, 3);
    await bench.channel.receive('Light again!', from: 'me');
    await bench.until(
      () =>
          bench.phone.host.tools.calls.length == 2 ||
          bench.phone.runtime.interactions.open().isNotEmpty,
    );
    expect(bench.phone.runtime.interactions.open(), isEmpty);
  });
}
