import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../tool_traits.dart';
import 'command_finding.dart';
import 'command_guard.dart';
import 'glob.dart';

/// What holds for the command in a call in every mode and for everybody: why it
/// may not run at all, or what is dangerous about it.
({String? refusal, List<CommandFinding> findings, Set<String> devices})
commandFloor(Kernel kernel, Tool tool, JsonMap arguments) {
  const nothing = (
    refusal: null,
    findings: <CommandFinding>[],
    devices: <String>{},
  );
  if (tool is! RunsShellCommands) return nothing;
  final runner = tool as RunsShellCommands;
  final command = runner.commandOf(arguments);
  if (command == null) return nothing;
  final verdict = judgeCommand(
    command,
    directory: runner.directoryOf(arguments),
  );
  final refusal = _refusalOf(kernel, command, verdict);
  if (refusal != null) {
    return (refusal: refusal, findings: const [], devices: const {});
  }
  return switch (verdict) {
    CommandRisky(:final findings, :final devices) => (
      refusal: null,
      findings: findings,
      devices: devices,
    ),
    CommandFine() || CommandForbidden() => nothing,
  };
}

/// Why [command] never runs, in any mode and for anybody. Null when it may.
String? commandRefusal(Kernel kernel, String command) => _refusalOf(
  kernel,
  command,
  judgeCommand(command, directory: ShellExecutor.workspacePath),
);

String? _refusalOf(Kernel kernel, String command, CommandVerdict verdict) {
  if (_isDenied(kernel.config.value('approvals.deny'), command)) {
    return 'The user does not allow this command.';
  }
  return verdict is CommandForbidden
      ? 'This command was blocked: ${verdict.reason}.'
      : null;
}

bool _isDenied(Object? setting, String command) {
  if (setting == null) return false;
  // A setting that is not a list was meant to deny something.
  if (setting is! List<Object?>) return true;
  final patterns = [for (final item in setting) Glob('$item'.trim())];
  if (patterns.isEmpty) return false;
  final texts = {command.trim(), ...simpleCommandsOf(command)};
  return patterns.any((pattern) => texts.any(pattern.matches));
}
