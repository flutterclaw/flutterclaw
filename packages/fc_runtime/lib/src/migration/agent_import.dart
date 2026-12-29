import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:path/path.dart' as p;

import '../services/agents/agent_file.dart';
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
  static List<PlannedAgent> plan(LegacyConfig config, LegacyFiles files) {
    final taken = {LocalAgents.firstId};
    return [
      for (final agent in [
        config.activeAgent,
        ...config.agents.where((agent) => agent != config.activeAgent),
      ])
        () {
          final text = files.readText('${agent.workspace}/IDENTITY.md') ?? '';
          final identity = readIdentity(text);
          final name = shorten(
            oneLine(stripInvisible(identity.name ?? agent.name)),
            _maxName,
          );
          final id = agent == config.activeAgent
              ? LocalAgents.firstId
              : uniqueId(idFromName(name, fallback: 'agent'), taken.contains);
          taken.add(id);
          return (
            legacy: agent,
            id: id,
            name: name.isEmpty ? 'Assistant' : name,
            emoji: shorten(oneLine(identity.emoji ?? agent.emoji), 16),
            identity: identity.rest,
          );
        }(),
    ];
  }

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
      await _journal.guard('$workspace/memory', () => _daily(workspace, home));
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
        // In version 1 the agent emptied it after the first conversation.
        isNew:
            _files.readText('$workspace/BOOTSTRAP.md')?.trim().isNotEmpty ??
            false,
      ).toJson(),
    );
  }

  /// Personality and identity were two documents, and an instruction given when
  /// the agent was created a third one.
  void _soul(PlannedAgent agent, String home) {
    final soul = _own('${agent.legacy.workspace}/SOUL.md');
    final parts = [
      ?agent.legacy.systemPrompt,
      ?soul,
      if (agent.identity.isNotEmpty)
        soul == null ? agent.identity : '## Identity\n\n${agent.identity}',
    ];
    _document(agent.id, 'SOUL.md', parts, p.join(home, 'SOUL.md'));
  }

  void _guide(PlannedAgent agent, String home) {
    final guide = _own('${agent.legacy.workspace}/AGENTS.md');
    final tools = _own('${agent.legacy.workspace}/TOOLS.md');
    _document(agent.id, 'AGENTS.md', [
      ?guide,
      if (tools != null) '## Tools\n\n${withoutTitle(tools)}',
    ], p.join(home, 'workspace', 'AGENTS.md'));
  }

  /// What the user or the agent wrote in [path].
  String? _own(String path) {
    final text = _files.readText(path);
    return text == null || isUntouchedTemplate(text) ? null : text.trim();
  }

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

  static final RegExp _dayNotes = RegExp(r'^\d{4}-\d{2}-\d{2}\.md$');

  Future<void> _daily(String workspace, String home) async {
    for (final entry in _files.list('$workspace/memory')) {
      final name = p.basename(entry.path);
      if (name == 'MEMORY.md') continue;
      final target = !entry.isDirectory && _dayNotes.hasMatch(name)
          ? p.join(home, 'memories', 'daily', name)
          : p.join(home, 'workspace', 'memory', name);
      entry.isDirectory
          ? await _copy.directory(entry.path, target)
          : await _copy.file(entry.path, target);
    }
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
    'memory',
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
