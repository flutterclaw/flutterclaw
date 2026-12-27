import 'dart:async';

/// Runs scripts in the Linux environment of this phone.
abstract interface class DeviceShell {
  /// Starts [script] with bash, separately from everything else that runs.
  ///
  /// Give it only variables it needs, never the ones of the app: `HOME`,
  /// `USER`, `PATH`, `TERM`, `LANG=C.UTF-8`, `TMPDIR`. Scripts can be larger
  /// than an argument may be.
  ///
  /// Throws an [Exception] if nothing was started.
  Future<ShellProcess> start(ShellScript script);

  /// Ends what scripts have left running in the background, of one agent or
  /// with [profile] null of all.
  Future<void> stopBackground({String? profile});
}

/// A script an agent wants to run.
final class ShellScript {
  const ShellScript({
    required this.command,
    this.isLogin = false,
    this.stdin,
    this.profile,
  });

  final String command;

  /// Read the profile files first, like `bash -l`.
  final bool isLogin;

  /// Passed as UTF-8, then the input ends. Null means an empty input.
  final String? stdin;

  /// The agent it belongs to.
  final String? profile;
}

abstract interface class ShellProcess {
  /// Standard output and errors together, in the order they were written and
  /// byte for byte.
  Stream<List<int>> get output;

  /// When the script itself ends, not when its background jobs do. 1 if
  /// something else killed it.
  Future<int> get exitCode;

  /// Kills the script and everything it has started, at once.
  void kill();
}
