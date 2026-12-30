import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../services/memory/memory_text.dart';
import '../services/memory/older_notes.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/threat_scan.dart';
import 'agent_documents.dart';
import 'imported_facts.dart';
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

  final Map<MemoryLimit, int> _longest = {};

  /// How many facts were brought over, wherever they are now.
  int get count => _count;
  int _count = 0;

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
        factsOf(_files, workspace, document),
        agentId: agentId,
        agentHome: agentHome,
      );
    }
  }

  void _document(
    MemoryLimit document,
    List<String> entries, {
    required String agentId,
    required String agentHome,
  }) {
    if (entries.isEmpty) return;
    _count += entries.length;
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
    final file = importedFileOf(_now);
    final path = p.join(agentHome, 'workspace', OlderNotes.folder, file);
    final before = readRegularText(path);
    writeTextAtomically(
      path,
      [
        ?before?.trimRight(),
        textOfFacts({document: over}),
      ].join('\n\n'),
    );
    _journal.note(MigrationNoticeKind.memoryOverLimit, {
      'agent': agentId,
      'document': document.name,
      'count': over.length,
      'file': file,
    });
  }
}

/// What version 1 had written about [document] in [workspace], fact by fact.
List<String> factsOf(
  LegacyFiles files,
  String workspace,
  MemoryLimit document,
) => <String>{
  for (final source in switch (document) {
    MemoryLimit.memory => [
      '$workspace/memory/MEMORY.md',
      // Written there by agents that took the name for a path.
      '$workspace/MEMORY.md',
    ],
    MemoryLimit.user => ['$workspace/USER.md'],
  })
    if (files.readText(source) case final text? when !isUntouchedTemplate(text))
      ...memoryEntriesOf(stripInvisible(withoutPlaceholder(text))),
}.toList();

/// The [text] of a memory of 2.0.0 without what it had taken over with the facts of
/// version 1: a line that nobody had written, and characters that nobody sees. Later
/// ones cannot be there, because it refused them.
String cleanMemory(String text) {
  final entries = parseEntries(text);
  final clean = parseEntries(
    joinEntries([
      for (final entry in entries) stripInvisible(withoutPlaceholder(entry)),
    ]),
  );
  return joinEntries(clean) == joinEntries(entries) ? text : joinEntries(clean);
}

/// What the agent in the directory [home] knows, as it is after [cleanMemory].
List<String> cleanFactsIn(String home) => [
  for (final document in MemoryLimit.values)
    if (readRegularText(p.join(home, 'memories', document.fileName))
        case final text?)
      ...parseEntries(cleanMemory(text)),
];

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
