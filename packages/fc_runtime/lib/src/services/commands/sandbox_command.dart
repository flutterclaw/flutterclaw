import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/host.dart';
import '../../api/principal.dart';
import '../../api/shell_setup.dart';
import '../../tools/policy/command_floor.dart';
import '../../tools/policy/shell_command.dart';
import '../../tools/policy/shell_parser.dart';
import '../../tools/terminal/linux_setup.dart';
import '../../tools/terminal/shell_access.dart';
import '../../tools/terminal/terminal_output.dart';
import '../../tools/text_window.dart';
import 'slash_command.dart';

/// As long as a command of the terminal tool that says nothing about it.
const Duration _usualTime = Duration(minutes: 3);

/// A phone unpacks slowly, and the connection may be slow too.
const Duration _installTime = Duration(minutes: 10);

/// More than this no messenger shows well.
const int _messengerReply = 3000;

/// The end of the output that is kept for whoever has the room to read it.
const int _mostOutput = 256 * 1024;

const Set<String> _installers = {
  'apk', 'apt', 'apt-get', 'pip', 'pip3', 'pipx', 'uv', 'npm', 'npx', 'pnpm', //
  'yarn', 'gem', 'bundle', 'cargo', 'go', 'composer',
};

/// How long [command] may take: installing and fetching take their time.
Duration timeFor(String command) =>
    readsFromNetwork(command) || _isInstall(command)
    ? _installTime
    : _usualTime;

bool _isInstall(String command) {
  try {
    return programsOf(command).any(
      (program) =>
          _installers.contains(program.name) ||
          // `python3 -m pip install x`
          program.arguments.any(const {'pip', 'ensurepip'}.contains),
    );
  } on ShellSyntaxException {
    return false;
  }
}

/// Whether [command] searches its input instead of the directory as soon as it has
/// one, and so would wait for somebody to type.
bool _searchesItsInput(String command) {
  try {
    return programsOf(
      command,
    ).any((program) => const {'rg', 'ag', 'ack', 'fzf'}.contains(program.name));
  } on ShellSyntaxException {
    return true;
  }
}

/// `/sh`. The owner wrote the command, so nobody is asked again. What the user
/// has forbidden, and what no mode allows, stays refused.
Future<CommandOutcome> runInSandbox(CommandCall call) async {
  final kernel = call.kernel;
  final say = call.say;
  final command = call.arguments;
  final shell = kernel.host.shell;
  if (shell == null) {
    return commandError(say('There is no Linux on this device.'));
  }
  if (!shell.isReady) return _setUp(call);
  final terminal = kernel.tools
      .toolsOf(call.agent.id, by: call.by)
      .where((tool) => tool.descriptor.name == 'terminal')
      .firstOrNull;
  if (terminal == null || !terminal.isEnabled) {
    return commandError(
      say('Commands are turned off for {name}.', {'name': call.agent.name}),
    );
  }
  if (command.isEmpty) {
    return commandError(say('Write the command after /sh.'));
  }
  if (commandRefusal(kernel, command) case final refusal?) {
    return commandError(refusal);
  }
  // The app has a field for what the command asks.
  final canType = call.by.surface == Surface.app && !_searchesItsInput(command);
  final time = canType ? _installTime : timeFor(command);
  final lease = await kernel.host.leases.acquire(WorkKind.toolProcess);
  final stop = CancelToken();
  final running = kernel.foreground.begin(
    sessionId: call.session.id,
    command: command,
    stop: stop,
    takesInput: canType,
    isOfUser: true,
  );
  unawaited(lease.expired.then((_) => stop.cancel()));
  try {
    final result = await shell.run(
      ShellCommand(
        owner: ShellOwner.agent(call.agent.id),
        command: command,
        workspace: call.session.workspace ?? call.agent.workspace,
        environment: quietEnvironment,
        typed: running.typed,
        timeout: time,
        maxOutputBytes: _mostOutput,
      ),
      cancel: stop,
      onOutput: (chunk) => running.wrote(plainOutput(chunk)),
    );
    return await _replyOf(
      call,
      result,
      ending: stop.isCancelled
          ? say('Stopped.')
          : result.exitCode == 124
          ? say('Stopped after {length}.', {'length': say.length(time)})
          : result.exitCode != 0
          ? say('Exit code {code}', {'code': result.exitCode})
          : null,
    );
  } finally {
    running.end();
    stop.dispose();
    await lease.release();
  }
}

/// `/sh setup`, where there is no Linux yet. In a chat with the owner nobody is
/// asked with a card, so the answer to any other command says what it takes.
Future<CommandReply> _setUp(CommandCall call) async {
  final say = call.say;
  final setup = linuxSetupOf(call.kernel);
  if (setup == null) {
    return commandError(
      say(
        'Linux is not installed yet. Install it in the app under '
        'Connect, Advanced, Linux.',
      ),
    );
  }
  if (!setup.isRunning && call.arguments.toLowerCase() != 'setup') {
    return commandError(
      say(
        'Linux is not set up yet: {download} MB to download, about {space} MB '
        'on the phone. Write /sh setup to set it up, then send the command '
        'again.',
        {
          'download': megabytes(setup.downloadBytes),
          'space': megabytes(setup.installedBytes),
        },
      ),
    );
  }
  final lease = await call.kernel.host.leases.acquire(WorkKind.toolProcess);
  final stop = CancelToken();
  final running = call.kernel.foreground.begin(
    sessionId: call.session.id,
    command: '/sh ${call.arguments}',
    stop: stop,
    takesInput: false,
    isOfUser: true,
  );
  unawaited(lease.expired.then((_) => stop.cancel()));
  try {
    await setUpLinux(call.kernel, cancel: stop);
    return CommandReply(say('Linux is ready.'));
  } on CancelledException {
    return commandError(say('Setting up Linux was stopped.'));
  } on ShellSetupFailure catch (failure) {
    return commandError(tellSetupFailure(failure, say));
  } finally {
    running.end();
    stop.dispose();
    await lease.release();
  }
}

/// The app folds a long output. A messenger gets the end of it as text, and all
/// of it as a file.
Future<CommandReply> _replyOf(
  CommandCall call,
  ShellResult result, {
  required String? ending,
}) async {
  final say = call.say;
  final whole = plainOutput(result.output).trimRight();
  final isLong =
      call.by.surface == Surface.directMessage &&
      whole.length > _messengerReply;
  final shown = isLong ? '…${safeTail(whole, _messengerReply)}' : whole;
  MediaPart? file;
  if (isLong) {
    const name = 'output.txt';
    final attachment = await call.kernel.media.import(
      Stream.value(utf8.encode(whole)),
      name: name,
      mimeType: 'text/plain',
    );
    file = MediaPart(mimeType: 'text/plain', blob: attachment.blob, name: name);
  }
  return CommandReply(
    [
      if (result.wasTruncated) say('Only the end of the output was kept.'),
      if (shown.isEmpty) say('No output.') else fenced(shown),
      ?ending,
    ].join('\n'),
    isError: result.exitCode != 0,
    files: [?file],
  );
}

/// [text] in a fence that is longer than any in it.
String fenced(String text) {
  final longest = RegExp('`{3,}')
      .allMatches(text)
      .fold(3, (most, run) => run[0]!.length > most ? run[0]!.length : most);
  final fence = '`' * (longest + 1);
  return '$fence\n$text\n$fence';
}
