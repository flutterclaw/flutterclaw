import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/event.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../memory/memory_text.dart';
import '../shared/atomic_file.dart';
import '../shared/copy_directory.dart';
import '../shared/names.dart';
import '../shared/trash.dart';
import 'agent_file.dart';
import 'agent_origins.dart';
import 'agent_removal.dart';

final Logger _log = Logger('fc.agents');

/// Agents as directories below `agents/`. A directory counts as an agent when
/// it has an `agent.json`, which is why that file is written last.
final class LocalAgents implements AgentService {
  LocalAgents(this._kernel) {
    _load();
    if (_agents.isEmpty) {
      _write(
        firstId,
        AgentFile(name: 'FlutterClaw', createdAt: _kernel.now, isNew: true),
      );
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

  /// Null as soon as somebody deletes the agent: nothing new may begin for it.
  @override
  AgentProfile? find(String id) =>
      _agents.containsKey(id) && !_deleting.contains(id) ? _profile(id) : null;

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
        fallbacks: base?.fallbacks,
        effort: base?.effort,
        temperature: base?.temperature,
        maxOutputTokens: base?.maxOutputTokens,
        approvalMode: base?.approvalMode,
        disabledToolsets: base?.disabledToolsets ?? const {},
        maxTurns: base?.maxTurns,
        // Whoever was described knows who it is.
        isNew: draft.description.trim().isEmpty && (soul?.trim() ?? '').isEmpty,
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
    if (agent.temperature case final value?
        when value.isNaN || value < 0 || value > 2) {
      throw invalid('temperature', 'The temperature must be from 0 to 2.');
    }
    if (agent.maxOutputTokens case final value?
        when value < 256 || value > 1000000) {
      throw invalid(
        'max_output_tokens',
        'The longest answer must be from 256 to 1,000,000 tokens.',
      );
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
        temperature: agent.temperature,
        maxOutputTokens: agent.maxOutputTokens,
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
        isNew: current.isNew,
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

  /// The agent and its user have met, so it does not begin a conversation any
  /// more. Nothing that its prompt is made of changes with that.
  void markMet(String id) {
    final file = _agents[id];
    if (file == null || !file.isNew) return;
    _write(id, file.met);
    _kernel.changed(Catalog.agents, agentId: id);
  }

  @override
  Future<void> delete(String id) async {
    if (_deleting.contains(id)) return;
    final agent = requireAgent(_kernel, id);
    if (agent.isDefault) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'The default agent cannot be deleted. Make another one the default '
            'first.',
      );
    }
    _deleting.add(agent.id);
    try {
      await AgentRemoval(_kernel).run(agent.id);
      _trash.add(Directory(agent.home), now: _kernel.now);
      _agents.remove(agent.id);
    } finally {
      _deleting.remove(agent.id);
    }
    _kernel.changed(Catalog.agents, agentId: agent.id);
  }

  @override
  Future<String> readDocument(String id, AgentDocument document) async =>
      readRegularText(documentPath(requireAgent(_kernel, id), document)) ?? '';

  @override
  Future<void> writeDocument(
    String id,
    AgentDocument document,
    String text, {
    String? base,
  }) async {
    final agent = requireAgent(_kernel, id);
    switch (document) {
      case AgentDocument.memory || AgentDocument.user:
        await _kernel.memory.replaceAll(
          agent.id,
          document,
          parseEntries(text),
          base: base == null ? null : parseEntries(base),
        );
      case AgentDocument.soul || AgentDocument.instructions:
        _checkDocument(text);
        final path = documentPath(agent, document);
        final before = readRegularText(path) ?? '';
        // Nothing waits between this and the writing.
        if (base != null && base != before) {
          throw changedMeanwhile(document.fileName);
        }
        if (document == AgentDocument.instructions) {
          AgentOrigins(agent.home).addOfUser(text, before: before);
        }
        writeTextAtomically(path, text);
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

  int get _defaultMaxTurns => _kernel.setting('agent.max_turns', 120);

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
      temperature: file.temperature,
      maxOutputTokens: file.maxOutputTokens,
      approvalMode: file.approvalMode ?? _defaultApprovalMode,
      disabledToolsets: file.disabledToolsets,
      maxTurns: file.maxTurns ?? _defaultMaxTurns,
      isNew: file.isNew,
      revision: file.revision,
    );
  }

  /// An agent that is called "default" is not the first one because of it. The
  /// first one itself can be deleted, and has to get its id again when it is
  /// taken back.
  String _newId(String? wanted, String name) {
    bool isTaken(String id) =>
        _agents.containsKey(id) ||
        FileSystemEntity.typeSync(_homeOf(id), followLinks: false) !=
            FileSystemEntityType.notFound;
    if (wanted == null) {
      return uniqueId(
        idFromName(name, fallback: 'agent'),
        (id) => id == firstId || isTaken(id),
      );
    }
    if (!validId.hasMatch(wanted)) {
      throw invalid(
        'id',
        'An agent id has up to 64 lowercase letters, digits, - and _, and '
            'starts with a letter or digit.',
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
