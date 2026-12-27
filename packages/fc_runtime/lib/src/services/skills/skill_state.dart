import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';

final Logger _log = Logger('fc.skills');

/// What is known about one skill besides its files.
@immutable
final class SkillRecord {
  const SkillRecord({
    this.origin,
    this.isEnabled = true,
    this.isPinned = false,
    this.isRemoved = false,
    this.uses = 0,
    this.lastUsedAt,
    this.sourceUrl,
    this.reference,
    this.revision,
    this.hash,
    this.warnings = const [],
  });

  factory SkillRecord.fromJson(JsonMap json) => SkillRecord(
    origin: json.str('origin'),
    isEnabled: json.boolean('enabled') ?? true,
    isPinned: json.flag('pinned'),
    isRemoved: json.flag('removed'),
    uses: json.integer('uses') ?? 0,
    lastUsedAt: switch (json.number('last_used_at')) {
      final at? => dateTimeFromEpochSeconds(at),
      null => null,
    },
    sourceUrl: json.str('source_url'),
    reference: json.str('reference'),
    revision: json.str('revision'),
    hash: json.str('hash'),
    warnings: json.strings('warnings'),
  );

  /// `user`, `agent` or `hub`; null for bundled skills and for directories
  /// somebody copied here.
  final String? origin;
  final bool isEnabled;
  final bool isPinned;

  /// Set when the user deleted a bundled skill.
  final bool isRemoved;
  final int uses;
  final DateTime? lastUsedAt;

  /// Where it was downloaded from, for people.
  final String? sourceUrl;

  /// What was asked for, to find updates.
  final String? reference;

  /// Version or commit that was installed.
  final String? revision;

  /// SHA-256 over the files as they were installed.
  final String? hash;

  /// What the check of a downloaded skill found.
  final List<String> warnings;

  SkillRecord copyWith({
    String? origin,
    bool? isEnabled,
    bool? isPinned,
    bool? isRemoved,
    int? uses,
    DateTime? lastUsedAt,
  }) => SkillRecord(
    origin: origin ?? this.origin,
    isEnabled: isEnabled ?? this.isEnabled,
    isPinned: isPinned ?? this.isPinned,
    isRemoved: isRemoved ?? this.isRemoved,
    uses: uses ?? this.uses,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    sourceUrl: sourceUrl,
    reference: reference,
    revision: revision,
    hash: hash,
    warnings: warnings,
  );

  JsonMap toJson() => withoutNulls({
    'origin': origin,
    'enabled': isEnabled ? null : false,
    'pinned': isPinned ? true : null,
    'removed': isRemoved ? true : null,
    'uses': uses == 0 ? null : uses,
    'last_used_at': lastUsedAt?.epochSeconds,
    'source_url': sourceUrl,
    'reference': reference,
    'revision': revision,
    'hash': hash,
    'warnings': warnings.isEmpty ? null : warnings,
  });
}

/// The records of one agent, in `skills/.state.json`, with a copy beside it:
/// when the file is damaged, skills that were turned off must not come back.
final class SkillStateFile {
  SkillStateFile(String skillsDirectory)
    : _path = p.join(skillsDirectory, '.state.json');

  final String _path;

  String get _copyPath => '$_path.bak';

  static JsonMap? _skillsIn(String path) =>
      tryDecodeJsonObject(readRegularText(path))?.object('skills');

  Map<String, SkillRecord> read() {
    if (readRegularText(_path) == null) return {};
    var skills = _skillsIn(_path);
    if (skills == null) {
      _log.severe('The list of skill settings is damaged.');
      skills = _skillsIn(_copyPath) ?? const {};
    }
    return {
      for (final entry in skills.entries)
        if (asJsonMap(entry.value) case final json?)
          entry.key: SkillRecord.fromJson(json),
    };
  }

  /// Replaces the record of [name]; null forgets it.
  void update(String name, SkillRecord? Function(SkillRecord record) change) {
    final records = read();
    final next = change(records[name] ?? const SkillRecord());
    final json = next?.toJson() ?? const {};
    if (json.isEmpty) {
      if (records.remove(name) == null) return;
    } else {
      records[name] = next!;
    }
    if (readRegularText(_path) != null && _skillsIn(_path) == null) {
      File(_path).renameSync('$_path.damaged');
    }
    final content = {
      'skills': {
        for (final entry in records.entries) entry.key: entry.value.toJson(),
      },
    };
    writeJsonAtomically(_path, content);
    writeJsonAtomically(_copyPath, content);
  }

  /// Counts a use of [name]. A skill can be read on a full phone too, so a
  /// failure to write is only logged.
  void countUse(String name, {required DateTime at}) {
    try {
      update(
        name,
        (record) => record.copyWith(uses: record.uses + 1, lastUsedAt: at),
      );
    } on FileSystemException catch (error) {
      _log.warning('A use of a skill was not counted: ${error.osError}');
    }
  }
}
