import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:path/path.dart' as p;

import '../services/agents/agent_file.dart';
import '../services/agents/agent_origins.dart';
import '../services/agents/local_agents.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/names.dart';
import '../services/shared/text.dart';
import '../services/shared/threat_scan.dart';
import 'agent_documents.dart';
import 'file_copy.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'memory_import.dart';
import 'memory_limit.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'skill_import.dart';

/// An agent of version 1 with its place in version 2.
typedef PlannedAgent = ({
  LegacyAgent legacy,
  String id,
  String name,
  String emoji,
  String identity,
});

/// Writes the agents with their documents, memory, skills and files.
final class AgentImport {
  AgentImport({
    required this._files,
    required this._home,
    required this._copy,
    required this._memory,
    required this._skills,
    required this._journal,
    required this._now,
  });

  /// Longest document the runtime reads.
  static const int _maxDocument = 200000;
  static const int _maxName = 80;

  final LegacyFiles _files;
  final NewHome _home;
  final FileCopy _copy;
  final MemoryImport _memory;
  final SkillImport _skills;
  final MigrationJournal _journal;
  final DateTime _now;

  /// Agents whose settings are lost, by their directories.
  static List<LegacyAgent> found(LegacyFiles files) => [
    for (final entry in files.list('agents'))
      if (entry.isDirectory &&
          (files.isFile('${entry.path}/IDENTITY.md') ||
              files.isFile('${entry.path}/SOUL.md')))
        LegacyAgent(
          id: p.basename(entry.path),
          name: 'Assistant',
          workspace: entry.path,
        ),
  ];

  /// Gives every agent an id. The active one comes first and becomes the default
  /// agent, because that is who answered in the channels.
  ///
  /// The id is made of the name. With [as200] it is the one that 2.0.0 gave the
  /// agent, which sometimes had read another name.
  static List<PlannedAgent> plan(
    LegacyConfig config,
    LegacyFiles files, {
    bool as200 = false,
  }) {
    final taken = {LocalAgents.firstId};
    return [
      for (final agent in [
        config.activeAgent,
        ...config.agents.where((agent) => agent != config.activeAgent),
      ])
        () {
          final text = _identityOf(agent, files);
          final identity = readIdentity(text);
          final name = _plainName(identity.name ?? agent.name);
          final id = agent == config.activeAgent
              ? LocalAgents.firstId
              : uniqueId(
                  idFromName(
                    as200
                        ? _plainName(identityIn200(text).name ?? agent.name)
                        : name,
                    fallback: 'agent',
                  ),
                  taken.contains,
                );
          taken.add(id);
          return (
            legacy: agent,
            id: id,
            name: _shownName(name),
            emoji: _shownEmoji(identity.emoji ?? agent.emoji),
            identity: identity.rest,
          );
        }(),
    ];
  }

  /// The name and the emoji that 2.0.0 gave [agent].
  static ({String name, String emoji}) lookIn200(
    LegacyAgent agent,
    LegacyFiles files,
  ) {
    final (:name, :emoji) = identityIn200(_identityOf(agent, files));
    return (
      name: _shownName(_plainName(name ?? agent.name)),
      emoji: _shownEmoji(emoji ?? agent.emoji),
    );
  }

  static String _identityOf(LegacyAgent agent, LegacyFiles files) =>
      files.readText('${agent.workspace}/IDENTITY.md') ?? '';

  static String _plainName(String name) =>
      shorten(oneLine(stripInvisible(name)), _maxName);

  static String _shownName(String name) => name.isEmpty ? 'Assistant' : name;

  static String _shownEmoji(String emoji) => shorten(oneLine(emoji), 16);

