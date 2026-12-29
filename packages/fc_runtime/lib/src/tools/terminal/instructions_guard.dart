import 'dart:io';

import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../services/agents/local_agents.dart';
import '../../services/cron/heartbeat_routine.dart';
import '../../services/shared/atomic_file.dart';

/// Undoes what a command did to `AGENTS.md` and `HEARTBEAT.md`.
///
/// The user is asked about a command that names one of them. A script can write to
/// it without naming it, so after text of strangers entered the conversation the
/// files are compared with what they were before. What goes on in the background
/// after the command ended is not seen.
final class InstructionsGuard {
  InstructionsGuard(AgentProfile agent)
    : this._([
        LocalAgents.documentPath(agent, AgentDocument.instructions),
        HeartbeatRoutine.pathIn(agent.workspace),
      ]);

  InstructionsGuard._(List<String> paths)
    : _before = {for (final path in paths) path: readRegularText(path)};

  final Map<String, String?> _before;

  /// Restores the files. Returns a note for the model, or null when nothing had
  /// changed.
  String? restore() {
    final changed = <String>[];
    for (final MapEntry(key: path, value: before) in _before.entries) {
      if (readRegularText(path) == before) continue;
      if (before == null) {
        File(path).deleteSync();
      } else {
        writeTextAtomically(path, before);
      }
      changed.add(p.basename(path));
    }
    return changed.isEmpty
        ? null
        : '[This command changed ${changed.join(' and ')}, which was put back: '
              'the user has to see such a change first. Use write_file or patch, '
              'which ask them, and only when the user wants it.]';
  }
}
