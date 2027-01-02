import 'package:fc_core/fc_core.dart';

import '../api/agent.dart';
import '../api/principal.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import 'system_prompt.dart';

/// Each skill that a model knows of, with its line of the index.
typedef SkillLines = Map<String, String>;

/// The skills that the model of a conversation knows of, and the ones it has
/// now.
///
/// The index in the system prompt stays as it was frozen, because the cache of
/// the provider depends on it. So a message tells what is different. What was
/// told stands in the row that told it, as the whole difference to the index:
/// a message that is taken back takes its news along, and a prompt that is made
/// anew begins with nothing told.
final class SkillNews {
  SkillNews._(
    this._kernel,
    this._agent,
    this._toolNames,
    this._index,
    this._digest,
    this._told,
  );

  /// Null where the index is about to be made, and where the model has none:
  /// with a small model, and for others than the owner in a group.
  static SkillNews? of(
    Kernel kernel, {
    required SessionRecord session,
    required AgentProfile agent,
    required Principal by,
  }) {
    final audience = audienceOf(session, by);
    if (audience.surface == Surface.group && !audience.isOwnerInGroup) {
      return null;
    }
    final frame = kernel.store.sessions.frame(session.id);
    final system = frame.system;
    final toolNames = {...?frame.toolNames};
    if (system == null || !toolNames.contains('skill_view')) return null;
    final index = _indexIn(system.context);
    final digest = digestOf(index.values.join('\n'));
    final stored = kernel.store.messages.lastSkillNews(session.id);
    return SkillNews._(
      kernel,
      agent,
      toolNames,
      index,
      digest,
      stored == null || stored['index'] != digest
          ? index
          : {
              for (final MapEntry(:key, :value) in index.entries)
                if (!stored.strings('gone').contains(key)) key: value,
              ..._linesOf(stored.strings('new')),
            },
    );
  }

  final Kernel _kernel;
  final AgentProfile _agent;
  final Set<String> _toolNames;
  final SkillLines _index;
  final String _digest;
  final SkillLines _told;

  /// What there is at this moment. A skill whose tools are away for now is no
  /// news: those of a server come and go.
  SkillLines now() => {
    for (final skill in _kernel.promptSources.skillLinesOf(
      _agent,
      toolNames: _toolNames,
    ))
      if (skill.fits || _told.containsKey(skill.name)) skill.name: skill.line,
  };

  /// What the next message tells, and what to store with it. Null without news.
  ({String text, JsonMap data})? note() {
    final now = this.now();
    if (_isSame(now, _told)) return null;
    final gone = {..._index.keys, ..._told.keys}.difference({...now.keys});
    final changed = [
      for (final MapEntry(key: name, value: line) in now.entries)
        if (line != _index[name] || line != _told[name]) line,
    ];
    return (
      text: [
        '[System note: Your skills are not the ones in the list of the system '
            'prompt any more. For those named here this is right, not the list '
            'and not an earlier note.',
        if (gone.isNotEmpty) 'Gone: ${(gone.toList()..sort()).join(', ')}.',
        if (changed.isNotEmpty) ...['New or changed:', ...changed],
        ']',
      ].join('\n'),
      data: _dataOf(now),
    );
  }

  /// What to store with the result of a tool with which the agent changed its
  /// skills since [before]: it knows that already. What somebody else changed
  /// stays news. Null when nothing is different.
  JsonMap? learned({required SkillLines before}) {
    final now = this.now();
    final told = {..._told};
    for (final name in {...before.keys, ...now.keys}) {
      final line = now[name];
      if (line == before[name]) continue;
      line == null ? told.remove(name) : told[name] = line;
    }
    return _isSame(told, _told) ? null : _dataOf(told);
  }

  JsonMap _dataOf(SkillLines told) => {
    MessageStore.skillNewsKey: {
      'index': _digest,
      'new': [
        for (final MapEntry(key: name, value: line) in told.entries)
          if (line != _index[name]) line,
      ],
      'gone': [
        for (final name in _index.keys)
          if (!told.containsKey(name)) name,
      ],
    },
  };

  static bool _isSame(SkillLines a, SkillLines b) =>
      a.length == b.length &&
      a.entries.every((entry) => b[entry.key] == entry.value);

  /// The lines of the index in a prompt, as `PromptSources.skillsOf` writes it.
  static SkillLines _indexIn(String prompt) {
    const opening = '\n<available_skills>\n';
    final start = prompt.indexOf(opening);
    if (start < 0) return const {};
    final end = prompt.indexOf('\n</available_skills>', start);
    return _linesOf([
      for (final line
          in prompt
              .substring(start, end < 0 ? null : end)
              .split('\n')
              .map((line) => line.trim()))
        if (line.startsWith('- ')) line,
    ]);
  }

  /// A name has no colon in it.
  static SkillLines _linesOf(Iterable<String> lines) => {
    for (final line in lines) line.substring(2).split(':').first: line,
  };
}
