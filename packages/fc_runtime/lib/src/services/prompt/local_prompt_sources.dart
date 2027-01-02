import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../kernel/kernel.dart';
import '../../kernel/ports.dart';
import '../agents/agent_origins.dart';
import '../agents/local_agents.dart';
import '../memory/memory_text.dart';
import '../memory/older_notes.dart';
import '../shared/atomic_file.dart';
import '../shared/text.dart';
import '../shared/threat_scan.dart';
import '../skills/bundled/app_skill.dart';
import '../skills/revoked_skills.dart';
import '../skills/skill_fit.dart';
import '../skills/skill_library.dart';
import '../skills/skill_state.dart';
import '../skills/skill_text.dart';
import 'standard_identity.dart';

final Logger _log = Logger('fc.prompt');

/// The parts of the system prompt that come from an agent's files.
final class LocalPromptSources implements PromptSources {
  LocalPromptSources(this._kernel);

  static const int _maxIdentity = 20000;
  static const int _maxSkillDescription = 120;

  final Kernel _kernel;
  final SkillLibrary _library = SkillLibrary();

  @override
  String identityOf(AgentProfile agent) {
    final soul = _document(agent, AgentDocument.soul);
    return soul.isEmpty
        ? standardIdentity
        : _cut(soul, 'SOUL.md', _maxIdentity);
  }

  @override
  String contextOf(AgentProfile agent, {required int maxChars}) {
    final text = _document(agent, AgentDocument.instructions);
    if (text.isEmpty) return '';
    // The agent's own tools can write this file, so what is in it may come
    // from a web page.
    final lines = text.split('\n');
    final threats = AgentOrigins(agent.home).threatsInLines(lines);
    if (threats.isEmpty) return _cut(text, 'AGENTS.md', maxChars);
    _log.warning(
      '${threats.length} lines in AGENTS.md of ${agent.id} were left out: '
      '${{for (final names in threats.values) ...names}}',
    );
    return _cut(_withoutLines(lines, threats), 'AGENTS.md', maxChars);
  }

  /// [lines] with a note in place of those that have [threats]. One of them does
  /// not cost the user all their other instructions.
  static String _withoutLines(
    List<String> lines,
    Map<int, Set<String>> threats,
  ) {
    final shown = <String>[];
    final names = <String>{};
    for (final (at, line) in lines.indexed) {
      if (threats[at] case final found?) {
        names.addAll(found);
        if (threats.containsKey(at + 1)) continue;
        shown.add(
          '[BLOCKED: this part of AGENTS.md contained potential prompt injection '
          '(${names.join(', ')}) and was not loaded. If the user misses it, they '
          'can write it there again in the app, under Personality.]',
        );
        names.clear();
      } else {
        shown.add(line);
      }
    }
    return shown.join('\n');
  }

  @override
  String memoryOf(AgentProfile agent, Principal by) {
    if (!_mayKnowOwner(by)) return '';
    return [
      if (_kernel.setting('memory.memory_enabled', true))
        _memoryBlock(
          agent,
          AgentDocument.memory,
          'MEMORY (your personal notes)',
        ),
      if (_kernel.setting('memory.user_profile_enabled', true))
        _memoryBlock(
          agent,
          AgentDocument.user,
          'USER PROFILE (who the user is)',
        ),
    ].where((block) => block.isNotEmpty).join('\n\n');
  }

  @override
  String notesOf(
    AgentProfile agent,
    Principal by, {
    required Set<String> toolNames,
  }) {
    if (!_mayKnowOwner(by) || !_kernel.setting('memory.memory_enabled', true)) {
      return '';
    }
    final files = OlderNotes(agent.workspace).files;
    if (files.isEmpty) return '';
    const folder = OlderNotes.folder;
    final example = files
        .where((file) => _plainName.hasMatch(file.name))
        .lastOrNull;
    final ways = [
      if (toolNames.contains('search_files'))
        'search_files with path "$folder" finds words in them, as they are '
            'spelled there',
      if (toolNames.contains('read_file'))
        example == null
            ? 'read_file opens one'
            : 'read_file opens one, such as "$folder/${example.name}"',
    ];
    if (ways.isEmpty) return '';
    final days = [for (final file in files) ?file.day];
    final when = switch (days) {
      [] => '',
      [final only] => ', the last of ${_day(only)}',
      [final first, ..., final last] =>
        ', from ${_day(first)} to ${_day(last)}',
    };
    return 'Older notes of yours are in the folder "$folder" of your '
        'workspace, in ${files.length == 1 ? '1 file' : '${files.length} files'}'
        '$when. They are not shown here. Before you say that you do not know '
        'or remember something, look there: ${ways.join(', and ')}.';
  }

  /// The names that the app gives. Any other one can come from a web page.
  static final RegExp _plainName = RegExp(
    r'^(?:imported-)?\d{4}-\d{2}-\d{2}\.md$',
  );

  static String _day(DateTime day) => day.toIso8601String().substring(0, 10);

  /// A group has members the owner never chose, and a peer is another agent.
  static bool _mayKnowOwner(Principal by) => switch (by.surface) {
    Surface.app ||
    Surface.client ||
    Surface.directMessage ||
    Surface.scheduled ||
    Surface.subagent => true,
    Surface.peer || Surface.group => false,
  };

