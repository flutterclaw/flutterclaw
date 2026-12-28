import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../api/refusal.dart';
import '../../kernel/refuse.dart';
import '../shared/atomic_file.dart';
import '../shared/threat_scan.dart';
import 'bundled/bundled_skills.dart';
import 'skill_document.dart';
import 'skill_editor.dart';
import 'skill_library.dart';
import 'skill_package.dart';

const int _maxTextLength = 200000;

/// The text of [skill], or of its supporting file [file].
String readSkillText(StoredSkill skill, String? file) {
  final directory = skill.directory;
  if (file == null || file == 'SKILL.md') {
    return directory == null
        ? bundledSkills[skill.name]!.text
        : readRegularText(p.join(directory, 'SKILL.md')) ?? '';
  }
  final bytes = directory == null
      ? null
      // Models write `./references/x.md` too, which reading can allow.
      : readRegularFile(skillFilePath(directory, p.posix.normalize(file)));
  if (bytes == null) {
    throw notFound('file', 'The skill "${skill.name}" has no file "$file".');
  }
  if (bytes.length > SkillPackage.maxFileBytes || bytes.contains(0)) {
    throw NotText(field: 'file', detail: '"$file" is not a text file.');
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// The absolute path of [file], which must stay inside [directory] also when
/// links are followed.
///
/// [file] names each directory once: `references/../SKILL.md` would pass for a
/// supporting file and be the skill itself. A name that begins with a dot is
/// refused, because the user would not see that file in the list.
String skillFilePath(String directory, String file) {
  if (p.isAbsolute(file) ||
      file.split('/').any((part) => part.isEmpty || part.startsWith('.'))) {
    throw invalid('file', '"$file" is not the name of a file of a skill.');
  }
  final path = p.join(directory, file);
  // What does not exist yet is created below the nearest directory that does.
  var existing = p.dirname(path);
  while (FileSystemEntity.typeSync(existing, followLinks: false) ==
      FileSystemEntityType.notFound) {
    existing = p.dirname(existing);
  }
  try {
    final root = Directory(directory).resolveSymbolicLinksSync();
    final real = Directory(existing).resolveSymbolicLinksSync();
    if (_isSameOrWithin(root, real)) return path;
  } on FileSystemException {
    // A broken link, or a file where a directory is expected.
  }
  throw invalid('file', '"$file" is outside the skill.');
}

bool _isSameOrWithin(String parent, String child) =>
    parent == child || p.isWithin(parent, child);

/// Parses the text of a skill somebody writes here, which has to follow the
/// standard, unlike what is downloaded.
SkillDocument checkedSkill(
  String name,
  String text, {
  required SkillAuthor by,
}) {
  if (text.length > _maxTextLength) {
    throw invalid('text', 'The skill is too long. Move parts to files.');
  }
  final SkillDocument document;
  try {
    document = SkillDocument.parse(text, fallbackName: name);
  } on SkillFormatException catch (error) {
    throw invalid('text', error.message);
  }
  if (!document.isComplete || document.body.isEmpty) {
    throw invalid(
      'text',
      'A skill starts with front matter that has a name and a description, '
          'followed by instructions.',
    );
  }
  if (document.name != name) {
    throw invalid(
      'text',
      'The front matter says "name: ${document.name}" but the skill is '
          'called "$name".',
    );
  }
  if (by == SkillAuthor.agent) {
    final threats = scanForThreats(text, scope: ThreatScope.basic);
    if (threats.isNotEmpty) {
      throw invalid('text', 'Blocked: it matches ${threats.join(', ')}.');
    }
  }
  return document;
}
