import 'package:fc_core/fc_core.dart';

import '../api/mcp_server.dart';
import '../kernel/refuse.dart';
import 'mcp_program_kind.dart';
import 'mcp_settings.dart';

/// Refuses a [name] that cannot be part of the names of tools.
void checkServerName(String name) {
  if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(name)) {
    throw invalid(
      'name',
      'The name may only contain lowercase letters, digits, - and _.',
    );
  }
}

/// Refuses a [program] that Linux could not run as the owner has seen it.
void checkProgram(McpProgram program, Map<String, String> values) {
  final command = program.command;
  if (command.trim().isEmpty || command.length > 1000) {
    throw invalid('command', 'The command is missing.');
  }
  if (McpProgramKind.of(program).isContainer) {
    throw invalid('command', 'Containers cannot run on a phone.');
  }
  final length = program.arguments.fold(0, (sum, item) => sum + item.length);
  if (program.arguments.length > 500 || length > 60000) {
    throw invalid('args', 'The command is too long.');
  }
  for (final text in [command, ...program.arguments, ...values.values]) {
    if (text.contains('\u0000')) {
      throw invalid('command', 'The command contains an invalid character.');
    }
  }
  for (final item in [command, ...program.arguments]) {
    if (redactSecrets(item) != item) {
      throw invalid(
        'args',
        'There is a secret in the command. Put it into a variable.',
      );
    }
  }
  if (program.variables.length > 100) {
    throw invalid('env', 'There are too many variables.');
  }
  for (final name in {...program.variables, ...values.keys}) {
    if (!isVariableName(name)) {
      throw invalid('env', 'The variable "${_short(name)}" cannot be used.');
    }
  }
}

String _short(String name) => name.length > 60 ? name.substring(0, 60) : name;
