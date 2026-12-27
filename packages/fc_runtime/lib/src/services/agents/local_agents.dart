import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/event.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../memory/memory_text.dart';
import '../shared/atomic_file.dart';
import '../shared/copy_directory.dart';
import '../shared/names.dart';
import '../shared/trash.dart';
import 'agent_file.dart';

final Logger _log = Logger('fc.agents');

/// Agents as directories below `agents/`. A directory counts as an agent when
/// it has an `agent.json`, which is why that file is written last.
final class LocalAgents implements AgentService {
  LocalAgents(this._kernel) {
    _load();
    if (_agents.isEmpty) {
      _write(firstId, AgentFile(name: 'FlutterClaw', createdAt: _kernel.now));
    }
  }

  /// Hermes clients address the first agent by this name.
  static const String firstId = 'default';

  final Kernel _kernel;
  final Map<String, AgentFile> _agents = {};
  final Set<String> _deleting = {};

  String get _root => p.join(_kernel.home, 'agents');
  String _homeOf(String id) => p.join(_root, id);
  String _fileOf(String id) => p.join(_homeOf(id), 'agent.json');
  Trash get _trash => Trash(p.join(_root, '.trash'));

  @override
  List<AgentProfile> get all {
    final defaultId = _defaultId;
    final profiles = [for (final id in _agents.keys) _profile(id)];
    return profiles..sort(
      (a, b) => a.id == defaultId
          ? -1
          : b.id == defaultId
          ? 1
          : switch (a.name.toLowerCase().compareTo(b.name.toLowerCase())) {
              0 => a.id.compareTo(b.id),
              final order => order,
            },
    );
  }

  @override
  AgentProfile get defaultAgent => _profile(_defaultId);

  @override
  AgentProfile? find(String id) =>
      _agents.containsKey(id) ? _profile(id) : null;

  /// The setting may name an agent that was deleted or restored from a backup
  /// of another phone.
  String get _defaultId {
    final wanted = _kernel.setting('agent.default', firstId);
    if (_agents.containsKey(wanted)) return wanted;
    if (_agents.containsKey(firstId)) return firstId;
    return (_agents.keys.toList()..sort()).first;
  }

  @override
  Future<AgentProfile> create(AgentDraft draft) async {
    final name = _checkedName(draft.name);
    final id = _newId(draft.id, name);
    final source = switch (draft.copyFrom) {
      final from? => requireAgent(_kernel, from),
      null => null,
    };
    if (draft.soul case final soul?) _checkDocument(soul);
    if (draft.hue case final hue?) _checkHue(hue);

    final home = _homeOf(id);
    Directory(home).createSync(recursive: true);
    if (source != null) {
      copyDirectory(p.join(source.home, 'skills'), p.join(home, 'skills'));
    }
    final soul =
        draft.soul ??
        (source == null
            ? null
            : readRegularText(documentPath(source, AgentDocument.soul)));
    if (soul != null && soul.trim().isNotEmpty) {
      writeTextAtomically(p.join(home, AgentDocument.soul.fileName), soul);
    }
    final base = source == null ? null : _agents[source.id]!;
    _write(
      id,
      AgentFile(
        name: name,
        createdAt: _kernel.now,
        emoji: draft.emoji,
        hue: draft.hue ?? _leastUsedHue(),
        description: draft.description.trim(),
        model: draft.model ?? base?.model,
        fallbacks: base?.fallbacks ?? const [],
        effort: base?.effort,
        approvalMode: base?.approvalMode,
        disabledToolsets: base?.disabledToolsets ?? const {},
        maxTurns: base?.maxTurns,
      ),
    );
    _kernel.changed(Catalog.agents, agentId: id);
    return _profile(id);
  }

