import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/host.dart' show ShellExecutor;
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../attachments/attachment_place.dart' show attachmentsFolder;
import '../../kernel/kernel.dart';
import '../policy/shell_command.dart';
import '../policy/shell_parser.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'background_jobs.dart';
import 'shell_access.dart';
import 'terminal_output.dart';

/// `process`: what became of commands started in the background.
final class ProcessTool extends Tool
    implements
        RunsShellCommands,
        HasVariableTrust,
        PagesItsResults,
        ExplainsAbsence {
  ProcessTool(this._kernel, this._jobs);

  static const int _maxWait = 180;

  final Kernel _kernel;
  final BackgroundJobs _jobs;

  /// How much of each log the model has seen, in bytes.
  final Map<String, int> _seen = {};

  /// The line that was begun with write in each input, which counts with the rest
  /// of it.
  final Map<String, String> _begun = {};

  static const Set<String> _typing = {'write', 'submit'};

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'process',
    description:
        'Watch or stop commands started with terminal in the background. poll: '
        'state and new output. log: the end of the output, or from offset. '
        'wait: until it ends or the timeout is over. kill: stop it. '
        'For one started with interactive: submit sends data and Enter, write '
        'sends data as it is, close ends its input.',
    parameters: schema(
      {
        'action': oneOf(const [
          'list',
          'poll',
          'log',
          'wait',
          'kill',
          'write',
          'submit',
          'close',
        ], 'What to do.'),
        'session_id': text('The id terminal returned, for all but list.'),
        'timeout': integer(
          'wait: seconds.',
          min: 1,
          max: _maxWait,
          fallback: 60,
        ),
        'data': text('write, submit: what to type.'),
        'offset': integer('log: first byte to read.', min: 0),
      },
      required: ['action'],
    ),
    toolset: 'terminal',
    risk: ToolRisk.sandbox,
    timeout: const Duration(seconds: _maxWait + 40),
  );

  @override
  bool isAvailable(Principal principal) => hasShell(_kernel);

  @override
  String? get absenceReason => hasShell(_kernel) ? null : absentShell;

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) {
    final id = arguments.text('session_id')?.trim();
    if (id == null) return false;
    return result.text.contains('$attachmentsFolder/') ||
        _jobs
            .named(id)
            .any((job) => job.wasToldToFetch || readsTextOfOthers(job.command));
  }

  /// What is typed into a shell is a command like any other, and what another
  /// program gets is judged as a script for it.
  @override
  String? commandOf(JsonMap arguments) {
    final typed = _typedIn(arguments);
    final id = arguments.text('session_id')?.trim();
    if (typed == null || id == null) return null;
    final jobs = _jobs.named(id);
    final names = {for (final job in jobs) ..._programsIn(job)};
    final begun = jobs.map((job) => _begun[job.id]).nonNulls.join();
    final program = names.any(_shells.contains)
        ? 'bash'
        : names.lastOrNull ?? 'bash';
    return "$program <<'$_end'\n$begun$typed\n$_end";
  }

  static const String _end = 'END_OF_TYPED_TEXT';

  static const Set<String> _shells = {
    'bash', 'sh', 'ash', 'dash', 'zsh', 'ksh', 'fish', 'busybox', 'su', //
    'sudo', 'ssh', 'script', 'expect', 'tmux', 'screen',
  };

  static Iterable<String> _programsIn(BackgroundJob job) {
    try {
      return programsOf(job.command).map((program) => program.name);
    } on ShellSyntaxException {
      return const ['bash'];
    }
  }

  static String? _typedIn(JsonMap arguments) =>
      _typing.contains(arguments.str('action')) ? arguments.str('data') : null;

  @override
  String directoryOf(JsonMap arguments) => ShellExecutor.workspacePath;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          _deed(
            say,
            arguments.str('action'),
            arguments.str('session_id') ?? '',
          ),
          ?_typedIn(arguments),
        ].join('\n'),
        explanation: say('Controls a running command in the Linux sandbox.'),
        scope: 'shell',
        scopeLabel: say('running commands in the sandbox'),
        facts: ActionFacts(
          operation: arguments.str('action'),
          runsOn: ShellExecutor.placeName,
        ),
      );

  static String _deed(Phrases say, String? action, String id) =>
      switch (action) {
        'poll' ||
        'log' => say('Read the output of a running command: {id}', {'id': id}),
        'wait' => say('Wait for a running command: {id}', {'id': id}),
        'write' ||
        'submit' => say('Type into a running command: {id}', {'id': id}),
        'close' => say('End the input of a running command: {id}', {'id': id}),
        'kill' => say('Stop a running command: {id}', {'id': id}),
        _ => say('Look at the running commands'),
      };

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final action = arguments.requireStr('action');
    if (action == 'list') return _list(context);
    final id = arguments.text('session_id')?.trim();
    if (id == null) throw ToolFailure('$action needs a session_id.');
    final job = _jobs.find(context.agentId, id);
    return _jobs.asking(job, () => _act(job, action, arguments, context));
  }

  Future<ToolResult> _act(
    BackgroundJob job,
    String action,
    JsonMap arguments,
    ToolContext context,
  ) async {
    switch (action) {
      case 'poll':
        return _output(
          job,
          await _jobs.report(
            job,
            cancel: context.cancel,
            from: _seen[job.id] ?? 0,
          ),
          context,
          from: _seen[job.id] ?? 0,
        );
      case 'log':
        final from = arguments.integer('offset');
        final report = await _jobs.report(
          job,
          cancel: context.cancel,
          from: from,
        );
        return _output(
          job,
          report,
          context,
          from: from ?? report.size - report.output.length,
        );
      case 'wait':
        final from = _seen[job.id] ?? 0;
        final report = await _jobs.report(
          job,
          cancel: context.cancel,
          from: from,
          wait: Duration(
            seconds: (arguments.integer('timeout') ?? 60).clamp(1, _maxWait),
          ),
        );
        return _output(job, report, context, from: from);
      case 'write' || 'submit' || 'close':
        return _type(job, action, arguments, context);
      case 'kill':
        await _jobs.kill(job, cancel: context.cancel);
        _heard(job, context);
        return ToolResult(
          text: 'Stopped ${job.id}.',
          summary: context.say('Stopped: {name}', {
            'name': oneLine(job.command, 60),
          }),
        );
    }
    throw ToolFailure('The action "$action" is not known.');
  }

  /// Types, and shows what the command says to that.
  Future<ToolResult> _type(
    BackgroundJob job,
    String action,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final isEnd = action == 'close';
    final data = arguments.str('data') ?? '';
    if (action == 'write' && data.isEmpty) {
      throw const ToolFailure('write needs data.');
    }
    final text = action == 'submit' ? '$data\n' : data;
    if (!isEnd && readsTextOfOthers(text)) _jobs.markFetching(job);
    final from = _seen[job.id] ?? 0;
    await _jobs.type(
      job,
      isEnd ? null : utf8.encode(text),
      cancel: context.cancel,
    );
    final line = '${_begun.remove(job.id) ?? ''}$text';
    final rest = line.substring(line.lastIndexOf('\n') + 1);
    if (!isEnd && rest.isNotEmpty) _begun[job.id] = rest;
    final report = await _jobs.report(
      job,
      cancel: context.cancel,
      from: from,
      wait: const Duration(seconds: 1),
    );
    return _output(job, report, context, from: from);
  }

  Future<ToolResult> _list(ToolContext context) async {
    final out = <JsonMap>[];
    for (final job in _jobs.of(context.agentId)) {
      final report = await _jobs.report(
        job,
        cancel: context.cancel,
        maxBytes: 1,
      );
      out.add(
        withoutNulls({
          'session_id': job.id,
          'status': report.state,
          'exit_code': report.exitCode,
          'command': oneLine(redactSecrets(job.command), 200),
          'started_at': job.startedAt.toIso8601String(),
        }),
      );
    }
    return ToolResult(
      text: out.isEmpty
          ? 'There are no background processes.'
          : canonicalJson({'processes': out}),
    );
  }

  static String _stateOf(JobReport report, String command, Phrases say) =>
      switch (report.state) {
        'running' => say('Running: {name}', {'name': command}),
        'exited' => say('Ended: {name}', {'name': command}),
        _ => say('Gone, because the sandbox was stopped: {name}', {
          'name': command,
        }),
      };

  /// The end of [job] was shown. Another conversation of the agent can look at
  /// it too, but the news was promised to the one that started it.
  void _heard(BackgroundJob job, ToolContext context) {
    if (context.sessionId == job.sessionId) _jobs.markHeard(job);
  }

  ToolResult _output(
    BackgroundJob job,
    JobReport report,
    ToolContext context, {
    required int from,
  }) {
    final say = context.say;
    final end = from + report.output.length;
    _seen[job.id] = end;
    if (report.state != 'running') _heard(job, context);
    final output = fitOutput(plainOutput(report.output).trimRight());
    return ToolResult(
      text: [
        '[${job.id}: ${switch (report.state) {
          'running' => 'running',
          'exited' => 'ended with exit code ${report.exitCode ?? 'unknown'}',
          _ => 'gone, because the sandbox was stopped',
        }}]',
        if (output.text.isEmpty) '(no new output)' else output.text,
        if (hasHidden(output.text)) hiddenNote,
        if (end < report.size)
          '[${report.size - end} more bytes. Go on with action "log" and '
              'offset=$end.]',
      ].join('\n'),
      summary: _stateOf(report, oneLine(job.command, 60), say),
      data: withoutNulls({
        'status': report.state,
        'exit_code': report.exitCode,
      }),
    );
  }
}
