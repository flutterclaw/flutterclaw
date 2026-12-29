import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// The shortcuts the user made in Apple's Shortcuts app.
final class RunShortcutTool extends PhoneTool {
  const RunShortcutTool();

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.shortcuts)) return null;
    final refusal = refusalOf(phone, PhoneAbility.shortcuts);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      isOwnerOnly: true,
      recipients: const {'': HostRecipient.name('name')},
      // Only an iPhone has this tool, and people ask there for what agents do on
      // Android.
      note:
          'Apple lets no app see or touch what is in another one, so you '
          'cannot tap, read or type there. When the user wants that, say so and '
          'offer what works: a link into the app with open, your browser for '
          'the web page of the service, or a shortcut that they make for it in '
          'the app Shortcuts, which run_shortcut starts.',
      descriptor: ToolDescriptor(
        name: 'run_shortcut',
        toolset: 'phone',
        risk: ToolRisk.outbound,
        needsForeground: true,
        hasUntrustedOutput: true,
        timeout: const Duration(minutes: 11),
        description:
            'Run a shortcut of the user in Apple\'s Shortcuts app by its exact '
            'name, and get what it returns. The app is left for a moment. Ask '
            'the user for names you do not know.',
        parameters: schema(
          {
            'name': string(),
            'input': string('Text the shortcut receives'),
            'timeout_seconds': integer('default 60, at most 600'),
          },
          required: ['name'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final name = args.require('name', max: 200);
    final input = args.text('input', max: 20000);
    final seconds = args.integer('timeout_seconds', min: 1, max: 600) ?? 60;
    await request.need(PhoneAbility.shortcuts);
    final output = await request.wait(
      request.phone.shortcuts.run(
        name,
        input: input,
        timeout: Duration(seconds: seconds),
        cancel: request.cancel,
      ),
    );
    return answer({
      'output': cut(output, 20000),
      'note': output == null ? 'The shortcut returned nothing.' : null,
    });
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final name = args.require('name', max: 200);
    final say = request.say;
    return card(
      say,
      say('Run a shortcut'),
      explanation: say('It does whatever you put into this shortcut.'),
      lines: [
        quoted(name),
        detail(
          say,
          args.text('input', max: 20000),
          (text) => say('It receives: {text}', {'text': text}),
        ),
      ],
      always: (
        scope: name,
        label: say('running the shortcut {name}', {'name': quoted(name)}),
      ),
    );
  }
}