  @override
  Future<AgentProfile> save(AgentProfile agent) async {
    final current = _agents[agent.id];
    if (current == null) throw notFound('agent', 'No agent "${agent.id}".');
    if (agent.revision != current.revision) {
      throw RuntimeRefusal(
        RefusalReason.revisionConflict,
        revision: current.revision,
        detail: 'The agent was changed by somebody else.',
      );
    }
    final name = _checkedName(agent.name);
    _checkHue(agent.hue);
    if (agent.maxTurns < 1 || agent.maxTurns > 500) {
      throw invalid('max_turns', 'The turn limit must be from 1 to 500.');
    }
    _write(
      agent.id,
      AgentFile(
        name: name,
        createdAt: current.createdAt,
        emoji: agent.emoji,
        hue: agent.hue,
        description: agent.description.trim(),
        model: agent.model,
        fallbacks: agent.fallbacks,
        effort: agent.effort,
        approvalMode: _chosen(
          agent.approvalMode,
          own: current.approvalMode,
          fallback: _defaultApprovalMode,
        ),
        disabledToolsets: agent.disabledToolsets,
        maxTurns: _chosen(
          agent.maxTurns,
          own: current.maxTurns,
          fallback: _defaultMaxTurns,
        ),
        revision: current.revision + 1,
        unknown: current.unknown,
      ),
    );
    if (agent.isDefault && agent.id != _defaultId) {
      await _kernel.config.patch({
        'agent': {'default': agent.id},
      });
    }
    _kernel.changed(Catalog.agents, agentId: agent.id);
    return _profile(agent.id);
  }

