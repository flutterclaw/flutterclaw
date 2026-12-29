import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'host.dart';

/// A system that can be downloaded, so that a [SetUpShell] can run commands.
@immutable
final class ShellSetup {
  const ShellSetup({
    required this.downloadBytes,
    required this.installedBytes,
    this.isRunning = false,
  });

  final int downloadBytes;

  /// About what it takes on the phone afterwards.
  final int installedBytes;

  /// Whether somebody has started it already.
  final bool isRunning;

  @override
  bool operator ==(Object other) =>
      other is ShellSetup &&
      other.downloadBytes == downloadBytes &&
      other.installedBytes == installedBytes &&
      other.isRunning == isRunning;

  @override
  int get hashCode => Object.hash(downloadBytes, installedBytes, isRunning);
}

/// A shell whose system may still have to be set up.
abstract interface class SetUpShell implements ShellExecutor {
  /// Null when commands can run, and when this phone cannot have a system.
  ShellSetup? get setup;

  /// Downloads and installs the system, or waits for that when it goes on
  /// already. [onProgress] hears how much is done, from 0 to 1. [cancel] ends
  /// what this call has started. Throws a [ShellSetupFailure].
  Future<void> setUp({
    required CancelToken cancel,
    void Function(double done)? onProgress,
  });
}

enum ShellSetupProblem {
  offline,
  noSpace,

  /// This phone cannot have a system.
  unsupported,

  /// Somebody else has stopped it.
  stopped,

  /// It took longer than anybody waits.
  tooSlow,
  broken,
}

/// A plain value, because it has to travel to the isolate of the agent.
@immutable
final class ShellSetupFailure implements Exception {
  const ShellSetupFailure(this.problem, [this.detail]);

  final ShellSetupProblem problem;

  /// What the phone says about it, in English.
  final String? detail;

  @override
  String toString() =>
      'ShellSetupFailure.${problem.name}${detail == null ? '' : ': $detail'}';
}
