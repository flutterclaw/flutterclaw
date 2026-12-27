import 'dart:async';

import 'package:fc_core/fc_core.dart';

import 'device_shell.dart';
import 'output_tail.dart';

/// Runs one script to its end, its time limit or its cancellation, and
/// answers with the exit codes agents expect.
final class CommandRunner {
  const CommandRunner(this._shell);

  /// How long to wait for the last output after the script has ended. A job in
  /// the background can keep the pipe open for hours.
  static const Duration drainTime = Duration(milliseconds: 250);

  static const int timedOut = 124;
  static const int noDirectory = 126;
  static const int notStarted = 127;
  static const int cancelled = 130;

  final DeviceShell _shell;

  /// Never throws: once a script may have started, an error would tell the
  /// agent that nothing has happened.
  Future<JsonMap> run(
    ShellScript script, {
    required Duration timeout,
    required CancelToken cancel,
    String? directory,
  }) async {
    final ShellProcess process;
    try {
      cancel.throwIfCancelled();
      process = await _shell.start(
        directory == null
            ? script
            : ShellScript(
                command:
                    'cd -- ${quote(directory)} || exit $noDirectory\n'
                    '${script.command}',
                isLogin: script.isLogin,
                stdin: script.stdin,
                profile: script.profile,
              ),
      );
    } on CancelledException {
      return _result('\n[Command cancelled]', cancelled);
    } on Exception catch (error) {
      return _result('The command could not be started: $error', notStarted);
    }

    final tail = OutputTail();
    final closed = Completer<void>();
    final output = process.output.listen(
      tail.add,
      // A broken pipe ends the output. What arrived before still counts.
      onError: (Object _) {
        if (!closed.isCompleted) closed.complete();
      },
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
      cancelOnError: true,
    );
    final ended = Completer<({int code, String note})>();
    void end(int code, [String note = '']) {
      if (!ended.isCompleted) ended.complete((code: code, note: note));
    }

    void stop(int code, String note) {
      if (ended.isCompleted) return;
      end(code, note);
      process.kill();
    }

    final timer = Timer(
      timeout,
      () => stop(timedOut, '\n[Command timed out after ${timeout.inSeconds}s]'),
    );
    final detach = cancel.onCancel(
      (_) => stop(cancelled, '\n[Command cancelled]'),
    );
    if (cancel.isCancelled) stop(cancelled, '\n[Command cancelled]');
    process.exitCode.then(end, onError: (Object _) => end(1)).ignore();
    try {
      final (:code, :note) = await ended.future;
      await closed.future.timeout(drainTime, onTimeout: () {});
      return _result('${tail.text}$note', code, isTruncated: tail.isTruncated);
    } finally {
      timer.cancel();
      detach();
      unawaited(output.cancel());
    }
  }

  static JsonMap _result(
    String output,
    int exitCode, {
    bool isTruncated = false,
  }) => {'output': output, 'exit_code': exitCode, 'truncated': isTruncated};

  /// [text] as one word for a shell.
  static String quote(String text) => "'${text.replaceAll("'", r"'\''")}'";
}
