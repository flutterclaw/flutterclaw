import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../tool_failure.dart';
import 'shell_access.dart';

/// A command that runs on after the call that started it.
final class BackgroundJob {
  const BackgroundJob({
    required this.id,
    required this.agentId,
    required this.sessionId,
    required this.command,
    required this.startedAt,
  });

  final String id;
  final String agentId;
  final String? sessionId;
  final String command;
  final DateTime startedAt;

  JsonMap toJson() => withoutNulls({
    'agent': agentId,
    'session': sessionId,
    'command': command,
    'started_at': startedAt.toIso8601String(),
  });

  static BackgroundJob? fromJson(String id, JsonMap json) {
    final startedAt = DateTime.tryParse(json.str('started_at') ?? '');
    return startedAt == null
        ? null
        : BackgroundJob(
            id: id,
            agentId: json.str('agent') ?? '',
            sessionId: json.str('session'),
            command: json.str('command') ?? '',
            startedAt: startedAt,
          );
  }
}

/// State of a job at one moment.
final class JobReport {
  const JobReport({
    required this.state,
    required this.output,
    required this.size,
    this.exitCode,
  });

  /// `running`, `exited`, or `lost` when the sandbox was stopped under it.
  final String state;
  final int? exitCode;

  /// The part of the log that was asked for.
  final List<int> output;

  /// Size of the whole log in bytes.
  final int size;
}

/// Runs commands in the background of the sandbox.
///
/// A job is a directory in the sandbox with the script, its log, its process id
/// and finally its exit code. Nothing has to stay connected to it, so it also
/// survives a restart of the runtime as long as the sandbox itself lives.
final class BackgroundJobs {
  BackgroundJobs(this._kernel);

  static const int maxJobs = 8;
  static const String _base = '/tmp/fc-jobs';
  static const String _keyPrefix = 'jobs.';
  static final RegExp _idPattern = RegExp(r'^proc_[0-9a-f]{12}$');

  final Kernel _kernel;

