import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../../phone/pictures.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/incoming.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// Files the user hands over from the phone.
final class FilesFromUserTool extends PhoneTool {
  const FilesFromUserTool();

  static const int _maxFiles = 20;

  @override
  HostTool? offer(Phone phone) => HostTool(
    isOwnerOnly: true,
    descriptor: ToolDescriptor(
      name: 'files_from_user',
      toolset: 'phone',
      risk: ToolRisk.write,
      hasUntrustedOutput: true,
      needsForeground: true,
      timeout: const Duration(minutes: 10),
      description:
          'Let the user choose files on the phone; they are copied into the '
          'workspace. Returns their paths there.',
      parameters: schema({
        'many': boolean('default true'),
        'folder': string('Folder of the workspace, default "inbox"'),
      }),
    ),
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final many = args.flag('many') ?? true;
    final folder = args.text('folder', max: 200) ?? 'inbox';
    request.workspace.folder(folder);
    final picked = await request.wait(
      request.phone.doors.pickFiles(many: many),
      discard: (List<PhoneFile> files) =>
          files.forEach(WorkspaceFolder.discard),
    );
    if (picked.isEmpty) {
      return const ToolResult(
        text: 'The user closed the chooser without choosing a file.',
      );
    }
    picked.skip(_maxFiles).forEach(WorkspaceFolder.discard);
    final taken = await takeIn(
      request,
      picked.take(_maxFiles).toList(),
      folder: folder,
      stem: 'file',
      isLookedAt: false,
    );
    return answer({
      'files': taken.files,
      'left_out': picked.length > _maxFiles ? picked.length - _maxFiles : null,
    }, summary: request.say('Files: {count}', {'count': taken.files.length}));
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    return card(
      say,
      say('Ask you for files'),
      explanation: say('You choose the files. It gets copies of them.'),
      lines: [
        detail(
          say,
          request.arguments.text('folder', max: 200),
          (text) => say('Kept in the folder: {text}', {'text': text}),
        ),
      ],
      always: (scope: 'pick', label: say('asking you for files')),
    );
  }
}
