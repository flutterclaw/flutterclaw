import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../kernel/ports.dart';
import 'compaction_plan.dart' show cutBefore;

final Logger _log = Logger('fc.engine.tools');

/// One line of at most 80 characters about a call, for people.
String callLine(ToolMatch match, Phrases say) {
  String action;
  try {
    action = match.tool.describe(match.arguments, say).action;
  } on Object catch (error, stack) {
    _log.warning('${match.tool.name} cannot describe a call', error, stack);
    action = match.tool.name;
  }
  final line = redactSecrets(action).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.isEmpty) return match.tool.name;
  return line.length <= 80 ? line : '${cutBefore(line, 79)}…';
}
