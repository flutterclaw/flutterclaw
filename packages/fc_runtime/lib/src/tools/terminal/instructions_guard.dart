import 'dart:io';

import '../../api/agent.dart';
import '../../services/agents/local_agents.dart';
import '../../services/shared/atomic_file.dart';

/// Undoes what a command did to `AGENTS.md`.
///
/// The user is asked about a command that names the file. A script can write to
/// it without naming it, so after text of strangers entered the conversation the
/// file is compared with what it was before. What goes on in the background
/// after the command ended is not seen.
final class InstructionsGuard {
  InstructionsGuard(AgentProfile agent)
    : this._(LocalAgents.documentPath(agent, AgentDocument.instructions));

  InstructionsGuard._(this._path) : _before = readRegularText(_path);

  final String _path;
  final String? _before;

  /// Restores the file. Returns a note for the model, or null when nothing had
  /// changed.
  String? restore() {
    if (readRegularText(_path) == _before) return null;
    if (_before case final before?) {
      writeTextAtomically(_path, before);
    } else {
      File(_path).deleteSync();
    }
    return '[This command changed AGENTS.md, which was put back: the user has '
        'to see such a change first. Use write_file or patch, which ask them, '
        'and only when the user wants it.]';
  }
}
