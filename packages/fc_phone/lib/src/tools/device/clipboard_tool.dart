import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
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
      final text = args.values['text'];
      if (text is! String || text.isEmpty || text.length > _maxWrite) {
        throw const PhoneToolError(
          '"text" must be a text of 1 to 100000 characters.',
        );
      }
      await request.need(PhoneAbility.clipboard);
      await request.wait(request.phone.clipboard.write(text));
      return const ToolResult(text: 'Copied to the clipboard.');
    }
    request.needScreen('Reading the clipboard');
    await request.need(PhoneAbility.clipboard);
    final text = await request.wait(request.phone.clipboard.read());
    return answer({
      'text': cut(text, _maxRead),
      'note': text == null ? 'The clipboard holds no text.' : null,
    }, summary: 'Clipboard');
  }
}
