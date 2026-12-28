import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/question_texts.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

const HostTool _screenTool = HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Taps in other apps.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    risk: ToolRisk.control,
    toolset: screenToolset,
  ),
);

/// An agent that operates the screen can open the messenger on the same phone.
/// It must not be able to allow anything there.
void main() {
  Future<Bench> open({bool hasButtons = true}) => Bench.open(
    channel: FakeChannel(traits: ChannelTraits(hasButtons: hasButtons)),
    host: FakeHost(tools: [lightTool, _screenTool]),
  );

  List<String> labels(Bench bench) => [
    for (final button in bench.channel.questions.last.buttons) button.label,
  ];

  Future<void> allowInApp(Bench bench) async {
    final interactions = bench.phone.runtime.interactions;
    await interactions.approve(
      interactions.open().single.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
  }

  test('what the turn asks for next can only be allowed in the app', () async {
    final bench = await open();
    bench.phone.model
      ..calls('screen')
      ..calls('flash')
      ..says('Both done.')
      ..calls('flash');
    await bench.channel.receive('Do it', from: 'me');
    await bench.until(() => bench.channel.questions.isNotEmpty);
    // Nobody has the screen yet.
    expect(labels(bench), contains('Allow once'));
    await bench.channel.press('Allow once', from: 'me');

    await bench.until(() => bench.channel.questions.length == 2);
    expect(labels(bench), ['Don’t allow']);
    expect(
      bench.channel.questions.last.text,
      endsWith(onlyForApp(const Phrases())),
    );
    await bench.channel.receive('/approve', from: 'me');
    await bench.sent(1);
    expect(bench.texts, [onlyForApp(const Phrases())]);
    expect(bench.phone.host.tools.calls, hasLength(1));

    await allowInApp(bench);
    await bench.sent(2);
    expect(bench.texts.last, 'Both done.');

    // The turn is over, and with it the control of the screen.
    await bench.channel.receive('Again', from: 'me');
    await bench.until(() => bench.channel.questions.length == 3);
    expect(labels(bench), contains('Allow once'));
  });

  test('it can still be refused in the chat', () async {
    final bench = await open(hasButtons: false);
    bench.phone.model
      ..calls('screen')
      ..calls('flash')
      ..says('Then not.');
    await bench.channel.receive('Do it', from: 'me');
    await bench.sent(1);
    await bench.channel.receive('/approve', from: 'me');
    String? question() =>
        bench.texts.where((text) => text.contains('flash')).firstOrNull;
    await bench.until(() => question() != null);
    expect(question(), contains(onlyForApp(const Phrases())));
    expect(question(), isNot(contains('/approve')));
    await bench.channel.receive('/deny', from: 'me');
    await bench.until(() => bench.texts.contains('Then not.'));
    expect(bench.phone.host.tools.calls, hasLength(1));
  });

  test('a question that waits already loses its buttons power', () async {
    final bench = await open();
    final runtime = bench.phone.runtime;
    bench.phone.model.calls('flash');
    await bench.channel.receive('Light!', from: 'me');
    await bench.until(() => bench.channel.questions.isNotEmpty);

    // An agent elsewhere takes the screen, presses the button, and is done
    // before the messenger has delivered it.
    final held = Completer<ToolResult>();
    bench.phone.host.tools.handler = (_) => held.future;
    final call = runtime.tools.invoke(
      'screen',
      const {},
      agentId: runtime.agents.defaultAgent.id,
      by: Principal.owner,
    );
    await bench.until(() => runtime.interactions.open().length == 2);
    await runtime.interactions.approve(
      runtime.interactions.open().last.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await bench.until(() => bench.phone.host.tools.calls.isNotEmpty);
    held.complete(const ToolResult(text: 'Tapped.'));
    await call;

    await bench.channel.press('Allow once', from: 'me');
    await bench.sent(1);
    expect(bench.texts, [onlyForApp(const Phrases())]);
    expect(runtime.interactions.open(), hasLength(1));
    await allowInApp(bench);
    await bench.until(() => bench.phone.host.tools.calls.length == 2);
  });
}
