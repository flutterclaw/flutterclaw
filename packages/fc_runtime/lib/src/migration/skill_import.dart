import 'dart:convert';

import 'package:path/path.dart' as p;

import '../services/shared/atomic_file.dart';
import '../services/shared/names.dart';
import '../services/shared/text.dart';
import '../services/skills/skill_document.dart';
import 'file_copy.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';

/// Copies the skills somebody installed or wrote. Those that came with version 1
/// were part of the app and have successors in version 2.
final class SkillImport {
  SkillImport(this._files, this._copy, this._journal);

  final LegacyFiles _files;
  final FileCopy _copy;
  final MigrationJournal _journal;

  int _count = 0;
  int get count => _count;

  Future<void> run(
    String workspace, {
    required String agentId,
    required String agentHome,
  }) async {
    final directories = <String>{};
    final names = <String>{};
    for (final entry in _files.list('$workspace/skills')) {
      final given = p.basename(entry.path);
      final source = '${entry.path}/SKILL.md';
      if (!_files.isFile(source)) {
        // Not a skill, but something the agent keeps there.
        final target = p.join(agentHome, 'workspace', 'skills', given);
        await _journal.guard(
          entry.path,
          () => entry.isDirectory
              ? _copy.directory(entry.path, target)
              : _copy.file(entry.path, target),
        );
        continue;
      }
      await _journal.guard(entry.path, () async {
        final text = _files.readText(source);
        if (text == null) return;
        final id = uniqueId(
          idFromName(given, fallback: 'skill', maxLength: 56),
          directories.contains,
        );
        directories.add(id);
        final fixed = _readable(text, fallbackName: id);
        final document = fixed == null
            ? null
            : SkillDocument.parse(fixed, fallbackName: id);
        final target = p.join(agentHome, 'skills', id);
        await _copy.directory(entry.path, target);
        if (fixed != null && fixed != text) {
          writeTextAtomically(p.join(target, 'SKILL.md'), fixed);
        }
        if (document == null || !names.add(document.name)) {
          _journal.note(MigrationNoticeKind.skillUnreadable, {
            'agent': agentId,
            'skill': given,
          });
          return;
        }
        _count++;
      });
    }
  }

  /// [text] with front matter that can be read. Version 1 did not look at it
  /// closely and took lines that are not YAML.
  static String? _readable(String text, {required String fallbackName}) {
    bool isGood(String text) {
      try {
        SkillDocument.parse(text, fallbackName: fallbackName);
        return true;
      } on SkillFormatException {
        return false;
      }
    }

    if (isGood(text)) return text;
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final end = lines.indexWhere((line) => line.trimRight() == '---', 1);
    if (end < 0) return null;
    String value(String key) => oneLine(
      lines
          .take(end)
          .firstWhere((line) => line.startsWith('$key:'), orElse: () => '$key:')
          .substring(key.length + 1)
          .trim()
          .replaceAll(RegExp(r'''^["']|["']$'''), ''),
    );
    final fixed = [
      '---',
      'name: ${jsonEncode(value('name').isEmpty ? fallbackName : value('name'))}',
      'description: ${jsonEncode(value('description'))}',
      ...lines.skip(end),
    ].join('\n');
    return isGood(fixed) ? fixed : null;
  }
}
