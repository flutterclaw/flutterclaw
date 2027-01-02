import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../api/principal.dart';
import '../../api/shell_setup.dart';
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
import 'job_watch.dart';
import 'linux_setup.dart';
import 'shell_access.dart';
import 'terminal_output.dart';

/// `terminal`: shell commands in the Linux sandbox.
final class TerminalTool extends Tool
    implements
        RunsShellCommands,
        HasVariableTrust,
        NamesTargets,
        PagesItsResults,
        FitsItsFailures,
        NeedsSetUp,
        ExplainsAbsence {
  TerminalTool(this._kernel, this._jobs, this._watch, this._shaper);

  /// Linux on an iPhone runs in an interpreter.
  static const String _slowly =
      ' This phone emulates the computer that runs it, so programs are much '
      'slower than usual: install only what the task needs, and give long work '
      'a longer timeout.';

  final Kernel _kernel;
  final BackgroundJobs _jobs;
  final JobWatch _watch;
  final ResultShaper _shaper;

  @override
  late final ToolDescriptor descriptor = ToolDescriptor(
    name: 'terminal',
    description:
        'Run a shell command in the Linux sandbox of the phone (Alpine). Each '
        'call is a new shell in ${ShellExecutor.workspacePath}, the workspace of '
        'the file tools, so changes of directory and variables do not stay. '
        'Your home is only yours; packages you install are there for all '
        'agents. A command has no input unless it is interactive, so use '
        'flags that avoid questions. Long output is shortened by itself; do not pipe it through '
        'head or tail. Use the file tools to read, search and change files. '
        'With background the command goes on after the call; watch it with the '
        'process tool.${_kernel.host.status.platform == 'ios' ? _slowly : ''}',
    parameters: schema(
      {
        'command': text(),
        'background': flag(
          'Only for what has to go on after this call, such as a server.',
          fallback: false,
        ),
        'notify': flag(
          'With background: you hear when it ends, in a turn of its own, so you '
          'need not wait. For what ends by itself, such as an installation or a '
          'conversion; never for a server.',
          fallback: false,
        ),
        'interactive': flag(
          'For a command that asks something only the user can answer, such as '
          'a yes, a code or a password. The user sees what it prints and types '
          'the answers in the app. It is a pipe and not a terminal, so programs '
          'that insist on one do not work. Say first what it is going to ask. '
          'With background you type the answers yourself, with submit of the '
          'process tool.',
          fallback: false,
        ),
        'timeout': integer(
          'Seconds to wait. A command that may take more than $longestCall goes on '
          'in the background, and you hear when it ends. An interactive one '
          'waits $longestCall.',
          min: 1,
          max: JobWatch.longest.inSeconds,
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
    // Both limits are kept here, and a command says itself how long it may take.
    timeout: setUpPatience + const Duration(seconds: longestCall + 20),
  );

  @override
  bool isAvailable(Principal principal) => absenceReason == null;

  @override
  String? get absenceReason =>
      hasShell(_kernel) || linuxSetupOf(_kernel) != null ? null : absentShell;

  /// One that goes on already is only waited for.
  @override
  bool get needsSetUp => linuxSetupOf(_kernel)?.isRunning == false;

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
  ToolActionSummary describe(JsonMap arguments, Phrases say) => needsSetUp
      ? _describeSetup(linuxSetupOf(_kernel)!, arguments, say)
      : ToolActionSummary(
          action: shownCommand(arguments, say),
          explanation: say('Runs a command in the Linux sandbox.'),
          scope: 'shell',
          scopeLabel: say('running commands in the sandbox'),
          facts: const ActionFacts(runsOn: ShellExecutor.placeName),
        );

  /// No answer is kept: the next command is another question.
  static ToolActionSummary _describeSetup(
    ShellSetup setup,
    JsonMap arguments,
    Phrases say,
  ) => ToolActionSummary(
    action: shownCommand(arguments, say),
    explanation: say(
      'This needs Linux. It is set up inside the app first, once: {download} MB '
      'to download, about {space} MB on the phone. Then the command runs.',
      {
        'download': megabytes(setup.downloadBytes),
        'space': megabytes(setup.installedBytes),
      },
    ),
    facts: const ActionFacts(runsOn: ShellExecutor.placeName),
  );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final command = arguments.requireStr('command');
    if (command.trim().isEmpty) {
      throw const ToolFailure('The command is empty.');
    }
    if (!hasShell(_kernel) && linuxSetupOf(_kernel) != null) {
      try {
        await setUpLinux(
          _kernel,
          cancel: context.cancel,
          onProgress: context.onProgress,
        );
      } on ShellSetupFailure catch (failure) {
        return ToolResult.error(
          '${tellSetupFailure(failure, const Phrases())} The command did not '
          'run. Tell the user, and do not try it again in this turn.',
          summary: tellSetupFailure(failure, context.say),
          wasExecuted: false,
        );
      }
    }
    final workdir = sandboxDirectory(arguments.text('workdir'));
    if (goesOnAlone(arguments)) {
      return _start(command, workdir, arguments, context);
    }
    // Only the app has a field to type into, and it shows the chat.
    final isAsked = arguments.flag('interactive');
    final canType = isAsked && context.principal.surface == Surface.app;
    final seconds =
        (arguments.integer('timeout') ?? (canType ? longestCall : 180)).clamp(
          1,
          longestCall,
        );
    final shell = shellOf(_kernel);
    final progress = context.onProgress;
    final sessionId = context.sessionId;
    // Ends this command alone.
    final stop = context.cancel.child();
    final running = sessionId == null
        ? null
        : _kernel.foreground.begin(
            sessionId: sessionId,
            command: command,
            stop: stop,
            takesInput: canType,
          );
    final ShellResult result;
    try {
      result = await shell.run(
        ShellCommand(
          owner: ShellOwner.agent(context.agentId),
          command: command,
          workspace: context.workspace,
          workingDirectory: workdir,
          environment: quietEnvironment,
          typed: running?.typed,
          timeout: Duration(seconds: seconds),
        ),
        cancel: stop,
        onOutput: progress == null && running == null
            ? null
            : (chunk) {
                final text = plainOutput(chunk);
                progress?.call(ToolProgress(output: text));
                running?.wrote(text);
              },
      );
    } finally {
      running?.end();
      stop.dispose();
    }
    context.cancel.throwIfCancelled();
    final output = plainOutput(result.output).trimRight();
    final fitted = fitOutput(
      output,
      maxChars: min(maxOutputChars, _shaper.budgetFor(context.agentId)),
    );
    final path = fitted.wasCut && sessionId != null
        ? _shaper.spill.save(
            output,
            sessionId: sessionId,
            name: context.callId ?? 'terminal',
            isUntrusted: readsTextOfOthers(command),
          )
        : null;
    final code = result.exitCode;
    final wasStopped = stop.isCancelled;
    final notes = [
      if (result.wasTruncated) '[Only the end of the output was kept.]',
      if (path != null) '[Full output: $path. Read it with read_file.]',
      if (hasHidden(output)) hiddenNote,
      if (!canType && _asksAtEnd(output))
        '[It asked something and had no input. Use a flag that answers it, or '
            'interactive.]',
      if (running?.hasTyped ?? false) '[The user typed into the command.]',
      if (isAsked && !canType)
        '[Nobody could type into it: the user did not ask in the app.]',
      if (wasStopped)
        '[The user stopped the command. Do not start it again unasked.]'
      else if (code == 124)
        '[Stopped after $seconds seconds. ${switch (seconds) {
          < longestCall => 'Set a longer timeout, or use background.',
          _ when isAsked => 'That is the most for a command that asks.',
          _ => 'With a longer timeout it goes on in the background.',
        }}]'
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
      summary: wasStopped
          ? context.say('Stopped by you')
          : code == 0
          ? oneLine(command, 80)
          : context.say('Exit code {code}', {'code': code}),
      data: {'exit_code': code},
    );
  }

  /// Starts [command] in the background, and waits for its end when somebody
  /// wants to hear of it.
  Future<ToolResult> _start(
    String command,
    String? workdir,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final isMoved = !arguments.flag('background');
    final isAsked = isMoved || arguments.flag('notify');
    final isTold = isAsked && JobWatch.canTell(context) && !_watch.isFull;
    final job = await _jobs.start(
      command,
      agentId: context.agentId,
      sessionId: context.sessionId,
      workspace: context.workspace,
      workdir: workdir,
      cancel: context.cancel,
      takesInput: arguments.flag('interactive'),
      notice: isTold ? _watch.noticeFor(context) : null,
    );
    if (isTold) _watch.watch(job);
    return ToolResult(
      text: canonicalJson({
        'session_id': job.id,
        'status': 'running',
        'note': [
          if (isMoved)
            'A call waits $longestCall seconds at most, so the command goes on '
                'in the background.',
          if (isTold) ...[
            'You hear when it ends, in a turn of its own. Do not wait for it: go '
                'on with something else, or tell the user that you will report.',
            'The phone stays awake for it, for ${JobWatch.longest.inHours} '
                'hours at most.',
            if (_kernel.host.status.platform == 'ios')
              'On this iPhone it ends about half a minute after the app has left '
                  'the screen, unless the phone is kept running as a server.',
          ] else ...[
            'Watch it with process (poll, log, wait, kill'
                '${job.takesInput ? ', submit, write, close' : ''}). It only '
                'runs while the phone is awake for the app.',
            if (isAsked)
              'You will not hear of its end by yourself, so wait for it with '
                  'process if you need it.',
          ],
        ].join(' '),
      }),
      summary: context.say('Started in the background'),
      data: {'process_id': job.id},
    );
  }

  static final RegExp _question = RegExp(
    r'(?:[\[(](?:y|yes)(?:/(?:n|no))?[\])]|(?:password|passphrase)[^\n]*:)'
    r'[?:]?\s*$',
    caseSensitive: false,
  );

  /// Whether the last line asks for a yes or a password, and nobody answered.
  static bool _asksAtEnd(String output) => _question.hasMatch(output);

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
