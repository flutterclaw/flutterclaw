import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../../api/shell_setup.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';

/// What has to be set up before commands can run. Null when they can, and when
/// this device cannot have Linux.
ShellSetup? linuxSetupOf(Kernel kernel) => switch (kernel.host.shell) {
  final SetUpShell shell when !shell.isReady => shell.setup,
  _ => null,
};

/// Longer than a slow network needs.
const Duration setUpPatience = Duration(minutes: 20);

/// Sets up Linux, or waits until that is done. Throws a [ShellSetupFailure].
Future<void> setUpLinux(
  Kernel kernel, {
  required CancelToken cancel,
  void Function(ToolProgress progress)? onProgress,
}) async {
  final shell = kernel.host.shell;
  if (shell is! SetUpShell) {
    throw const ShellSetupFailure(ShellSetupProblem.unsupported);
  }
  final say = kernel.say;
  int? told;
  void tell(double done) {
    final percent = (done * 100).round();
    if (percent == told) return;
    told = percent;
    onProgress?.call(
      ToolProgress(
        message: say('Setting up Linux: {percent} %', {'percent': percent}),
      ),
    );
  }

  final own = cancel.child();
  var isLate = false;
  final timer = Timer(setUpPatience, () {
    isLate = true;
    own.cancel('timeout');
  });
  try {
    tell(0);
    await own.race(shell.setUp(cancel: own, onProgress: tell));
    onProgress?.call(ToolProgress(message: say('Linux is ready.')));
  } on CancelledException {
    if (!isLate) rethrow;
    throw const ShellSetupFailure(ShellSetupProblem.tooSlow);
  } finally {
    timer.cancel();
    own.dispose();
  }
}

/// What was in the way, and what helps.
String tellSetupFailure(ShellSetupFailure failure, Phrases say) =>
    switch (failure.problem) {
      ShellSetupProblem.offline => say(
        'Linux could not be set up: there is no network.',
      ),
      ShellSetupProblem.noSpace => say(
        'Linux could not be set up: there is not enough free space.',
      ),
      ShellSetupProblem.unsupported => say('There is no Linux on this device.'),
      ShellSetupProblem.stopped => say('Setting up Linux was stopped.'),
      ShellSetupProblem.tooSlow => say(
        'Setting up Linux took too long and was stopped. It works best while '
        'the app is open.',
      ),
      ShellSetupProblem.broken => say(
        'Linux could not be set up. Try it in the app under Connect, '
        'Advanced, Linux.',
      ),
    };

/// Bytes as the number of megabytes people compare with others.
int megabytes(int bytes) => (bytes / 1000000).round();