  @override
  Future<void> delete(String id) async {
    final agent = requireAgent(_kernel, id);
    if (agent.isDefault) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'The default agent cannot be deleted. Make another one the default '
            'first.',
      );
    }
    if (!_deleting.add(agent.id)) return;
    try {
      // Jobs first: they would start new sessions.
      for (final job in _kernel.cron.jobs(agentId: agent.id)) {
        await _kernel.cron.delete(job.id);
      }
      await _deleteSessions(agent.id);
      for (final rule in _kernel.tools.rules(agentId: agent.id)) {
        await _kernel.tools.removeRule(rule.id);
      }
      _trash.add(Directory(agent.home), now: _kernel.now);
      _agents.remove(agent.id);
    } finally {
      _deleting.remove(agent.id);
    }
    _kernel.changed(Catalog.agents, agentId: agent.id);
  }

  /// Deletes page by page. A chat may add a session meanwhile, so the end is
  /// an empty page and not the end of a list made before.
  Future<void> _deleteSessions(String agentId) async {
    final query = SessionQuery(
      agentId: agentId,
      archived: null,
      includeHidden: true,
      includeChildren: true,
    );
    final failed = <String, int>{};
    while (true) {
      final page = _kernel.sessions.list(query).sessions;
      if (page.isEmpty) return;
      for (final listed in page) {
        final session = _kernel.sessions.find(listed.id);
        if (session == null) continue;
        try {
          await _kernel.sessions.mutate(
            SessionMutation(
              sessionId: session.id,
              requestId: 'agent-delete-${session.id}-${session.generation}',
              change: const DeleteSession(),
              expectedGeneration: session.generation,
            ),
            by: Principal.owner,
          );
        } on RuntimeRefusal {
          // A turn that ended in between changes the generation. Not worth
          // more than a few tries: something else is wrong then.
          final count = failed.update(
            session.id,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
          if (count >= 3) rethrow;
        }
      }
    }
  }

  @override
  Future<String> readDocument(String id, AgentDocument document) async =>
      readRegularText(documentPath(requireAgent(_kernel, id), document)) ?? '';

  @override
  Future<void> writeDocument(
    String id,
    AgentDocument document,
    String text,
  ) async {
    final agent = requireAgent(_kernel, id);
    switch (document) {
      case AgentDocument.memory || AgentDocument.user:
        await _kernel.memory.replaceAll(agent.id, document, parseEntries(text));
      case AgentDocument.soul || AgentDocument.instructions:
        _checkDocument(text);
        writeTextAtomically(documentPath(agent, document), text);
        _kernel.changed(Catalog.agents, agentId: agent.id);
    }
  }

  /// Where [document] of [agent] is stored.
  static String documentPath(AgentProfile agent, AgentDocument document) =>
      switch (document) {
        AgentDocument.soul => p.join(agent.home, document.fileName),
        AgentDocument.instructions => p.join(
          agent.workspace,
          document.fileName,
        ),
        AgentDocument.memory ||
        AgentDocument.user => p.join(agent.home, 'memories', document.fileName),
      };

  /// Deletes agents for good that were deleted 30 days ago. Called by the
  /// housekeeping.
  void purgeTrash() => _trash.purge(now: _kernel.now);

  void _load() {
    final root = Directory(_root);
    if (!root.existsSync()) return;
    for (final entry in root.listSync(followLinks: false)) {
      final id = p.basename(entry.path);
      if (entry is! Directory || !validId.hasMatch(id)) continue;
      final text = readRegularText(_fileOf(id));
      if (text == null) continue;
      final json = tryDecodeJsonObject(text);
      final file = AgentFile.fromJson(
        json ?? const {},
        fallbackName: id,
        fallbackCreatedAt: _kernel.now,
      );
      if (json == null) {
        final aside = setAside(_fileOf(id), _kernel.now);
        _log.severe(
          'The settings of agent $id are damaged and were moved to '
          '${p.basename(aside)}.',
        );
        _write(id, file);
      } else {
        _agents[id] = file;
      }
    }
  }

  void _write(String id, AgentFile file) {
    Directory(p.join(_homeOf(id), 'workspace')).createSync(recursive: true);
    writeJsonAtomically(_fileOf(id), file.toJson());
    _agents[id] = file;
  }

  /// What to store for a setting that has a global default. An agent that has
  /// none of its own keeps following the global one while nobody changes the
  /// value. Once chosen it stays, also when it equals the default of today:
  /// somebody who asked to be asked must not stop being asked because the
  /// global setting changes later.
  static T? _chosen<T>(T value, {required T? own, required T fallback}) =>
      own == null && value == fallback ? null : value;

  int get _defaultMaxTurns => _kernel.setting('agent.max_turns', 60);

  ApprovalMode get _defaultApprovalMode =>
      ApprovalMode.values.asNameMap()[_kernel.setting(
        'approvals.mode',
        ApprovalMode.manual.name,
      )] ??
      ApprovalMode.manual;

  AgentProfile _profile(String id) {
    final file = _agents[id]!;
    final home = _homeOf(id);
    return AgentProfile(
      id: id,
      name: file.name,
      home: home,
      workspace: p.join(home, 'workspace'),
      createdAt: file.createdAt,
      emoji: file.emoji,
      hue: file.hue,
      description: file.description,
      isDefault: id == _defaultId,
      model: file.model,
      fallbacks: file.fallbacks,
      effort: file.effort,
      approvalMode: file.approvalMode ?? _defaultApprovalMode,
      disabledToolsets: file.disabledToolsets,
      maxTurns: file.maxTurns ?? _defaultMaxTurns,
      revision: file.revision,
    );
  }

  String _newId(String? wanted, String name) {
    bool isTaken(String id) =>
        id == firstId ||
        _agents.containsKey(id) ||
        FileSystemEntity.typeSync(_homeOf(id), followLinks: false) !=
            FileSystemEntityType.notFound;
    if (wanted == null) {
      return uniqueId(idFromName(name, fallback: 'agent'), isTaken);
    }
    if (!validId.hasMatch(wanted) || wanted == firstId) {
      throw invalid(
        'id',
        'An agent id has up to 64 lowercase letters, digits, - and _, starts '
            'with a letter or digit, and is not "$firstId".',
      );
    }
    if (isTaken(wanted)) {
      throw invalid('id', 'There is already an agent "$wanted".');
    }
    return wanted;
  }

  int _leastUsedHue() {
    final uses = List.filled(10, 0);
    for (final agent in _agents.values) {
      uses[agent.hue]++;
    }
    return uses.indexOf(uses.reduce((a, b) => a < b ? a : b));
  }

  static String _checkedName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 80) {
      throw invalid('name', 'A name has 1 to 80 characters.');
    }
    return trimmed;
  }

  static void _checkHue(int hue) {
    if (hue < 0 || hue > 9) {
      throw invalid('hue', 'The color must be from 0 to 9.');
    }
  }

  static void _checkDocument(String text) {
    if (text.length > 200000) {
      throw invalid('text', 'The document is too long.');
    }
  }
}
