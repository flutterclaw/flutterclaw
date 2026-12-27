import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// What the user copied.
final class ClipboardTool extends PhoneTool {
  const ClipboardTool();

  static const int _maxRead = 20000;
  static const int _maxWrite = 100000;

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.clipboard)) return null;
    return HostTool(
      actionRisks: const {
        'read': ToolRisk.readPrivate,
        'write': ToolRisk.write,
      },
      actions: const {
        'read': HostAction(needsScreen: true),
        'write': HostAction(hasUntrustedOutput: false),
      },
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'clipboard',
        toolset: 'phone',
        risk: ToolRisk.write,
        hasUntrustedOutput: true,
        description:
            'Read the text the user copied (needs the app on screen), or put '
            'text on the clipboard.',
        parameters: schema(
          {
            'action': action(const ['read', 'write']),
            'text': string('write'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', const ['read', 'write']);
    if (action == 'write') {
      final text = _written(request);
      await request.need(PhoneAbility.clipboard);
      await request.wait(request.phone.clipboard.write(text));
      return const ToolResult(text: 'Copied to the clipboard.');
    }
    await request.need(PhoneAbility.clipboard);
    final text = await request.wait(request.phone.clipboard.read());
    return answer({
      'text': cut(text, _maxRead),
      'note': text == null ? 'The clipboard holds no text.' : null,
    });
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    final action = request.arguments.choice('action', const ['read', 'write']);
    // What is copied can be a password, so looking is never allowed for good.
    if (action == 'read') {
      return card(
        say,
        say('See what you copied'),
        operation: action,
        explanation: say('It sees the text you copied last, whatever it is.'),
      );
    }
    return card(
      say,
      say('Copy a text'),
      operation: action,
      explanation: say('This takes the place of what you copied last.'),
      body: _written(request),
      canBeUndone: false,
      always: (scope: 'write', label: say('copying texts')),
    );
  }

  static String _written(ToolRequest request) {
    final text = request.arguments.values['text'];
    if (text is String && text.isNotEmpty && text.length <= _maxWrite) {
      return text;
    }
    throw const PhoneToolError(
      '"text" must be a text of 1 to 100000 characters.',
    );
  }
}
