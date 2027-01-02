import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

const HostTool _doorTool = HostTool(
  descriptor: ToolDescriptor(
    name: 'open_door',
    description: 'Opens the door of the house.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    risk: ToolRisk.control,
    toolset: 'device',
  ),
);

/// Two permissions wait in the chat with the owner: one for the door, which they
/// asked for in a group, and below it one for the light.
void main() {
  Future<Bench> bothWait({ScreenReach reach = ScreenReach.nobody}) async {
    var sent = 0;
    final bench = await Bench.open(
      channel: FakeChannel(traits: const ChannelTraits(hasButtons: false))
        // A long question becomes two messages.
        ..onSend = (_, _) async {
          sent++;
          return SendSucceeded(['s$sent', 's$sent-2']);
        },
      host: FakeHost(tools: [lightTool, _doorTool]),
      rules: {
        'groups': {
          'g': {'enabled': true},
        },
      },
    );
    bench.phone.model.says('Hello.');
    await bench.channel.receive('Hi', from: 'me');
    await bench.sent(1);
    bench.phone.host.tools.screenReach = reach;
    bench.phone.model
      ..calls('open_door')
      ..calls('flash');
    await bench.channel.receive('Open the door', from: 'me', group: 'g');
    await bench.until(
      () => bench.texts.any((text) => text.contains('May I do this?')),
    );
    await bench.channel.receive('Light!', from: 'me');
    await bench.until(
      () =>
          bench.texts.where((text) => text.contains('May I do this?')).length ==
          2,
    );
    await pumpEventQueue();
    return bench;
  }

  List<String> calls(Bench bench) => [
    for (final call in bench.phone.host.tools.calls) call.name,
  ];
  List<OpenPrompt> open(Bench bench) => bench.phone.runtime.interactions.open();

  /// What the phone says to [text].
  Future<String> say(Bench bench, String text, {QuotedMessage? quoted}) async {
    final before = bench.channel.sent.length;
    bench.phone.model
      ..says('Done.')
      ..says('Done.');
    await bench.channel.receive(text, from: 'me', quoted: quoted);
    bool isReply(OutgoingMessage message) => message.isByApp;
    await bench.until(() => bench.channel.sent.skip(before).any(isReply));
    return bench.channel.sent.skip(before).firstWhere(isReply).text;
  }

  QuotedMessage card(Bench bench, String tool) {
    final index = bench.texts.indexWhere(
      (text) => text.contains('May I do this?') && text.contains(tool),
    );
    return QuotedMessage(id: 's${index + 1}-2', isOurs: true);
  }

  for (final word in ['/approve', '/approve always', 'yes', 'no']) {
    test('"$word" alone is for none of them', () async {
      final bench = await bothWait();
      expect(
        await say(bench, word),
        allOf(
          startsWith('Several actions wait for your answer.'),
          matches(RegExp(r'1\. .*open_door.*\n2\. .*flash')),
          endsWith('Answer with /approve 1 or /deny 1.'),
        ),
      );
      expect(calls(bench), isEmpty);
      expect(open(bench), hasLength(2));
    });
  }

  for (final word in ['/approve', 'yes']) {
    test('"$word" to one of them is for that one', () async {
      final bench = await bothWait();
      expect(
        await say(bench, word, quoted: card(bench, 'flash')),
        allOf(startsWith('Allowed: '), contains('flash')),
      );
      await bench.until(() => calls(bench).isNotEmpty);
      expect(calls(bench), ['flash']);
      expect(open(bench), hasLength(1));
    });
  }

  test('a number keeps its meaning while the others are answered', () async {
    final bench = await bothWait();
    expect(await say(bench, '/approve'), contains('2. '));
    expect(await say(bench, '/approve 2'), contains('flash'));
    await bench.until(() => calls(bench).length == 1);
    // The light is done, and the door has not moved up to its place.
    expect(
      await say(bench, '/approve 2'),
      allOf(
        startsWith('Your answer did not count'),
        isNot(contains('flash')),
        endsWith('Answer with /approve 1 or /deny 1.'),
      ),
    );
    expect(calls(bench), ['flash']);
    expect(await say(bench, '/approve 1'), contains('open_door'));
    await bench.until(() => calls(bench).length == 2);
  });

  test('a number without a list, and an answer to another message', () async {
    final bench = await bothWait();
    for (final (text, quoted) in [
      ('/approve 2', null),
      ('/approve', const QuotedMessage(id: 'x')),
    ]) {
      expect(
        await say(bench, text, quoted: quoted),
        startsWith('Your answer did not count'),
      );
    }
    expect(calls(bench), isEmpty);
    expect(open(bench), hasLength(2));
  });

  test('/deny alone refuses all of them, and names them', () async {
    final bench = await bothWait();
    expect(
      await say(bench, '/deny'),
      allOf(
        startsWith('Not allowed: '),
        contains('open_door'),
        contains('flash'),
      ),
    );
    await bench.until(() => open(bench).isEmpty);
    expect(calls(bench), isEmpty);
  });

  test('the number in a question names it, and guesses count', () async {
    final bench = await bothWait(reach: ScreenReach.chats);
    final text = bench.texts.lastWhere((text) => text.contains('flash'));
    final code = RegExp(r'/approve (\d{4})').firstMatch(text)![1]!;
    expect(await say(bench, 'yes'), startsWith('Several actions'));
    expect(await say(bench, '/approve 999'), startsWith('Several actions'));
    expect(await say(bench, '/approve 998'), startsWith('Several actions'));
    expect(await say(bench, '/approve $code'), startsWith('Allowed: '));
    await bench.until(() => calls(bench).length == 1);
    expect(calls(bench), ['flash']);
    // The third guess at the door was one too many.
    expect(await say(bench, '/approve 997'), contains('only be allowed in'));
    expect(calls(bench), ['flash']);
  });
}
