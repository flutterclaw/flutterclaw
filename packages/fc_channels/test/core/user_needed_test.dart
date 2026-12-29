import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/question_texts.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Something the user can only do in the app, asked for in a messenger while the
/// app is not on the screen.
void main() {
  Future<Bench> ask({required bool hasButtons}) async {
    final bench = await Bench.open(
      channel: FakeChannel(traits: ChannelTraits(hasButtons: hasButtons)),
      host: FakeHost(
        tools: const [
          HostTool(
            descriptor: ToolDescriptor(
              name: 'page',
              description: 'Shows a page.',
              parameters: {'type': 'object', 'properties': <String, Object?>{}},
              risk: ToolRisk.write,
              toolset: 'browser',
              needsForeground: true,
              waitsForUser: true,
            ),
          ),
        ],
      ),
    );
    bench.phone.host.status = const DeviceStatus(isForeground: false);
    bench.phone.model
      ..calls('page')
      ..says('Signed in.');
    await bench.channel.receive('Look at my orders', from: 'me');
    await bench.until(() => bench.phone.runtime.interactions.open().isNotEmpty);
    return bench;
  }

  test('says where to do it, and offers no button to allow it', () async {
    final bench = await ask(hasButtons: true);
    await bench.until(() => bench.channel.questions.isNotEmpty);
    final question = bench.channel.questions.single;
    expect(question.text, contains(goesOnInApp(const Phrases())));
    expect(question.text, isNot(contains('May I')));
    expect(
      [for (final button in question.buttons) button.label],
      ['Don’t allow'],
    );

    final open = bench.phone.runtime.interactions.open().single;
    bench.phone.host.status = const DeviceStatus();
    await bench.phone.runtime.interactions.approve(
      open.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await bench.until(() => bench.texts.contains('Signed in.'));
  });

  test('a written permission does not count either', () async {
    final bench = await ask(hasButtons: false);
    await bench.until(() => bench.texts.any((text) => text.contains('/deny')));
    await bench.channel.receive('/approve', from: 'me');
    await bench.until(() => bench.texts.last == goesOnInApp(const Phrases()));
    expect(bench.phone.runtime.interactions.open(), isNotEmpty);
  });
}
