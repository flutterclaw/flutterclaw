import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../policy/shell_command.dart';
import '../policy/shell_parser.dart';
import '../tool_failure.dart';

/// Variables that keep programs from waiting for a person.
const Map<String, String> quietEnvironment = {
  'TERM': 'dumb',
  'PAGER': 'cat',
  'GIT_PAGER': 'cat',
  'GIT_TERMINAL_PROMPT': '0',
  'PYTHONUNBUFFERED': '1',
  'DEBIAN_FRONTEND': 'noninteractive',
};

/// The sandbox, or a [ToolFailure] when it cannot run commands.
ShellExecutor shellOf(Kernel kernel) {
  final shell = kernel.host.shell;
  if (shell == null || !shell.isReady) {
    throw const ToolFailure(absentShell);
  }
  return shell;
}

const String absentShell =
    'The Linux sandbox is not installed. The user can install it in the '
    'settings.';

bool hasShell(Kernel kernel) => kernel.host.shell?.isReady ?? false;

/// Whether [command] fetches something, so that its output may hold text of
/// strangers.
bool readsFromNetwork(String command) {
  try {
    return programsOf(command).any(
      (program) =>
          _fetchers.contains(program.name) ||
          (program.name == 'git' &&
              program.arguments.any(
                const {'clone', 'fetch', 'pull', 'ls-remote'}.contains,
              )),
    );
  } on ShellSyntaxException {
    return true;
  }
}

const Set<String> _fetchers = {
  'curl', 'wget', 'aria2c', 'lynx', 'w3m', 'links', 'nc', 'ncat', 'netcat', //
  'socat', 'ssh', 'scp', 'sftp', 'rsync', 'ftp', 'telnet', 'http', 'yt-dlp',
};

/// The command as the user sees it in a request for approval.
String shownCommand(JsonMap arguments) {
  final workdir = arguments.text('workdir');
  final command = arguments.str('command') ?? '';
  return workdir == null ? command : '(in $workdir)\n$command';
}
