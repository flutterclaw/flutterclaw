import 'package:fc_hermes/fc_hermes.dart';

import '../line.dart';
import 'handovers.dart';

/// Lines that start with a slash, as the machine runs them.
abstract final class CommandLine {
  /// The name without the slash, and what follows it.
  static ({String name, String rest}) parse(String line) {
    final text = line.trim();
    final space = text.indexOf(RegExp(r'\s'));
    return (
      name: bareName(space < 0 ? text : text.substring(0, space)),
      rest: space < 0 ? '' : text.substring(space).trim(),
    );
  }

  static String bareName(String name) =>
      name.startsWith('/') ? name.substring(1) : name;

  /// Runs [line] in the session [sessionId].
  static Future<HermesCommandResult> run(
    HermesLine machine,
    String sessionId,
    String line,
  ) async {
    final catalog = machine.gateway.catalog;
    final result = await catalog.runCommand(sessionId, line.trim());
    final target = result.target;
    if (result.type != 'alias' || target == null) return result;
    final (name: _, :rest) = parse(line);
    return catalog.runCommand(
      sessionId,
      ['/${bareName(target)}', if (rest.isNotEmpty) rest].join(' '),
    );
  }
}

extension CommandOutcome on HermesCommandResult {
  /// What the agent has to be told, if that is what the command is for.
  CommandPrompt? get prompt => switch (message) {
    final text? when type == 'send' || type == 'skill' => (
      text: text,
      goal: goalResume,
    ),
    _ => null,
  };
}
