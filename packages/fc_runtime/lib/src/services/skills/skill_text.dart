import 'skill_library.dart';

/// The instructions of [skill] as they are put into a prompt.
String skillForPrompt(StoredSkill skill) {
  final directory = skill.directory;
  final body = skill.document.body;
  if (directory == null) return body;
  final files = SkillLibrary.filesOf(directory);
  return [
    body.replaceAll(r'${HERMES_SKILL_DIR}', directory),
    if (files.isNotEmpty)
      'Supporting files of this skill, to be read with '
          "skill_view(name='${skill.name}', file_path=...): "
          '${files.take(40).join(', ')}',
  ].join('\n\n');
}
