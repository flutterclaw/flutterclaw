import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../attachments/attachment_place.dart';
import '../../kernel/kernel.dart';
import '../tool_failure.dart';
import 'background_job.dart';
import 'shell_access.dart';

export 'background_job.dart';

/// Runs commands in the background of the sandbox.
///
/// A job is a directory in the home of its agent with the script, its log and
/// finally its exit code. Nothing has to stay connected to it, so it also
/// survives a restart of the runtime as long as the sandbox itself lives.
///
/// Its process id is in `/tmp`, which the sandbox empties when it starts anew. All
/// processes are gone then, and the same number can belong to another one. What the
/// job has said until then can still be read.
///
/// The input of a job that takes some is a named pipe next to that. A process that
/// only sleeps keeps it open, so that the job does not read its end after the
/// first line.
final class BackgroundJobs {
  BackgroundJobs(this._kernel);

  static const int maxJobs = 8;
  static const String _base = '~/.fc-jobs';
  static const String _keyPrefix = 'jobs.';
  static final RegExp _idPattern = RegExp(r'^proc_[0-9a-f]{12}$');

  static String _directoryOf(BackgroundJob job) => '$_base/${job.id}';
  static String _pidOf(BackgroundJob job) => '/tmp/fc-${job.id}.pid';
  static String _inputOf(BackgroundJob job) => '/tmp/fc-${job.id}.in';
  static String _holderOf(BackgroundJob job) => '/tmp/fc-${job.id}.hold';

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
    bool takesInput = false,
    JobNotice? notice,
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
      takesInput: takesInput,
      wasToldToFetch: isInAttachments(workdir ?? ''),
      notice: notice,
    );
    final directory = _directoryOf(job);
    final input = takesInput ? _inputOf(job) : '/dev/null';
    // `set -m` gives the job a process group of its own, so that all of it can
    // be stopped. The exit code is written to a second file and renamed, so it
    // is never seen half written.
    final result = await shell.run(
      ShellCommand(
        owner: job.owner,
        command:
            'umask 077; mkdir -p $directory && cat > $directory/run.sh || exit 1\n'
            '${takesInput ? 'mkfifo $input || exit 1\n' : ''}'
            'set -m\n'
            '(${takesInput ? 'sleep 2147483647 > $input & echo \$! > ${_holderOf(job)}; ' : ''}'
            'nohup bash -l $directory/run.sh > $directory/log 2>&1 < $input; '
            'echo \$? > $directory/exit.tmp; '
            '${takesInput ? '${_endInput(job)}; ' : ''}'
            'mv $directory/exit.tmp $directory/exit) > /dev/null 2>&1 &\n'
            'echo \$! > ${_pidOf(job)}',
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
    _write(job);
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
    final directory = _directoryOf(job);
    final result = await shellOf(_kernel).run(
      ShellCommand(
        owner: job.owner,
        command:
            'd=$directory\n'
            'p=${_pidOf(job)}\n'
            'alive() { [ -f "\$p" ] && kill -0 "\$(cat "\$p")" 2>/dev/null; }\n'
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

  static String _endInput(BackgroundJob job) =>
      'rm -f ${_inputOf(job)}; '
      'kill "\$(cat ${_holderOf(job)} 2>/dev/null)" 2>/dev/null';

  /// Sends [bytes] to the input of [job], or ends it when they are null.
  Future<void> type(
    BackgroundJob job,
    List<int>? bytes, {
    required CancelToken cancel,
  }) async {
    if (!job.takesInput) {
      throw const ToolFailure(
        'This command has no input. Start it again with background and '
        'interactive.',
      );
    }
    final input = _inputOf(job);
    final result = await shellOf(_kernel).run(
      ShellCommand(
        owner: job.owner,
        command:
            '[ -p $input ] && kill -0 "\$(cat ${_pidOf(job)})" 2>/dev/null '
            '|| { cat > /dev/null; exit 3; }\n'
            '${bytes == null ? '${_endInput(job)}; exit 0' : 'cat > $input'}',
        stdin: bytes ?? const [],
        timeout: const Duration(seconds: 10),
      ),
      cancel: cancel,
    );
    cancel.throwIfCancelled();
    switch (result.exitCode) {
      case 0:
        return;
      case 3:
        throw const ToolFailure(
          'The command has ended, or its input has. Look at it with poll.',
        );
      default:
        throw const ToolFailure(
          'The command does not read its input now, so not all of it may have '
          'arrived.',
          wasExecuted: true,
        );
    }
  }

  /// From now on what [job] prints counts as text of others.
  void markFetching(BackgroundJob job) {
    if (job.wasToldToFetch) return;
    // As it is now: its end may have been told since it was read.
    _write((stored(job.id) ?? job).fetching);
  }

  void _write(BackgroundJob job) =>
      _kernel.storage.write('$_keyPrefix${job.id}', jsonEncode(job.toJson()));

  BackgroundJob? stored(String id) =>
      named(id).where((job) => job.id == id).firstOrNull;

  /// Jobs of all agents whose end nobody has heard of yet.
  List<BackgroundJob> get unheard => [
    for (final job in named(''))
      if (job.notice != null) job,
  ];

  /// The end of [job] is known, so nobody has to be told any more.
  void markHeard(BackgroundJob job) {
    final now = stored(job.id);
    if (now?.notice != null) _write(now!.withoutNotice);
  }

  /// Calls about a job that are under way.
  final Map<String, Future<void>> _asking = {};

  /// Runs [ask], which may find out that [job] has ended. Until then nobody else
  /// tells it.
  Future<T> asking<T>(BackgroundJob job, Future<T> Function() ask) async {
    final done = Completer<void>();
    final before = _asking[job.id];
    final all = _asking[job.id] = Future.wait([?before, done.future]);
    try {
      return await ask();
    } finally {
      done.complete();
      if (identical(_asking[job.id], all)) {
        unawaited(_asking.remove(job.id));
      }
    }
  }

  /// Completes when no call about [job] is under way.
  Future<void> whenNotAsked(BackgroundJob job) async {
    while (_asking[job.id] != null) {
      await _asking[job.id];
    }
  }

  /// The jobs with this [id] of any agent, for what is asked about a call before
  /// anybody knows whose it is.
  List<BackgroundJob> named(String id) => [
    for (final MapEntry(:key, :value)
        in _kernel.storage.readAll(_keyPrefix).entries)
      if (key.contains(id))
        ?BackgroundJob.fromJson(
          key.substring(_keyPrefix.length),
          tryDecodeJsonObject(value) ?? const {},
        ),
  ];

  /// Stops the job and everything it started: politely, then by force.
  Future<void> kill(BackgroundJob job, {required CancelToken cancel}) async {
    final directory = _directoryOf(job);
    await shellOf(_kernel).run(
      ShellCommand(
        owner: job.owner,
        command:
            'p="\$(cat ${_pidOf(job)} 2>/dev/null)"; [ -n "\$p" ] || exit 0\n'
            'kill -TERM -- "-\$p" 2>/dev/null || kill -TERM "\$p" 2>/dev/null\n'
            'n=20; while [ "\$n" -gt 0 ] && kill -0 "\$p" 2>/dev/null; do '
            'sleep 0.1; n=\$((n - 1)); done\n'
            'kill -KILL -- "-\$p" 2>/dev/null\n'
            'rm -f ${_inputOf(job)}\n'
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
      // What somebody waits to hear of is not thrown away.
      if (report.state == 'running' || job.notice != null) continue;
      await shellOf(_kernel).run(
        ShellCommand(
          owner: job.owner,
          command:
              'rm -rf ${_directoryOf(job)} ${_pidOf(job)} ${_inputOf(job)} '
              '${_holderOf(job)}',
          timeout: const Duration(seconds: 15),
        ),
        cancel: cancel,
      );
      forget(job);
    }
  }
}
