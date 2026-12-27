import 'package:path/path.dart' as p;

import '../services/memory/memory_text.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/text.dart';
import 'agent_documents.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';

/// Turns the memory documents of version 1, which were free text, into the
/// entries of version 2.
final class MemoryImport {
  MemoryImport(this._files, this._journal, this._now);

  static const int _memoryLimit = 2200;
  static const int _userLimit = 1375;

  final LegacyFiles _files;
  final MigrationJournal _journal;
  final DateTime _now;

  int _entries = 0;

  /// How many entries were brought over, wherever they are now.
  int get count => _entries;

  /// Brings the memory in [workspace] to the agent [agentId] in [agentHome].
  void run(
    String workspace, {
    required String agentId,
    required String agentHome,
  }) {
    final memories = p.join(agentHome, 'memories');
    _document(
      [
        '$workspace/memory/MEMORY.md',
        // Written there by agents that took the name for a path.
        '$workspace/MEMORY.md',
      ],
      agentId: agentId,
      target: p.join(memories, 'MEMORY.md'),
      name: 'memory',
      limit: _memoryLimit,
    );
    _document(
      ['$workspace/USER.md'],
      agentId: agentId,
      target: p.join(memories, 'USER.md'),
      name: 'user',
      limit: _userLimit,
    );
  }

  void _document(
    List<String> sources, {
    required String agentId,
    required String target,
    required String name,
    required int limit,
  }) {
    final entries = <String>{
      for (final source in sources)
        if (_files.readText(source) case final text?)
          if (!isUntouchedTemplate(text)) ...memoryEntriesOf(text),
    };
    if (entries.isEmpty) return;
    _entries += entries.length;
    final kept = <String>[];
    final over = <String>[];
    var size = 0;
    for (final entry in entries) {
      final length =
          charCount(entry) + (kept.isEmpty ? 0 : charCount(entryDelimiter));
      // The order says what matters: once one does not fit, a later one does
      // not get its place.
      if (over.isEmpty && size + length <= limit) {
        kept.add(entry);
        size += length;
      } else {
        over.add(entry);
      }
    }
    if (kept.isNotEmpty) writeTextAtomically(target, joinEntries(kept));
    if (over.isEmpty) return;
    final day = _now.toLocal().toIso8601String().substring(0, 10);
    final file = 'imported-$day.md';
    final path = p.join(p.dirname(target), 'daily', file);
    final before = readRegularText(path);
    writeTextAtomically(
      path,
      [?before?.trimRight(), '# ${p.basename(target)}', ...over].join('\n\n'),
    );
    _journal.note(MigrationNoticeKind.memoryOverLimit, {
      'agent': agentId,
      'document': name,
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
