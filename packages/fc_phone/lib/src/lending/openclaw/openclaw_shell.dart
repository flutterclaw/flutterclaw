import 'dart:convert';

import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../shell/borrowed_shell.dart';
import 'openclaw_desk.dart';

/// `system.run`, what comes before it, and `system.which`, in the sandbox.
final class OpenClawShell {
  const OpenClawShell(this._desk, this._shell, this._wasAllowed);

  static const Duration _usual = Duration(minutes: 2);
  static const Duration _longest = Duration(hours: 1);
  static const int _maxCommand = 128 * 1024;
  static const int _maxOutput = 200000;
  static final RegExp _program = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._+-]{0,99}$');
  static final RegExp _variable = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,99}$');

  final OpenClawDesk _desk;
  final BorrowedShell _shell;
  final bool Function(RunRequest run) _wasAllowed;

  void offer(Offer offer) {
    offer(NodeOperations.systemRunPrepare, LentAction.runCommand, _prepare);
    offer(NodeOperations.systemRun, LentAction.runCommand, _run);
    offer(NodeOperations.systemWhich, LentAction.runCommand, _which);
  }

  /// Nothing runs and nothing is told but what came in, so nobody is asked: the
  /// card comes with the command itself.
  Future<PreparedRun> _prepare(RunRequest request, NodeInvocation _) async {
    _scriptOf(request);
    if (!_shell.isReady) {
      throw NodeCommandException(
        NodeArea.shell.unavailable,
        BorrowedShell.isMissing,
      );
    }
    return PreparedRun(request);
  }

  /// Throws if the phone would not run it, whatever the user says.
  static String _scriptOf(RunRequest request) {
    final RunRequest(:argv, :environment, :cwd) = request;
    final command = _commandOf(argv);
    final size =
        command.length +
        (cwd?.length ?? 0) +
        environment.entries.fold(
          0,
          (sum, e) => sum + e.key.length + e.value.length,
        );
    if (size > _maxCommand ||
        [
          ...argv,
          ?cwd,
          ...environment.values,
        ].any((text) => text.contains('\x00')) ||
        !environment.keys.every(_variable.hasMatch)) {
      throw const NodeCommandException.invalid(
        'the command, its folder or its environment cannot be used',
      );
    }
    return command;
  }

  Future<RunResult> _run(RunRequest request, NodeInvocation invocation) {
    final RunRequest(:environment, :cwd) = request;
    final command = _scriptOf(request);
    final wanted = request.timeout ?? _usual;
    final timeout = wanted > _longest ? _longest : wanted;
    return _desk.pass(
      NodeArea.shell,
      invocation,
      LentAction.runCommand,
      (_, cancel) async {
        final result = await _shell.run(
          _desk.borrower,
          script: command,
          cancel: cancel,
          timeout: timeout,
          environment: environment,
          workingDirectory: cwd,
          maxOutputBytes: _maxOutput,
        );
        final timedOut = result.exitCode == 124;
        final text = utf8.decode(result.output, allowMalformed: true);
        return RunResult(
          stdout: result.wasTruncated ? '... (truncated)\n$text' : text,
          // The sandbox gives both in the order they were written.
          stderr: '',
          exitCode: timedOut ? null : result.exitCode,
          timedOut: timedOut,
        );
      },
      // Everything that decides what will happen, the command last because
      // its end is the first thing that is cut.
      detail: [
        if (cwd != null) 'cd ${_quoted(cwd)}',
        for (final MapEntry(:key, :value) in environment.entries)
          '$key=${_quoted(value)}',
        request.shellLine ?? command,
      ].join('\n'),
      isAllowed: _wasAllowed(request),
    );
  }

  Future<Map<String, String>> _which(
    WhichQuery query,
    NodeInvocation invocation,
  ) {
    final names = query.names.toSet();
    if (names.length > 100 || !names.every(_program.hasMatch)) {
      throw const NodeCommandException.invalid(
        'bins must be at most 100 names of programs',
      );
    }
    final script =
        'for name in ${names.join(' ')}; do '
        r'type -P -- "$name" | { read -r path && '
        r'''printf '%s\t%s\n' "$name" "$path"; }; done; true''';
    return _desk.pass(NodeArea.shell, invocation, LentAction.runCommand, (
      _,
      cancel,
    ) async {
      final result = await _shell.run(
        _desk.borrower,
        script: script,
        cancel: cancel,
        timeout: const Duration(seconds: 30),
      );
      return {
        for (final line in const LineSplitter().convert(
          utf8.decode(result.output, allowMalformed: true),
        ))
          if (line.split('\t') case [final name, final path]
              when names.contains(name) && path.startsWith('/'))
            name: path,
      };
    }, detail: 'which ${names.join(' ')}');
  }

  /// Words that mean something else to the shell where a program is expected.
  static const Set<String> _reserved = {
    'if', 'then', 'else', 'elif', 'fi', 'for', 'while', 'until', 'do', //
    'done', 'case', 'esac', 'select', 'function', 'time', 'coproc', 'in',
  };

  /// [argv] as a command that starts exactly the program it names.
  static String _commandOf(List<String> argv) => [
    for (final (index, word) in argv.indexed)
      index == 0 && (word.contains('=') || _reserved.contains(word))
          ? _inQuotes(word)
          : _quoted(word),
  ].join(' ');

  /// [text] as one word of a command. Plain words stay readable for the user.
  static String _quoted(String text) =>
      RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(text)
      ? text
      : _inQuotes(text);

  static String _inQuotes(String text) => "'${text.replaceAll("'", r"'\''")}'";
}
