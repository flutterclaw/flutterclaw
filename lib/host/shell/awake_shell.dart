import 'dart:async';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_runtime/fc_runtime.dart'
    show
        ShellCommand,
        ShellExecutor,
        ShellOwner,
        ShellResult,
        WorkKind,
        WorkLease,
        WorkLeases;

import '../host_failure.dart';

/// Keeps the phone awake for the commands of other machines. Those of its own
/// agents run while a turn does, which has a lease already.
final class AwakeShell implements ShellExecutor {
  const AwakeShell(this._shell, this._leases);

  final ShellExecutor _shell;
  final WorkLeases _leases;

  @override
  bool get isReady => _shell.isReady;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final token = CancelToken();
    final unlink = cancel.onCancel(token.cancel);
    try {
      // Without it the command has the time the phone gives anyway.
      final lease = await _leases
          .acquire(WorkKind.toolProcess)
          .then<WorkLease?>((lease) => lease)
          .onError<HostFailure>((_, _) => null);
      unawaited(
        lease?.expired.then(
          (_) => token.cancel('The system stopped the work.'),
        ),
      );
      try {
        return await _shell.run(command, cancel: token, onOutput: onOutput);
      } finally {
        unawaited(lease?.release());
      }
    } finally {
      unlink();
    }
  }

  @override
  Future<void> forget(ShellOwner owner) => _shell.forget(owner);
}
