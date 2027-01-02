import '../../api/host.dart';
import 'skill_copies.dart';
import 'skill_library.dart';

/// The instructions of a skill as an agent follows them, and a note about its
/// files and programs, which is empty for a skill without any.
typedef LoadedSkill = ({String text, String note});

/// The ways in which skills name the folder they are in.
///
/// `${baseDir}` belongs to a script in the text, and so does `$SKILL_DIR` when
/// the text sets it itself.
final RegExp _folder = RegExp(
  r'\$\{(?:HERMES_SKILL_DIR|CLAUDE_SKILL_DIR|SKILL_DIR)\}'
  r'|\$(?:HERMES_SKILL_DIR|CLAUDE_SKILL_DIR|SKILL_DIR)\b'
  r'|(?<!\$)\{baseDir\}',
);
final RegExp _setsFolder = RegExp(r'\bSKILL_DIR=');

/// Prepares [text] of [skill] for the agent [agentId], and its files as well:
/// they are copied to [workspace], so that commands find them. Null when the
/// agent cannot run any.
LoadedSkill loadSkill(
  StoredSkill skill,
  String text, {
  required String agentId,
  required String? workspace,
}) {
  final loaded = _withFiles(
    skill,
    text,
    agentId: agentId,
    workspace: workspace,
  );
  final programs = _programsOf(skill, canRun: workspace != null);
  return (
    text: loaded.text,
    note: [loaded.note, programs].where((note) => note.isNotEmpty).join('\n\n'),
  );
}

/// The sandbox is not started to look for them, which would cost energy each
/// time a skill is read.
String _programsOf(StoredSkill skill, {required bool canRun}) {
  final programs = skill.document.programs;
  if (programs.isEmpty) return '';
  final names = [
    for (final any in programs)
      any.length == 1 ? any.single : 'one of ${any.join(', ')}',
  ].join('; ');
  final place = canRun
      ? "Nobody has looked whether they are there: see with 'command -v' before "
            'you need them, and install what is missing if there is a package.'
      : 'You cannot run programs here.';
  return '[This skill uses programs: $names. $place Your other tools can often '
      'do the same.]';
}

LoadedSkill _withFiles(
  StoredSkill skill,
  String text, {
  required String agentId,
  required String? workspace,
}) {
  final directory = skill.directory;
  final files = directory == null
      ? const <String>[]
      : SkillLibrary.filesOf(directory);
  if (files.isEmpty) return (text: text, note: '');
  if (workspace == null) {
    return (
      text: text,
      note: files.any(isScript)
          ? '[The scripts of this skill need the terminal and its Linux '
                'sandbox, which you cannot use here. Do what you can without '
                'them, and say what you could not do.]'
          : '',
    );
  }
  if (!SkillCopies(workspace, agentId).place(skill)) {
    return (
      text: text,
      note:
          '[The files of this skill could not be copied to the workspace, '
          'maybe because the phone is full. Do not run its scripts.]',
    );
  }
  final path = SkillCopies.pathOf(agentId, skill.name);
  return (
    text: _setsFolder.hasMatch(text) ? text : text.replaceAll(_folder, path),
    note:
        '[For the terminal there is a copy of the files of this skill in '
        '$path. Relative paths in the skill begin there, not in '
        '${ShellExecutor.workspacePath}. Run a script with its interpreter, '
        "such as 'python3 $path/scripts/<name>.py'. Keep nothing of your own "
        'there: loading the skill again makes the copy new.]',
  );
}

/// Whether [file] of a skill is there to be run.
bool isScript(String file) => file.startsWith('scripts/');

/// The instructions of [skill] as they are put into a prompt. For [workspace]
/// see [loadSkill].
String skillForPrompt(
  StoredSkill skill, {
  required String agentId,
  required String? workspace,
}) {
  final directory = skill.directory;
  final body = skill.document.body;
  if (directory == null) return body;
  final files = SkillLibrary.filesOf(directory);
  final loaded = loadSkill(skill, body, agentId: agentId, workspace: workspace);
  return [
    loaded.text,
    if (files.isNotEmpty)
      'Supporting files of this skill, to be read with '
          "skill_view(name='${skill.name}', file_path=...): "
          '${files.take(40).join(', ')}',
    if (loaded.note.isNotEmpty) loaded.note,
  ].join('\n\n');
}

/// [text] of a change to the skill [name], with the folder named as in
/// [written], the text that is stored. The agent has read the path of the copy
/// in its place, see [loadSkill].
String asStored(
  String text, {
  required String written,
  required String agentId,
  required String name,
}) {
  final path = SkillCopies.pathOf(agentId, name);
  final folder = _folder.firstMatch(written)?[0];
  return folder == null || written.contains(path)
      ? text
      : text.replaceAll(path, folder);
}