  /// Jobs of an agent, newest first.
  List<BackgroundJob> of(String agentId) => [
    for (final MapEntry(:key, :value)
        in _kernel.storage.readAll(_keyPrefix).entries)
      if (BackgroundJob.fromJson(
            key.substring(_keyPrefix.length),
            tryDecodeJsonObject(value) ?? const {},
          )
          case final job? when job.agentId == agentId)
        job,
  ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  /// Finds a job by its id or the beginning of it.
  BackgroundJob find(String agentId, String id) {
    final wanted = id.startsWith('proc_') ? id : 'proc_$id';
    final jobs = [
      for (final job in of(agentId))
        if (job.id.startsWith(wanted)) job,
    ];
    if (jobs.length == 1 && _idPattern.hasMatch(jobs.single.id)) {
      return jobs.single;
    }
    throw ToolFailure(
      jobs.isEmpty
          ? 'There is no process "$id". Use action "list".'
          : 'Several processes start with "$id".',
    );
  }

  Future<BackgroundJob> start(
    String command, {
    required String agentId,
    required String? sessionId,
    required String workspace,
    required String? workdir,
    required CancelToken cancel,
  }) async {
    final shell = shellOf(_kernel);
    await _forgetFinished(agentId, cancel);
    if (of(agentId).length >= maxJobs) {
      throw const ToolFailure(
        'There are already $maxJobs background processes. Stop one with '
        'process first.',
      );
    }
    final job = BackgroundJob(
      id: 'proc_${randomHex(6)}',
      agentId: agentId,
      sessionId: sessionId,
      command: command,
      startedAt: _kernel.now,
    );
    final directory = '$_base/${job.id}';
    // `set -m` gives the job a process group of its own, so that all of it can
    // be stopped. The exit code is written to a second file and renamed, so it
    // is never seen half written.
    final result = await shell.run(
      ShellCommand(
        command:
            'umask 077; mkdir -p $directory && cat > $directory/run.sh || exit 1\n'
            'set -m\n'
            '(nohup bash -l $directory/run.sh > $directory/log 2>&1 < /dev/null; '
            'echo \$? > $directory/exit.tmp; '
            'mv $directory/exit.tmp $directory/exit) > /dev/null 2>&1 &\n'
            'echo \$! > $directory/pid',
        workspace: workspace,
        workingDirectory: workdir,
        environment: quietEnvironment,
        stdin: utf8.encode('$command\n'),
        timeout: const Duration(seconds: 30),
      ),
      cancel: cancel,
    );
    if (result.exitCode != 0) {
      throw ToolFailure(
        'The process could not be started: '
        '${utf8.decode(result.output, allowMalformed: true).trim()}',
        wasExecuted: true,
      );
    }
    _kernel.storage.write('$_keyPrefix${job.id}', jsonEncode(job.toJson()));
    return job;
  }

  /// State of [job] with its log from byte [from] on, at most [maxBytes], or
  /// the last [maxBytes] when [from] is null. With [wait] it first waits until
  /// the job ends or the time is over.
  Future<JobReport> report(
    BackgroundJob job, {
    required CancelToken cancel,
    int? from,
    int maxBytes = 50000,
    Duration wait = Duration.zero,
  }) async {
    final directory = '$_base/${job.id}';
    final result = await shellOf(_kernel).run(
      ShellCommand(
        command:
            'd=$directory\n'
            'alive() { [ -f "\$d/pid" ] && kill -0 "\$(cat "\$d/pid")" 2>/dev/null; }\n'
            'n=${wait.inSeconds}\n'
            'while [ "\$n" -gt 0 ] && [ ! -f "\$d/exit" ] && alive; do\n'
            '  sleep 1; n=\$((n - 1))\n'
            'done\n'
            'if [ -f "\$d/exit" ]; then echo "exited \$(cat "\$d/exit")"\n'
            'elif alive; then echo running\n'
            // It may have ended between the two questions.
            'elif [ -f "\$d/exit" ]; then echo "exited \$(cat "\$d/exit")"\n'
            'else echo lost; fi\n'
            'if [ -f "\$d/log" ]; then wc -c < "\$d/log"; else echo 0; fi\n'
            'if [ -f "\$d/log" ]; then '
            '${from == null ? 'tail -c $maxBytes "\$d/log"' : 'tail -c +${from + 1} "\$d/log" | head -c $maxBytes'}'
            '; fi',
        timeout: wait + const Duration(seconds: 30),
        maxOutputBytes: maxBytes + 200,
      ),
      cancel: cancel,
    );
    cancel.throwIfCancelled();
    final bytes = result.output;
    final first = bytes.indexOf(10);
    final second = first < 0 ? -1 : bytes.indexOf(10, first + 1);
    if (second < 0) {
      throw const ToolFailure('The sandbox did not answer.', wasExecuted: true);
    }
    final state = ascii.decode(bytes.sublist(0, first), allowInvalid: true);
    return JobReport(
      state: state.split(' ').first,
      exitCode: state.startsWith('exited ')
          ? int.tryParse(state.substring(7).trim())
          : null,
      size:
          int.tryParse(
            ascii
                .decode(bytes.sublist(first + 1, second), allowInvalid: true)
                .trim(),
          ) ??
          0,
      output: bytes.sublist(second + 1),
    );
  }

  /// Stops the job and everything it started: politely, then by force.
  Future<void> kill(BackgroundJob job, {required CancelToken cancel}) async {
    final directory = '$_base/${job.id}';
    await shellOf(_kernel).run(
      ShellCommand(
        command:
            'p="\$(cat $directory/pid 2>/dev/null)"; [ -n "\$p" ] || exit 0\n'
            'kill -TERM -- "-\$p" 2>/dev/null || kill -TERM "\$p" 2>/dev/null\n'
            'n=20; while [ "\$n" -gt 0 ] && kill -0 "\$p" 2>/dev/null; do '
            'sleep 0.1; n=\$((n - 1)); done\n'
            'kill -KILL -- "-\$p" 2>/dev/null\n'
            '[ -f $directory/exit ] || echo 143 > $directory/exit',
        timeout: const Duration(seconds: 15),
      ),
      cancel: cancel,
    );
  }

  void forget(BackgroundJob job) =>
      _kernel.storage.write('$_keyPrefix${job.id}', null);

  /// Drops what is known about the jobs of an agent, without touching the
  /// sandbox.
  void forgetAll(String agentId) => of(agentId).forEach(forget);

  /// Drops jobs that ended long ago or whose sandbox is gone, with their files.
  Future<void> _forgetFinished(String agentId, CancelToken cancel) async {
    final jobs = of(agentId);
    if (jobs.length < maxJobs) return;
    for (final job in jobs.reversed) {
      final report = await this.report(job, cancel: cancel, maxBytes: 1);
      if (report.state == 'running') continue;
      await shellOf(_kernel).run(
        ShellCommand(
          command: 'rm -rf $_base/${job.id}',
          timeout: const Duration(seconds: 15),
        ),
        cancel: cancel,
      );
      forget(job);
    }
  }
}
