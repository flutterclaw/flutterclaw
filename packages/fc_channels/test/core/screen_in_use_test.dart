import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/question_texts.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show TextPart, ToolResultPart;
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
  const say = Phrases();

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

  /// Lets the agent open something on the screen, and ask for another thing.
  Future<Bench> operate(ScreenReach reach, {bool hasButtons = true}) async {
    final bench = await open(hasButtons: hasButtons);
    bench.phone.host.tools.handler = (call) async {
      if (call.name == 'screen') bench.phone.host.tools.screenReach = reach;
      return const ToolResult(text: 'Done.');
    };
    bench.phone.model
      ..calls('screen')
      ..calls('flash')
      ..says('Both done.');
    await bench.channel.receive('Do it', from: 'me');
    if (hasButtons) {
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.channel.press('Allow once', from: 'me');
      await bench.until(() => bench.channel.questions.length == 2);
    } else {
      await bench.sent(1);
      await bench.channel.receive('/approve', from: 'me');
      await bench.until(
        () => bench.texts.any((text) => text.contains('flash')),
      );
    }
    return bench;
  }

  String question(Bench bench) =>
      bench.texts.firstWhere((text) => text.contains('flash'));

  int calls(Bench bench) => bench.phone.host.tools.calls.length;

  group('a question about something else', () {
    Future<Bench> asked(ScreenReach reach) async {
      final bench = await open(hasButtons: false);
      bench.phone.host.tools.screenReach = reach;
      bench.phone.model
        ..calls('clarify', {
          'questions': [
            {'question': 'Which table?', 'options': <String>[]},
          ],
        })
        ..says('Booked.');
      await bench.channel.receive('Book a table', from: 'me');
      await bench.until(
        () => bench.phone.runtime.interactions.open().isNotEmpty,
      );
      await bench.sent(1);
      return bench;
    }

    // What the agent wrote before it asked, and what arrives only now.
    final before = DateTime.now().toUtc().subtract(const Duration(seconds: 30));

    test('takes no words from before, where the agent can write', () async {
      final bench = await asked(ScreenReach.chats);
      await bench.channel.receive('The big one', from: 'me', at: before);
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
      await bench.channel.receive('The small one', from: 'me');
      await bench.until(() => bench.phone.runtime.interactions.open().isEmpty);
      await bench.until(() => bench.phone.model.requests.length > 1);
      expect(
        bench.phone.model.requests[1].messages.last.parts
            .whereType<ToolResultPart>()
            .expand((result) => result.parts)
            .whereType<TextPart>()
            .map((part) => part.text),
        contains(contains('The small one')),
      );
    });

    test('allows for clocks that differ otherwise', () async {
      final bench = await asked(ScreenReach.nobody);
      await bench.channel.receive('The big one', from: 'me', at: before);
      expect(bench.phone.runtime.interactions.open(), isEmpty);
    });
  });

  test('an app nobody can answer in changes nothing', () async {
    final bench = await operate(ScreenReach.nobody, hasButtons: false);
    expect(question(bench), contains('yes or no. /approve always'));
    await bench.channel.receive('/approve', from: 'me');
    await bench.until(() => bench.texts.contains('Both done.'));
  });

  test('with a browser it can only be allowed in the app', () async {
    final bench = await operate(ScreenReach.programs);
    expect(labels(bench), ['Don’t allow']);
    expect(
      bench.channel.questions.last.text,
      endsWith(onlyForApp(const Phrases())),
    );
    await bench.channel.receive('/approve', from: 'me');
    await bench.sent(1);
    expect(bench.texts, [onlyForApp(const Phrases())]);
    expect(calls(bench), 1);

    await allowInApp(bench);
    await bench.sent(2);
    expect(bench.texts.last, 'Both done.');
  });

  test('it can still be refused in the chat', () async {
    final bench = await operate(ScreenReach.programs, hasButtons: false);
    expect(question(bench), contains(onlyForApp(const Phrases())));
    expect(question(bench), isNot(contains('/approve')));
    await bench.channel.receive('/deny', from: 'me');
    await bench.until(() => bench.texts.contains('Both done.'));
    expect(calls(bench), 1);
  });

  test('with a browser a plain yes allows nothing', () async {
    final bench = await operate(ScreenReach.programs, hasButtons: false);
    await bench.channel.receive('yes', from: 'me');
    await bench.until(
      () => bench.texts.contains('${onlyForApp(say)}\n${howToRefuse(say)}'),
    );
    expect(calls(bench), 1);
    expect(bench.phone.runtime.interactions.open(), hasLength(1));
  });

  group('with a messenger', () {
    test('the buttons work, which the agent cannot press', () async {
      final bench = await operate(ScreenReach.chats);
      expect(labels(bench), contains('Allow once'));
      // It could have written this before, to be sent later.
      await bench.channel.receive('/approve', from: 'me');
      await bench.sent(1);
      expect(bench.texts.single, contains('only the buttons'));
      expect(calls(bench), 1);
      await bench.channel.press('Allow once', from: 'me');
      await bench.until(() => bench.texts.contains('Both done.'));
      expect(calls(bench), 2);
    });

    test('a written permission needs the number of the question', () async {
      final bench = await operate(ScreenReach.chats, hasButtons: false);
      final code = RegExp(r'/approve (\d{4})').firstMatch(question(bench))![1]!;
      await bench.channel.receive('/approve always', from: 'me');
      await bench.until(
        () => bench.texts.any((text) => text.contains('number of the')),
      );
      expect(calls(bench), 1);
      await bench.channel.receive('/approve $code', from: 'me');
      await bench.until(() => bench.texts.contains('Both done.'));
      expect(calls(bench), 2);
    });

    test('a plain word is no answer, and no attempt at the number', () async {
      final bench = await operate(ScreenReach.chats, hasButtons: false);
      final code = RegExp(r'/approve (\d{4})').firstMatch(question(bench))![1]!;
      for (var i = 1; i <= 3; i++) {
        await bench.channel.receive('yes', from: 'me');
        await bench.until(
          () =>
              bench.texts.where((text) => text == codeIsMissing(say)).length ==
              i,
        );
      }
      await bench.channel.receive('no', from: 'me');
      await bench.until(() => bench.texts.contains(howToRefuse(say)));
      expect(calls(bench), 1);
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
      await bench.channel.receive('/approve $code', from: 'me');
      await bench.until(() => calls(bench) == 2);
    });

    test('nobody can try all numbers', () async {
      final bench = await operate(ScreenReach.chats, hasButtons: false);
      final code = RegExp(r'/approve (\d{4})').firstMatch(question(bench))![1]!;
      for (var i = 0; i < 3; i++) {
        await bench.channel.receive('/approve 1', from: 'me');
      }
      final refusal = onlyForApp(const Phrases());
      await bench.until(() => bench.texts.contains(refusal));
      await bench.channel.receive('/approve $code', from: 'me');
      await bench.until(
        () => bench.texts.where((text) => text == refusal).length == 2,
      );
      expect(calls(bench), 1);
      await allowInApp(bench);
      await bench.until(() => calls(bench) == 2);
    });
  });
}
