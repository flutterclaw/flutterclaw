/// Long outputs of tools: a chat opens with the beginning of them, and the rest
/// comes when somebody opens the step.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  final output = [for (var i = 0; i < 1500; i++) 'line $i'].join('\n');

  ToolStep stepOf(ChatHandle chat) => chat.timeline.value.items
      .whereType<Work>()
      .single
      .entries
      .whereType<ToolStep>()
      .single;

  test('the rest comes when somebody asks, and stays', () async {
    final rig = await PhoneRig.open();
    rig.phone.runtime.tools.register(
      FakeTool('look', handler: (_, _) async => ToolResult(text: output)),
    );
    rig.model
      ..calls('look')
      ..says('There it is.');
    final chat = rig.newChat()..send(const ChatMessage(text: 'Where is it?'));
    await until(
      () =>
          chat.timeline.value.items.lastOrNull is AgentReply &&
          !chat.details.value.isRunning,
    );
    final other = await rig.openElsewhere(chat.details.value.ref!);
    await until(() => other.timeline.value.items.length == 3);
    final before = stepOf(other);
    expect(before.isOutputCut, isTrue);
    expect(before.output, output.substring(0, 2048));

    await other.readOutput(before.id);
    await until(() => !stepOf(other).isOutputCut);
    expect(stepOf(other).output, output);

    // The rows say less, but nothing goes away.
    rig.model.says('You are welcome.');
    chat.send(const ChatMessage(text: 'Thanks'));
    await until(() => other.timeline.value.items.length == 5);
    await until(() => !other.details.value.isRunning);
    expect(stepOf(other).output, output);
  });
}
