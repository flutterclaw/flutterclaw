import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/schema.dart';

/// Light and vibration, to be noticed.
final class SignalTool extends PhoneTool {
  const SignalTool();

  static const List<String> _actions = ['torch_on', 'torch_off', 'vibrate'];

  @override
  HostTool? offer(Phone phone) => HostTool(
    isOwnerOnly: true,
    descriptor: ToolDescriptor(
      name: 'signal',
      toolset: 'phone',
      risk: ToolRisk.write,
      description: 'Switch the torch of the phone on or off, or vibrate it.',
      parameters: schema({'action': action(_actions)}, required: ['action']),
    ),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final action = request.arguments.choice('action', _actions);
    final doors = request.phone.doors;
    await request.wait(
      action == 'vibrate'
          ? doors.vibrate()
          : doors.torch(isOn: action == 'torch_on'),
    );
    return const ToolResult(text: 'Done.');
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final action = request.arguments.choice('action', _actions);
    final say = request.say;
    return card(
      say,
      switch (action) {
        'torch_on' => say('Turn on the flashlight'),
        'torch_off' => say('Turn off the flashlight'),
        _ => say('Vibrate the phone'),
      },
      operation: action,
      explanation: say('It does this to get your attention.'),
      canBeUndone: true,
      always: (
        scope: 'signal',
        label: say('using the flashlight and vibration'),
      ),
    );
  }
}