  Future<void> run(
    PlannedAgent agent, {
    required int hue,
    required ModelRef? model,
    List<ModelRef>? fallbacks,
  }) async {
    final home = _home.agentHome(agent.id);
    final workspace = agent.legacy.workspace;
    Directory(p.join(home, 'workspace')).createSync(recursive: true);
    if (_files.isDirectory(workspace)) {
      await _journal.guard('$workspace/SOUL.md', () => _soul(agent, home));
      await _journal.guard('$workspace/AGENTS.md', () => _guide(agent, home));
      await _journal.guard(
        '$workspace/memory',
        () => _memory.run(workspace, agentId: agent.id, agentHome: home),
      );
      await _journal.guard(
        '$workspace/skills',
        () => _skills.run(workspace, agentId: agent.id, agentHome: home),
      );
      await _journal.guard(
        workspace,
        () => _copy.directory(
          workspace,
          p.join(home, 'workspace'),
          skip: {for (final path in _elsewhere) '$workspace/$path'},
        ),
      );
    } else {
      _journal.unreadable(workspace);
    }
    await _journal.guard(
      workspace,
      () => writeJsonAtomically(
        p.join(home, AgentOrigins.fileName),
        originsOf(agent.legacy, _files),
      ),
    );
    // Last, because a directory with this file counts as an agent.
    writeJsonAtomically(
      p.join(home, 'agent.json'),
      AgentFile(
        name: agent.name,
        createdAt: agent.legacy.createdAt ?? _now,
        emoji: agent.emoji,
        hue: hue % 10,
        model: model,
        fallbacks: fallbacks,
        maxTurns: agent.legacy.maxTurns,
        temperature: agent.legacy.temperature,
        maxOutputTokens: agent.legacy.maxOutputTokens,
        isNew: isUnfinished(_files.readText('$workspace/BOOTSTRAP.md')),
      ).toJson(),
    );
  }

  /// Personality and identity were two documents, and an instruction given when
  /// the agent was created a third one.
  void _soul(PlannedAgent agent, String home) {
    final soul = ownText(_files.readText('${agent.legacy.workspace}/SOUL.md'));
    final parts = [
      ?agent.legacy.systemPrompt,
      ?soul,
      if (agent.identity.isNotEmpty)
        soul == null ? agent.identity : '## Identity\n\n${agent.identity}',
    ];
    _document(agent.id, 'SOUL.md', parts, p.join(home, 'SOUL.md'));
  }

  void _guide(PlannedAgent agent, String home) {
    final text = guideIn(_files, agent.legacy.workspace);
    if (text == null) return;
    final target = p.join(home, 'workspace', 'AGENTS.md');
    _document(agent.id, 'AGENTS.md', [text], target);
  }

  /// The standing instructions that version 1 had in [workspace].
  static String? guideIn(LegacyFiles files, String workspace) => guideOf(
    guide: files.readText('$workspace/AGENTS.md'),
    tools: files.readText('$workspace/TOOLS.md'),
  );

  /// Where [agent] and the texts come from that were in all its prompts.
  static JsonMap originsOf(
    LegacyAgent agent,
    LegacyFiles files, {
    List<String> alsoKnown = const [],
  }) => AgentOrigins.ofVersion1(
    folder: agent.workspace,
    facts: [
      for (final document in MemoryLimit.values)
        ...factsOf(files, agent.workspace, document),
      ...alsoKnown,
    ],
    guide: guideIn(files, agent.workspace) ?? '',
  );

  void _document(
    String agentId,
    String name,
    List<String> parts,
    String target,
  ) {
    if (parts.isEmpty) return;
    final text = parts.join('\n\n');
    if (text.length <= _maxDocument) {
      return writeTextAtomically(target, '$text\n');
    }
    writeTextAtomically(target, shorten(text, _maxDocument));
    writeTextAtomically('$target.version-1.md', text);
    _journal.note(MigrationNoticeKind.documentCut, {
      'agent': agentId,
      'document': name,
    });
  }

  /// What has a new place, and the records version 1 kept in the workspace. The
  /// agent can have put files of its own next to those.
  static const Set<String> _elsewhere = {
    'AGENTS.md',
    'TOOLS.md',
    'IDENTITY.md',
    'SOUL.md',
    'USER.md',
    'MEMORY.md',
    'HEARTBEAT.md',
    'BOOTSTRAP.md',
    // The notes of single days stay beside it, where the agent finds them.
    'memory/MEMORY.md',
    'skills',
    // Those of other agents than the first are copies.
    'sessions',
    'cron/jobs.json',
    'automation/rules.json',
    'watcher/watchers.json',
    'geofence/fences.json',
    'action_center/items.json',
    'events/event_log.jsonl',
  };
}
