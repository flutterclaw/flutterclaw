import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../services/memory/memory_text.dart';
import '../services/memory/older_notes.dart';
import '../services/shared/atomic_file.dart';
import 'agent_documents.dart';
import 'legacy_files.dart';
import 'memory_limit.dart';
import 'migration_journal.dart';
import 'migration_report.dart';

/// Turns the memory documents of version 1, which were free text, into the
/// entries of version 2.
final class MemoryImport {
  MemoryImport(this._files, this._journal, this._now);

  final LegacyFiles _files;
  final MigrationJournal _journal;
  final DateTime _now;

  int _entries = 0;
  final Map<MemoryLimit, int> _longest = {};

  /// How many entries were brought over, wherever they are now.
  int get count => _entries;

  /// The settings of the memory with which every agent keeps what it knew. Empty
  /// when the usual ones are enough.
  JsonMap get limits => {
    for (final MapEntry(key: document, value: size) in _longest.entries)
      document.setting: ?document.limitFor(size),
  };

  /// Brings the memory in [workspace] to the agent [agentId] in [agentHome].
  void run(
    String workspace, {
    required String agentId,
    required String agentHome,
  }) {
    for (final document in MemoryLimit.values) {
      _document(
        document,
        switch (document) {
          MemoryLimit.memory => [
            '$workspace/memory/MEMORY.md',
            // Written there by agents that took the name for a path.
            '$workspace/MEMORY.md',
          ],
          MemoryLimit.user => ['$workspace/USER.md'],
        },
        agentId: agentId,
        agentHome: agentHome,
      );
    }
  }

  void _document(
    MemoryLimit document,
    List<String> sources, {
    required String agentId,
    required String agentHome,
  }) {
    final entries = <String>{
      for (final source in sources)
        if (_files.readText(source) case final text?)
          if (!isUntouchedTemplate(text))
            ...memoryEntriesOf(withoutPlaceholder(text)),
    }.toList();
    if (entries.isEmpty) return;
    _entries += entries.length;
    // The order says what matters: once one does not fit, a later one does not
    // get its place.
    final fitting = fittingEntries(entries, MemoryLimit.most);
    final kept = entries.sublist(0, fitting);
    if (kept.isNotEmpty) {
      writeTextAtomically(
        p.join(agentHome, 'memories', document.fileName),
        joinEntries(kept),
      );
      _longest[document] = max(_longest[document] ?? 0, memorySize(kept));
    }
    final over = entries.sublist(fitting);
    if (over.isEmpty) return;
    final day = _now.toLocal().toIso8601String().substring(0, 10);
    final file = 'imported-$day.md';
    final path = p.join(agentHome, 'workspace', OlderNotes.folder, file);
    final before = readRegularText(path);
    writeTextAtomically(
      path,
      [?before?.trimRight(), '# ${document.fileName}', ...over].join('\n\n'),
    );
    _journal.note(MigrationNoticeKind.memoryOverLimit, {
      'agent': agentId,
      'document': document.name,
      'count': over.length,
      'file': file,
    });
  }
}

final RegExp _heading = RegExp(r'^#{1,6}\s+(.*?)\s*#*$');
final RegExp _bullet = RegExp(r'^(?:[-*+]|\d{1,3}[.)])\s+(.*)$');

/// The separate facts in [text]: every item of a list and every paragraph, with
/// the heading it stands under. Nothing is left out but the title.
List<String> memoryEntriesOf(String text) {
  final entries = <String>[];
  final headings = <String>[];
  final open = <String>[];
  var hasUsedHeading = true;

  void close() {
    final body = open.join('\n').trim();
    open.clear();
    if (body.isEmpty) return;
    hasUsedHeading = true;
    entries.add(headings.isEmpty ? body : '${headings.last}: $body');
  }

  void leaveHeading() {
    close();
    // A heading with nothing below it is a note as well.
    if (!hasUsedHeading && headings.isNotEmpty) entries.add(headings.last);
  }

  var isFirst = true;
  var inCode = false;
  for (final line in normalizeLines(text).split('\n')) {
    if (line.trim() == '§') {
      close();
      continue;
    }
    if (line.trimLeft().startsWith('```')) inCode = !inCode;
    if (inCode) {
      open.add(line);
      continue;
    }
    if (line.trim().isEmpty) {
      close();
    } else if (_heading.firstMatch(line) case final match?) {
      leaveHeading();
      headings.clear();
      // The title says only what the file is.
      if (!isFirst && match[1]!.isNotEmpty) headings.add(match[1]!);
      hasUsedHeading = headings.isEmpty;
    } else if (_bullet.firstMatch(line) case final match?) {
      close();
      open.add(match[1]!);
    } else {
      open.add(line.trimRight());
    }
    if (line.trim().isNotEmpty) isFirst = false;
  }
  leaveHeading();
  return entries;
}
