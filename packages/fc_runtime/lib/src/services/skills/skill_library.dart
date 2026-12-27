import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';
import 'bundled/bundled_skills.dart';
import 'skill_document.dart';
import 'skill_state.dart';

final Logger _log = Logger('fc.skills');

/// A skill of one agent, wherever it is stored.
@immutable
final class StoredSkill {
  const StoredSkill({
    required this.name,
    required this.category,
    required this.document,
    required this.record,
    this.directory,
  });

  final String name;
  final String category;
  final SkillDocument document;
  final SkillRecord record;

  /// Null for a bundled skill, which has no files.
  final String? directory;

  bool get isBundled => directory == null;

  String get origin => isBundled ? 'bundled' : record.origin ?? 'user';
}

/// Reads the skills below one directory, `<category>/<name>/SKILL.md` or
/// `<name>/SKILL.md`, and adds the bundled ones.
final class SkillLibrary {
  /// Parsed files by path. The file system tells when one has changed, so
  /// listing twenty skills does not parse twenty files each time.
  final Map<String, ({DateTime modified, int size, SkillDocument document})>
  _parsed = {};
  final Map<String, SkillDocument> _bundled = {};

  /// All skills in [root], sorted by name. The first of two with the same name
  /// wins, in the order of their paths.
  List<StoredSkill> all(String root) {
    final records = SkillStateFile(root).read();
    final skills = <String, StoredSkill>{};
    for (final directory in _directories(root)) {
      final document = _read(directory);
      if (document == null) continue;
      final parts = p.split(p.relative(directory, from: root));
      final name = document.name;
      skills.putIfAbsent(
        name,
        () => StoredSkill(
          name: name,
          category: parts.length > 1 ? parts.first : document.category,
          document: document,
          record: records[name] ?? const SkillRecord(),
          directory: directory,
        ),
      );
    }
    for (final MapEntry(key: name, value: bundled) in bundledSkills.entries) {
      final record = records[name] ?? const SkillRecord();
      if (skills.containsKey(name) || record.isRemoved) continue;
      skills[name] = StoredSkill(
        name: name,
        category: bundled.category,
        document: _bundled[name] ??= SkillDocument.parse(
          bundled.text,
          fallbackName: name,
        ),
        record: record,
      );
    }
    return skills.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Drops what is remembered of the skill in [directory], after a change that
  /// may be too quick for the time stamps of the file system.
  void forget(String directory) =>
      _parsed.remove(p.join(directory, 'SKILL.md'));

  /// Supporting files of the skill in [directory], relative to it.
  static List<String> filesOf(String directory) {
    final files = <String>[];
    void visit(String path, int depth) {
      for (final entry in Directory(path).listSync(followLinks: false)) {
        if (files.length >= 500) return;
        if (p.basename(entry.path).startsWith('.')) continue;
        if (entry is File) {
          files.add(p.relative(entry.path, from: directory));
        } else if (entry is Directory && depth < 6) {
          visit(entry.path, depth + 1);
        }
      }
    }

    visit(directory, 0);
    return files
      ..remove('SKILL.md')
      ..sort();
  }

  /// Contents of all files below [directory], for a hash.
  static Map<String, Uint8List> contentsOf(String directory) => {
    for (final file in ['SKILL.md', ...filesOf(directory)])
      file: ?readRegularFile(p.join(directory, file)),
  };

  static List<String> _directories(String root) {
    final found = <String>[];
    void visit(String path, int depth) {
      final directory = Directory(path);
      if (!directory.existsSync()) return;
      final entries = directory.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      if (depth > 0 &&
          entries.any(
            (entry) => entry is File && p.basename(entry.path) == 'SKILL.md',
          )) {
        found.add(path);
        return;
      }
      if (depth == 3) return;
      for (final entry in entries) {
        if (entry is Directory && !p.basename(entry.path).startsWith('.')) {
          visit(entry.path, depth + 1);
        }
      }
    }

    visit(root, 0);
    return found;
  }

  SkillDocument? _read(String directory) {
    final path = p.join(directory, 'SKILL.md');
    try {
      final stat = File(path).statSync();
      final cached = _parsed[path];
      if (cached != null &&
          cached.modified == stat.modified &&
          cached.size == stat.size) {
        return cached.document;
      }
      final document = SkillDocument.parse(
        utf8.decode(readRegularFile(path) ?? const [], allowMalformed: true),
        fallbackName: p.basename(directory),
      );
      _parsed[path] = (
        modified: stat.modified,
        size: stat.size,
        document: document,
      );
      return document;
    } on SkillFormatException catch (error) {
      _log.warning('Skipping the skill ${p.basename(directory)}: $error');
    } on FileSystemException catch (error) {
      _log.warning(
        'Cannot read the skill ${p.basename(directory)}: ${error.osError}',
      );
    }
    return null;
  }
}
