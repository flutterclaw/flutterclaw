import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/schema.dart';

/// The share sheet of the system.
final class ShareTool extends PhoneTool {
  const ShareTool();

  static const int _maxBytes = 100 * 1024 * 1024;

  @override
  HostTool? offer(Phone phone) => HostTool(
    isOwnerOnly: true,
    descriptor: ToolDescriptor(
      name: 'share',
      toolset: 'phone',
      risk: ToolRisk.write,
      needsForeground: true,
      timeout: const Duration(minutes: 10),
      pathArguments: const ['paths'],
      description:
          'Open the share sheet with text and files of the workspace, for the '
          'user to send or save them where they like. It needs the app on the '
          'screen: to give a file to somebody who writes from a messenger, '
          'attach it to your answer with send_message instead.',
      parameters: schema({
        'text': string(),
        'subject': string('For apps that have one, such as e-mail'),
        'paths': array(string(), 'Files of the workspace, at most 10'),
      }),
    ),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final (:text, :subject, :names) = _shared(request.arguments);
    final workspace = request.workspace;
    final paths = [for (final name in names) workspace.existingFile(name)];
    final total = paths.fold(0, (sum, path) => sum + File(path).lengthSync());
    if (total > _maxBytes) {
      throw const PhoneToolError('At most 100 MB can be shared at once.');
    }
    final isShared = await request.wait(
      request.phone.doors.share(text: text, subject: subject, paths: paths),
    );
    return ToolResult(
      text: isShared
          ? 'The user picked where to share it.'
          : 'The user closed the share sheet. Nothing was shared.',
    );
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final (:text, :subject, :names) = _shared(request.arguments);
    final say = request.say;
    return card(
      say,
      say('Open the share sheet'),
      explanation: say('You choose where it goes, or close the sheet.'),
      files: names,
      lines: [
        detail(say, subject, (text) => say('Subject: {text}', {'text': text})),
      ],
      body: text,
      canBeUndone: true,
      always: (scope: 'share', label: say('opening the share sheet')),
    );
  }

  static ({String? text, String? subject, List<String> names}) _shared(
    Arguments args,
  ) {
    final text = args.text('text', max: 100000);
    final names = args.texts('paths', max: 10, maxLength: 1024) ?? const [];
    if (text == null && names.isEmpty) {
      throw const PhoneToolError('Give "text" or "paths" to share.');
    }
    return (text: text, subject: args.text('subject', max: 500), names: names);
  }
}
