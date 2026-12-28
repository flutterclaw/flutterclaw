import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../../kernel/kernel.dart';
import '../pipeline/result_shaper.dart';
import '../policy/command_guard.dart' show simpleCommandsOf;
import '../policy/shell_command.dart';
import '../policy/shell_parser.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'background_jobs.dart';
import 'shell_access.dart';
import 'terminal_output.dart';

/// `terminal`: shell commands in the Linux sandbox.
final class TerminalTool extends Tool
    implements
        RunsShellCommands,
        HasVariableTrust,
        NamesTargets,
        PagesItsResults,
        ExplainsAbsence {
  TerminalTool(this._kernel, this._jobs, this._shaper);

  static const int _maxTimeout = 600;

  final Kernel _kernel;
  final BackgroundJobs _jobs;
  final ResultShaper _shaper;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'terminal',
    description:
        'Run a shell command in the Linux sandbox of the phone (Alpine). Each '
        'call is a new shell in ${ShellExecutor.workspacePath}, the workspace of '
        'the file tools, so changes of directory and variables do not stay. '
        'Your home is only yours; packages you install are there for all '
        'agents. Nobody can type into a command, so use flags that avoid '
        'questions. Long output is shortened by itself; do not pipe it through '
        'head or tail. Use the file tools to read, search and change files. '
        'With background the command goes on after the call; watch it with the '
        'process tool.',
    parameters: schema(
      {
        'command': text(),
        'background': flag(
          'Only for what has to go on after this call, such as a server.',
          fallback: false,
        ),
        'timeout': integer(
          'Seconds to wait.',
          min: 1,
          max: _maxTimeout,
          fallback: 180,
        ),
        'workdir': text(
          'Directory to start in, inside the sandbox or relative to the '
          'workspace.',
        ),
      },
      required: ['command'],
    ),
    toolset: 'terminal',
    risk: ToolRisk.sandbox,
    timeout: const Duration(seconds: _maxTimeout + 20),
  );

  @override
  bool isAvailable(Principal principal) => hasShell(_kernel);

  @override
  String? get absenceReason => hasShell(_kernel) ? null : absentShell;

  @override
  String? commandOf(JsonMap arguments) => arguments.str('command');

  /// Every program of the line, because a rule for `git *` is not about what comes
  /// after a `;`.
  @override
  ArgumentNames namesIn(JsonMap arguments) => {
    'command': [
      for (final program in simpleCommandsOf(commandOf(arguments) ?? ''))
        [program],
    ],
  };

  @override
  String directoryOf(JsonMap arguments) =>
      sandboxDirectory(arguments.text('workdir')) ??
      ShellExecutor.workspacePath;

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      readsTextOfOthers(arguments.str('command') ?? '') ||
      isInAttachments(arguments.str('workdir') ?? '') ||
      result.text.contains('$attachmentsFolder/');

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: shownCommand(arguments, say),
        explanation: say('Runs a command in the Linux sandbox.'),
        scope: 'shell',
        scopeLabel: say('running commands in the sandbox'),
        facts: const ActionFacts(runsOn: ShellExecutor.placeName),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final command = arguments.requireStr('command');
    if (command.trim().isEmpty) {
      throw const ToolFailure('The command is empty.');
    }
    final workdir = sandboxDirectory(arguments.text('workdir'));
    if (arguments.flag('background')) {
      final job = await _jobs.start(
        command,
        agentId: context.agentId,
        sessionId: context.sessionId,
        workspace: context.workspace,
        workdir: workdir,
        cancel: context.cancel,
      );
      return ToolResult(
        text: canonicalJson({
          'session_id': job.id,
          'status': 'running',
          'note':
              'Watch it with process (poll, log, wait, kill). It only runs '
              'while the phone is awake for the app.',
        }),
        summary: context.say('Started in the background'),
        data: {'process_id': job.id},
      );
    }
    final seconds = (arguments.integer('timeout') ?? 180).clamp(1, _maxTimeout);
    final progress = context.onProgress;
    final result = await shellOf(_kernel).run(
      ShellCommand(
        owner: ShellOwner.agent(context.agentId),
        command: command,
        workspace: context.workspace,
        workingDirectory: workdir,
        environment: quietEnvironment,
        timeout: Duration(seconds: seconds),
      ),
      cancel: context.cancel,
      onOutput: progress == null
          ? null
          : (chunk) => progress(ToolProgress(output: plainOutput(chunk))),
    );
    context.cancel.throwIfCancelled();
    final output = plainOutput(result.output).trimRight();
    final fitted = fitOutput(output);
    final sessionId = context.sessionId;
    final path = fitted.wasCut && sessionId != null
        ? _shaper.spill.save(
            output,
            sessionId: sessionId,
            name: context.callId ?? 'terminal',
            isUntrusted: readsTextOfOthers(command),
          )
        : null;
    final code = result.exitCode;
    final notes = [
      if (result.wasTruncated) '[Only the end of the output was kept.]',
      if (path != null) '[Full output: $path. Read it with read_file.]',
      if (code == 124)
        '[Stopped after $seconds seconds. Set a longer timeout, or use '
            'background.]'
      else if (code != 0)
        '[Exit code $code${_isJustNo(command, code) ? ', which here means '
                  'that nothing was found or the texts differ' : ''}]',
    ];
    return ToolResult(
      text: [
        if (fitted.text.isEmpty && notes.isEmpty)
          '(no output)'
        else if (fitted.text.isNotEmpty)
          fitted.text,
        ...notes,
      ].join('\n'),
      isError: code != 0 && !_isJustNo(command, code),
      summary: code == 0
          ? oneLine(command, 80)
          : context.say('Exit code {code}', {'code': code}),
      data: {'exit_code': code},
    );
  }

  /// Programs that answer a question with exit code 1.
  static bool _isJustNo(String command, int code) {
    if (code != 1) return false;
    try {
      return const {
        'grep', 'egrep', 'fgrep', 'rg', 'diff', 'cmp', 'test', '[', 'which', //
        'pgrep',
      }.contains(programsOf(command).lastOrNull?.name);
    } on ShellSyntaxException {
      return false;
    }
  }
}
