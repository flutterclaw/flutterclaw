import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';
import '../shared/refuse.dart';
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
      : readRegularFile(skillFilePath(directory, file));
  if (bytes == null) {
    throw notFound('file', 'The skill "${skill.name}" has no file "$file".');
  }
  if (bytes.length > SkillPackage.maxFileBytes || bytes.contains(0)) {
    throw invalid('file', '"$file" is not a text file.');
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// The absolute path of [file], which must stay inside [directory] also when
/// links are followed.
String skillFilePath(String directory, String file) {
  final path = p.normalize(p.join(directory, file));
  final parent = Directory(p.dirname(path));
  if (p.isAbsolute(file) ||
      !p.isWithin(directory, path) ||
      parent.existsSync() &&
          !_isSameOrWithin(
            Directory(directory).resolveSymbolicLinksSync(),
            parent.resolveSymbolicLinksSync(),
          )) {
    throw invalid('file', '"$file" is outside the skill.');
  }
  return path;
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
