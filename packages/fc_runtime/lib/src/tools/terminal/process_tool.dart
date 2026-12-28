import 'package:fc_core/fc_core.dart';

import '../../api/host.dart' show ShellExecutor;
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'background_jobs.dart';
import 'shell_access.dart';
import 'terminal_output.dart';

/// `process`: what became of commands started in the background.
final class ProcessTool extends Tool
    implements HasVariableTrust, PagesItsResults, ExplainsAbsence {
  ProcessTool(this._kernel, this._jobs);

  static const int _maxWait = 180;

  final Kernel _kernel;
  final BackgroundJobs _jobs;

  /// How much of each log the model has seen, in bytes.
  final Map<String, int> _seen = {};

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'process',
    description:
        'Watch or stop commands started with terminal in the background. poll: '
        'state and new output. log: the end of the output, or from offset. '
        'wait: until it ends or the timeout is over. kill: stop it.',
    parameters: schema(
      {
        'action': oneOf(const [
          'list',
          'poll',
          'log',
          'wait',
          'kill',
        ], 'What to do.'),
        'session_id': text('The id terminal returned, for all but list.'),
        'timeout': integer(
          'wait: seconds.',
          min: 1,
          max: _maxWait,
          fallback: 60,
        ),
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
    return _kernel.storage
        .readAll('jobs.')
        .entries
        .where((entry) => entry.key.contains(id))
        .map((entry) => tryDecodeJsonObject(entry.value)?.str('command') ?? '')
        .any(readsTextOfOthers);
  }

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: _deed(
          say,
          arguments.str('action'),
          arguments.str('session_id') ?? '',
        ),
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
    switch (action) {
      case 'poll':
        return _output(
          job,
          await _jobs.report(
            job,
            cancel: context.cancel,
            from: _seen[job.id] ?? 0,
          ),
          context.say,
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
          context.say,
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
        return _output(job, report, context.say, from: from);
      case 'kill':
        await _jobs.kill(job, cancel: context.cancel);
        return ToolResult(
          text: 'Stopped ${job.id}.',
          summary: context.say('Stopped: {name}', {
            'name': oneLine(job.command, 60),
          }),
        );
    }
    throw ToolFailure('The action "$action" is not known.');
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

  ToolResult _output(
    BackgroundJob job,
    JobReport report,
    Phrases say, {
    required int from,
  }) {
    final end = from + report.output.length;
    _seen[job.id] = end;
    final output = fitOutput(plainOutput(report.output).trimRight());
    return ToolResult(
      text: [
        '[${job.id}: ${switch (report.state) {
          'running' => 'running',
          'exited' => 'ended with exit code ${report.exitCode ?? 'unknown'}',
          _ => 'gone, because the sandbox was stopped',
        }}]',
        if (output.text.isEmpty) '(no new output)' else output.text,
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
