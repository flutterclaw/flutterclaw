import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../attachments/attachment_place.dart';
import '../../kernel/kernel.dart';
import '../policy/shell_command.dart';
import '../policy/shell_parser.dart';
import '../text_window.dart';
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

/// The directory a model means by [path], as an absolute one in the sandbox.
/// Null leaves the start in the workspace.
String? sandboxDirectory(String? path) => switch (path?.trim()) {
  null || '' || '.' => null,
  final path when path.startsWith('/') || path.startsWith('~') => path,
  final path => '${ShellExecutor.workspacePath}/$path',
};

/// Whether what [command] prints may be text of others: something it fetches, or
/// a file somebody sent.
bool readsTextOfOthers(String command) =>
    command.contains(attachmentsFolder) || readsFromNetwork(command);

/// Whether [command] fetches something, so that its output may hold text of
/// strangers.
bool readsFromNetwork(String command) {
  // An address in the script of another language, such as Python.
  if (_address.hasMatch(command)) return true;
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

final RegExp _address = RegExp(
  r'(?:https?|ftps?|wss?)://',
  caseSensitive: false,
);

const Set<String> _fetchers = {
  'curl', 'wget', 'aria2c', 'lynx', 'w3m', 'links', 'nc', 'ncat', 'netcat', //
  'socat', 'ssh', 'scp', 'sftp', 'rsync', 'ftp', 'telnet', 'http', 'yt-dlp',
  'https', 'xh', 'gh', 'glab', 'dig', 'himalaya', 'gallery-dl', 'lftp',
};

/// The longest a call waits for a command, in seconds.
const int longestCall = 600;

/// Whether a command goes on after the call that starts it. One that is given more
/// time than a call has would be stopped in the middle of its work otherwise.
bool goesOnAlone(JsonMap arguments) =>
    arguments.flag('background') ||
    !arguments.flag('interactive') &&
        (arguments.integer('timeout') ?? 0) > longestCall;

/// The command as the user sees it in a request for approval.
String shownCommand(JsonMap arguments, Phrases say) {
  final workdir = arguments.text('workdir');
  final command = arguments.str('command') ?? '';
  return [
    if (workdir != null)
      say('(in {folder})', {'folder': oneLine(workdir, 300)}),
    if (goesOnAlone(arguments)) say('(keeps running in the background)'),
    command,
  ].join('\n');
}
