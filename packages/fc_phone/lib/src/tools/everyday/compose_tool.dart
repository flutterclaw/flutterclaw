import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/schema.dart';

/// Texts, e-mails and calls that the user sends.
final class ComposeTool extends PhoneTool {
  const ComposeTool();

  static const String _sent =
      'The app of the phone is open with everything filled in. The user sends '
      'it or not; you cannot know which.';

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.messages)) return null;
    return HostTool(
      descriptor: ToolDescriptor(
        name: 'compose',
        toolset: 'phone',
        risk: ToolRisk.write,
        needsForeground: true,
        description:
            'Prepare a text message, an e-mail or a call. The app of the '
            'phone opens filled in and the user sends it. Look up numbers and '
            'addresses in contacts.',
        parameters: schema(
          {
            'action': action(const ['text', 'email', 'call']),
            'to': array(string(), 'Numbers or e-mail addresses; call: one'),
            'subject': string('email'),
            'body': string('text, email'),
          },
          required: ['action', 'to'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', const ['text', 'email', 'call']);
    final to = args.texts('to', max: 20, maxLength: 320) ?? const [];
    if (to.isEmpty) throw const PhoneToolError('"to" is missing.');
    final body = args.text('body', max: action == 'email' ? 20000 : 5000) ?? '';
    final messages = request.phone.messages;
    switch (action) {
      case 'email':
        for (final address in to) {
          if (!RegExp(r'^[^@\s,;<>"]+@[^@\s,;<>"]+$').hasMatch(address)) {
            throw PhoneToolError('"$address" is not an e-mail address.');
          }
        }
        final subject = args.text('subject', max: 300) ?? '';
        await request.need(PhoneAbility.messages);
        await request.wait(
          messages.writeEmail(to: to, subject: subject, body: body),
        );
      case 'call':
        if (to.length != 1) {
          throw const PhoneToolError('A call goes to one number.');
        }
        _checkNumber(to.single);
        await request.need(PhoneAbility.messages);
        await request.wait(messages.call(to.single));
      default:
        to.forEach(_checkNumber);
        await request.need(PhoneAbility.messages);
        await request.wait(messages.writeText(to, body));
    }
    return const ToolResult(text: _sent);
  }

  /// Codes with `*` or `#` can change settings of the line, such as where
  /// calls are forwarded to, so they are never dialed.
  static void _checkNumber(String number) {
    if (!RegExp(r'^\+?[0-9 ().\-]{2,30}$').hasMatch(number) ||
        !RegExp('[0-9].*[0-9]').hasMatch(number)) {
      throw PhoneToolError(
        '"$number" is not a phone number. Codes with * or # are not dialed.',
      );
    }
  }
}
