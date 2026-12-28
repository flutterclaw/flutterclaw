import 'package:collection/collection.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../personal/contact_names.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

typedef _Letter = ({
  String action,
  List<String> to,
  String subject,
  String body,
});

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
      isOwnerOnly: true,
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

  static _Letter _letterOf(Arguments args) {
    final action = args.choice('action', const ['text', 'email', 'call']);
    final to = args.texts('to', max: 20, maxLength: 320) ?? const [];
    if (to.isEmpty) throw const PhoneToolError('"to" is missing.');
    final body = args.text('body', max: action == 'email' ? 20000 : 5000) ?? '';
    if (action == 'email') {
      for (final address in to) {
        if (!RegExp(r'^[^@\s,;<>"]+@[^@\s,;<>"]+$').hasMatch(address)) {
          throw PhoneToolError('"$address" is not an e-mail address.');
        }
      }
    } else {
      if (action == 'call' && to.length != 1) {
        throw const PhoneToolError('A call goes to one number.');
      }
      to.forEach(_checkNumber);
    }
    final subject = action == 'email'
        ? args.text('subject', max: 300) ?? ''
        : '';
    return (action: action, to: to, subject: subject, body: body);
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final (:action, :to, :subject, :body) = _letterOf(request.arguments);
    final messages = request.phone.messages;
    await request.need(PhoneAbility.messages);
    await request.wait(switch (action) {
      'email' => messages.writeEmail(to: to, subject: subject, body: body),
      'call' => messages.call(to.single),
      _ => messages.writeText(to, body),
    });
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

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final (:action, :to, :subject, :body) = _letterOf(request.arguments);
    final names = await withNames(request, to);
    final whom = to.map(plainAddress).toSet().sorted();
    final say = request.say;
    final shown = say.list(to.map((address) => oneLineOf(address, 320)));
    Always always(String label) =>
        (scope: '$action ${whom.join(' ')}', label: label);
    final nothingSent = say(
      'The app for this opens on the phone, and you decide whether to send it.',
    );
    return switch (action) {
      'call' => card(
        say,
        say('Call a number'),
        operation: action,
        explanation: say(
          'The phone app opens with this number, and you decide whether to '
          'call.',
        ),
        recipients: names,
        always: always(say('calling {who}', {'who': shown})),
      ),
      'email' => card(
        say,
        say('Prepare an email'),
        operation: action,
        explanation: nothingSent,
        recipients: names,
        lines: [
          detail(
            say,
            subject,
            (text) => say('Subject: {text}', {'text': text}),
          ),
        ],
        body: body,
        canBeUndone: true,
        always: always(say('preparing emails to {who}', {'who': shown})),
      ),
      _ => card(
        say,
        say('Prepare a text message'),
        operation: action,
        explanation: nothingSent,
        recipients: names,
        body: body,
        canBeUndone: true,
        always: always(say('preparing text messages to {who}', {'who': shown})),
      ),
    };
  }
}
