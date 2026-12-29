import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/schema.dart';

/// A notification of the app itself, for what the user should hear of now.
final class NotifyTool extends PhoneTool {
  const NotifyTool();

  static const int _maxTitle = 100;
  static const int _maxMessage = 1000;

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.notices)) return null;
    return HostTool(
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'notify',
        toolset: 'phone',
        risk: ToolRisk.write,
        description:
            'Show a notification on the phone of the user, when they should '
            'hear of something now: a result they wait for, or something they '
            'must not miss. A tap opens this conversation. The user is told '
            'about your answers anyway, so do not repeat one here.',
        parameters: schema(
          {
            'title': string('A few words'),
            'message': string('What happened, in a sentence or two'),
            'silent': boolean('No sound and no vibration'),
          },
          required: ['title'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final title = args.require('title', max: _maxTitle);
    final message = args.text('message', max: _maxMessage) ?? '';
    await request.need(PhoneAbility.notices);
    final context = request.context;
    final surface = context.principal.surface;
    await request.wait(
      request.phone.doors.notify(
        askedBy: request.askedBy,
        title: title,
        body: message,
        isSilent: args.flag('silent') ?? false,
        // The conversation of a helper is not one the user opens.
        about: switch (context.sessionId) {
          final session? when surface != Surface.subagent => (
            agentId: context.agentId,
            sessionId: session,
          ),
          _ => null,
        },
        isFromRoutine: surface == Surface.scheduled,
      ),
    );
    return const ToolResult(text: 'The notification is shown.');
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final say = request.say;
    return card(
      say,
      say('Show a notification'),
      explanation: say('It appears among the notifications of this phone.'),
      lines: [
        detail(
          say,
          args.require('title', max: _maxTitle),
          (text) => say('Title: {title}', {'title': text}),
        ),
        detail(
          say,
          args.text('message', max: _maxMessage),
          (text) => say('Text: {text}', {'text': text}),
        ),
      ],
      canBeUndone: true,
      always: (scope: 'notify', label: say('showing notifications')),
    );
  }
}