  String _memoryBlock(
    AgentProfile agent,
    AgentDocument document,
    String title,
  ) {
    final origins = AgentOrigins(agent.home);
    final entries = [
      for (final entry in _kernel.memory.entries(agent.id, document))
        promptSafeEntry(entry, fileName: document.fileName, origins: origins),
    ];
    if (entries.isEmpty) return '';
    final text = joinEntries(entries);
    final size = charCount(text);
    final limit = _kernel.memory.limitOf(document);
    final percent = (size * 100 ~/ limit).clamp(0, 100);
    final line = '═' * 46;
    return '$line\n$title [$percent% — ${grouped(size)}/${grouped(limit)} '
        'chars]\n$line\n$text';
  }

  @override
  String skillsOf(AgentProfile agent, {required Set<String> toolNames}) {
    // Without this tool the model could not read any of them.
    if (!toolNames.contains('skill_view')) return '';
    final byCategory = <String, List<String>>{};
    var app = '';
    for (final skill in skillLinesOf(agent, toolNames: toolNames)) {
      if (!skill.fits) continue;
      if (skill.name == appSkillName) app = '\n$_appGuidance\n';
      byCategory.putIfAbsent(skill.category, () => []).add(skill.line);
    }
    if (byCategory.isEmpty) return '';
    final lines = [
      for (final category in byCategory.keys.toList()..sort())
        if (byCategory[category]! case [final only])
          '  $only'
        else ...[
          '  $category:',
          for (final line in byCategory[category]!) '    $line',
        ],
    ];
    return '''
## Skills
Before replying, scan the skills below. If one fits the task, load it with
skill_view(name) and follow it: it holds the steps, pitfalls and preferences
that apply here. Do not load skills that have nothing to do with the task.
If a skill you used was wrong or incomplete, fix it with
skill_manage(action='patch'). After a difficult task that is likely to come
back, offer to save the way you solved it as a skill.
$app
<available_skills>
${lines.join('\n')}
</available_skills>''';
  }

  @override
  List<SkillLine> skillLinesOf(
    AgentProfile agent, {
    required Set<String> toolNames,
  }) {
    final reach = toolsWithin(_kernel, agent.id, offered: toolNames);
    final revoked = RevokedSkills(_kernel.home);
    return [
      for (final skill in _library.all(p.join(agent.home, 'skills')))
        if (skill.record.isEnabled &&
            !revoked.contains(skill.record.repository))
          (
            name: skill.name,
            category: skill.category,
            line: _lineOf(skill),
            fits:
                needOf(_kernel, skill, reach) == null &&
                skill.document.conditions.fits(
                  tools: reach.tools,
                  toolsets: reach.toolsets,
                ),
          ),
    ];
  }

  static String _lineOf(StoredSkill skill) {
    final description = skill.document.description;
    return description.isNotEmpty && scanForThreats(description).isEmpty
        ? '- ${skill.name}: ${shorten(description, _maxSkillDescription)}'
        : '- ${skill.name}';
  }

  /// Without it a model agrees to what only a setting does, or invents a menu.
  static const String _appGuidance =
      'When the user wants to change how you or this app work, or asks how to '
      "set something up, load skill_view(name='$appSkillName') first, even when "
      'you could just agree: a promise or a memory note changes no setting. '
      'What to call them and the language and style of your replies are not '
      'settings: just do it.';

  @override
  String? skillText(
    AgentProfile agent,
    String name, {
    required String? workspace,
  }) {
    final root = p.join(agent.home, 'skills');
    final skill = _library
        .all(root)
        .where((skill) => skill.name == name && skill.record.isEnabled)
        .firstOrNull;
    if (skill == null ||
        RevokedSkills(_kernel.home).contains(skill.record.repository)) {
      return null;
    }
    SkillStateFile(root).countUse(name, at: _kernel.now);
    return skillForPrompt(skill, agentId: agent.id, workspace: workspace);
  }

  static String _document(AgentProfile agent, AgentDocument document) =>
      stripInvisible(
        readRegularText(LocalAgents.documentPath(agent, document)) ?? '',
      ).trim();

  /// Keeps the start and the end of a long file: rules tend to stand first,
  /// and what was added last tends to matter.
  static String _cut(String text, String fileName, int max) {
    if (text.length <= max) return text;
    final note =
        '\n\n[...truncated $fileName: it has ${text.length} characters and '
        '$max fit here. If you need the rest, read the file with read_file.'
        ']\n\n';
    final room = max - note.length;
    if (room <= 0) return shorten(text, max);
    final head = room * 7 ~/ 10;
    return '${_safeStart(text, head)}$note${_safeEnd(text, room - head)}';
  }

  /// Neither may cut a surrogate pair in half: servers refuse such text.
  static String _safeStart(String text, int length) {
    final end = _isLowSurrogate(text.codeUnitAt(length)) ? length - 1 : length;
    return text.substring(0, end);
  }

  static String _safeEnd(String text, int length) {
    final start = text.length - length;
    return text.substring(
      _isLowSurrogate(text.codeUnitAt(start)) ? start + 1 : start,
    );
  }

  static bool _isLowSurrogate(int unit) => unit & 0xFC00 == 0xDC00;
}
