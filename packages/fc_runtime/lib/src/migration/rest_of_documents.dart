import 'package:path/path.dart' as p;

import '../services/memory/memory_text.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/old_texts.dart';
import '../services/shared/threat_scan.dart';
import 'agent_documents.dart';
import 'agent_import.dart';
import 'lived_home.dart';
import 'memory_import.dart';
import 'memory_limit.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The documents of the agents, where 2.0.0 took something of version 1 for the
/// words of the user, or its prompt left out what looks like an order.
///
/// Whatever somebody has written since stays. What is missing in the memory comes
/// back without this, see `RestOfMemory`.
final class RestOfDocuments {
  RestOfDocuments(this._trial, this._home, this._plan);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  void run() {
    final old = OldTexts(_trial.home.meta);
    if (_home.meta.read(OldTexts.key) case final known?) {
      _trial.home.meta.write(OldTexts.key, known);
    }
    for (final agent in _trial.agents) {
      if (_home.settingsOf(agent) == null) continue;
      final workspace = agent.legacy.workspace;
      final home = p.join('agents', agent.id);
      _change(p.join(home, 'SOUL.md'), withoutPlaceholder);
      _change(
        p.join(home, 'workspace', 'AGENTS.md'),
        (text) => _withoutTemplates(text, workspace),
      );
      for (final document in MemoryLimit.values) {
        _change(p.join(home, 'memories', document.fileName), _cleanMemory);
        old.add(facts: factsOf(_trial.files, workspace, document));
      }
      old.add(guides: [?AgentImport.guideIn(_trial.files, workspace)]);
    }
    _plan.takeMeta(_trial, OldTexts.key);
  }

  void _change(String file, String Function(String text) change) {
    final was = readRegularText(p.join(_home.path, file));
    if (was == null) return;
    final now = change(was);
    if (now != was) _plan.changeText(file, was: was, now: now);
  }

  /// Without the guides that the first releases of version 1 wrote into every
  /// workspace. They are left as soon as somebody has changed a word of them.
  String _withoutTemplates(String text, String workspace) {
    var now = text;
    for (final (name, sectionOf) in [
      ('AGENTS.md', (String text) => text.trim()),
      ('TOOLS.md', toolsSection),
    ]) {
      final old = _trial.files.readText('$workspace/$name');
      if (old == null || !isTemplateUnknownIn200(old)) continue;
      now = now.replaceFirst(
        RegExp('${RegExp.escape(sectionOf(old))}\\s*'),
        '',
      );
    }
    if (now == text) return text;
    return now.trim().isEmpty ? '' : '${now.trim()}\n';
  }

  /// Nobody else could write such characters into the memory: 2.0.0 refused them.
  static String _cleanMemory(String text) => joinEntries(
    parseEntries(
      joinEntries([
        for (final entry in parseEntries(text))
          stripInvisible(withoutPlaceholder(entry)),
      ]),
    ),
  );
}
