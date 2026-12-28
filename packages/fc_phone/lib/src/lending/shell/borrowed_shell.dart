import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show ShellCommand, ShellExecutor, ShellOwner, ShellResult;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../consent/borrower.dart';
import '../../phone/phone_error.dart';
import 'lendable_shell.dart';

/// Runs commands of agents on other machines in the sandbox. Each machine is an
/// owner there, and each of its agents has a directory and processes of its own.
final class BorrowedShell {
  BorrowedShell(this._shell, {required this._isAllowed});

  static final Logger _log = Logger('fc.phone.lending.shell');

  /// In the environment of everything a command starts, so that it can be
  /// found again after the command has ended.
  static const String mark = 'FLUTTERCLAW_LOAN';
  static const String home = ShellExecutor.workspacePath;
  static const String temporary = '$home/.tmp';

  /// What an agent is told while [isReady] is false.
  static const String isMissing =
      'The Linux sandbox of the phone is not installed. The user can install it '
      'in FlutterClaw.';

  final LendableShell _shell;

  /// Asks the rules, without a question to the user.
  final bool Function(Borrower borrower) _isAllowed;
  final Map<Borrower, Set<CancelToken>> _running = {};

  /// Agents that may have left something running in the background.
  final Set<Borrower> _used = {};

  bool get isReady => _shell.executor.isReady;

  /// Throws [PhoneUnavailable] if nothing was started.
  Future<ShellResult> run(
    Borrower borrower, {
    required String script,
    required CancelToken cancel,
    required Duration timeout,
    Map<String, String> environment = const {},
    String? workingDirectory,
    List<int>? stdin,
    bool isLogin = false,
    int maxOutputBytes = 1 << 20,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final token = cancel.child();
    final running = _running.putIfAbsent(borrower, () => {})..add(token);
    _used.add(borrower);
    try {
      final workspace = await _directoryOf(borrower);
      token.throwIfCancelled();
      // The user can have changed it since the action was allowed.
      if (!_isAllowed(borrower)) {
        throw const PhoneUnavailable(
          Obstacle.notAllowed,
          'The user does not share a shell with you.',
        );
      }
      if (!isReady) {
        throw const PhoneUnavailable(Obstacle.unsupported, isMissing);
      }
      return await _shell.executor.run(
        ShellCommand(
          owner: ShellOwner.machine(borrower.machineId),
          command: script,
          workspace: workspace,
          workingDirectory: workingDirectory,
          environment: {
            ...environment,
            'HOME': home,
            'TMPDIR': temporary,
            'LANG': 'C.UTF-8',
            mark: _markOf(borrower),
          },
          stdin: stdin,
          timeout: timeout,
          isLoginShell: isLogin,
          maxOutputBytes: maxOutputBytes,
        ),
        cancel: token,
        onOutput: onOutput,
      );
    } finally {
      running.remove(token);
      token.dispose();
    }
  }

  /// Ends everything that runs for the borrowers [test] selects, also what
  /// their commands have left in the background.
  Future<void> stop(bool Function(Borrower borrower) test) async {
    for (final MapEntry(key: borrower, value: tokens)
        in _running.entries.toList()) {
      if (!test(borrower)) continue;
      for (final token in tokens.toList()) {
        token.cancel('Taken back');
      }
    }
    if (!isReady) return;
    final targets = <String, List<Borrower>>{};
    for (final borrower in _used.where(test)) {
      targets.putIfAbsent(borrower.machineId, () => []).add(borrower);
    }
    await [
      for (final MapEntry(key: machineId, value: borrowers) in targets.entries)
        _endBackground(machineId, borrowers),
    ].wait;
  }

  Future<void> _endBackground(String machineId, List<Borrower> targets) async {
    _used.removeAll(targets);
    try {
      final result = await _shell.executor.run(
        ShellCommand(
          owner: ShellOwner.machine(machineId),
          command: _stopScript([for (final target in targets) _markOf(target)]),
          timeout: const Duration(seconds: 20),
        ),
        cancel: CancelToken.never,
      );
      if (result.exitCode == 0) return;
      _log.severe('Ending background commands gave ${result.exitCode}');
    } on Exception catch (error, stack) {
      _log.severe('Background commands may run', error.runtimeType, stack);
    }
    _used.addAll(targets);
  }

  /// Deletes everything that the agents of [machineId] have in the sandbox. Throws
  /// when something stays; it can be called again then.
  Future<void> forget(String machineId) async {
    await stop((borrower) => borrower.machineId == machineId);
    await _shell.forget(ShellOwner.machine(machineId));
    final directory = Directory(p.join(_shell.directory, _hash(machineId)));
    if (directory.existsSync()) await directory.delete(recursive: true);
  }

  Future<String> _directoryOf(Borrower borrower) async {
    final directory = p.join(
      _shell.directory,
      _hash(borrower.machineId),
      _hash(borrower.agentId ?? ''),
    );
    try {
      // The commands of the agent can put a link there, so only the directory
      // itself is made with its parents.
      await Directory(directory).create(recursive: true);
      final inside = p.join(directory, p.basename(temporary));
      if (FileSystemEntity.typeSync(inside, followLinks: false) ==
          FileSystemEntityType.notFound) {
        await Directory(inside).create();
      }
    } on FileSystemException {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'The phone cannot store anything right now.',
      );
    }
    return directory;
  }

  static String _markOf(Borrower borrower) =>
      '${_hash(borrower.machineId)}.${_hash(borrower.agentId ?? '')}';

  static String _hash(String name) =>
      sha256.convert(utf8.encode(name)).toString().substring(0, 24);

  /// Kills whatever has one of [marks] in its environment, until nothing is
  /// left: a process can start another one while this looks around.
  static String _stopScript(List<String> marks) =>
      '''
marks=" ${marks.join(' ')} "
for round in 1 2 3 4 5 6 7 8 9 10; do
  found=
  for entry in /proc/[0-9]*/environ; do
    while IFS= read -r -d '' line; do
      case "\$line" in
        $mark=*)
          case "\$marks" in
            *" \${line#$mark=} "*)
              pid="\${entry#/proc/}"
              kill -KILL "\${pid%/environ}" 2>/dev/null && found=1
              ;;
          esac
          break
          ;;
      esac
    done 2>/dev/null < "\$entry"
  done 2>/dev/null
  [ -n "\$found" ] || exit 0
  sleep 0.05
done
exit 1
''';
}
