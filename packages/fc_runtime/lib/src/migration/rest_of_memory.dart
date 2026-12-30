import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/agent.dart';
import '../services/agents/agent_origins.dart';
import '../services/config/json_tree.dart';
import '../services/memory/memory_text.dart';
import '../services/memory/older_notes.dart';
import '../services/shared/atomic_file.dart';
import '../services/shared/threat_scan.dart';
import '../store/ledger_store.dart';
import 'imported_facts.dart';
import 'memory_import.dart';
import 'memory_limit.dart';
import 'migration_report.dart';

final Logger _log = Logger('fc.migration');

/// What agents knew in version 1 and 2.0.0 put into `memories/daily`, where
/// neither they nor the user find it: the notes of single days, and the facts
/// beyond the first few. Of the others it left those out of the prompts that look
/// like orders.
///
/// The home has all of it, so the data of version 1 is not needed, and the home
/// can also be a backup of 2.0.0. That is why this belongs to the start of the
/// runtime, before anybody reads the settings or the memory. Whatever ends the app
/// meanwhile, the next start goes on, until the place is empty.
final class RestOfMemory {
  RestOfMemory(this._home, this._meta);

  /// In `state.db`: a list of digests. The first builds of this version noted there
  /// which instructions were from version 1, each as a whole.
  static const String _earlierNote = 'version1.texts';

  final String _home;
  final MetaStore _meta;

  /// Never prevents the start. What cannot be done now stays where it is.
  void bringBack() {
    try {
      final all = _agentsIn(p.join(_home, 'agents'));
      for (final agent in all) {
        _guarded(agent.id, () => agent.noteOrigins(_meta.read(_earlierNote)));
      }
      final agents = all.where((agent) => agent.hasRest).toList();
      if (agents.isEmpty) return;
      final path = p.join(_home, 'config.json');
      final text = readRegularText(path);
      final config = text == null
          ? const <String, Object?>{}
          : tryDecodeJsonObject(text);
      // The runtime puts the copy in the place of a damaged file, and the next
      // start can go on with that.
      if (config == null) return;
      final chosen = config.object('memory') ?? const {};
      agents.removeWhere(
        (agent) => !_guarded(agent.id, () => agent.read(chosen)),
      );
      final limits = _limitsFor(agents, chosen);
      if (limits.isNotEmpty) {
        if (text != null) writeTextAtomically('$path.bak', text);
        writeJsonAtomically(path, mergePatch(config, {'memory': limits}));
      }
      agents.removeWhere((agent) => !_guarded(agent.id, agent.writeMemory));
      _correctNotices({
        for (final agent in agents)
          // Otherwise this was done before the app died.
          if (agent.hasFacts) agent.id: agent,
      });
      for (final agent in agents) {
        _guarded(agent.id, agent.moveNotes);
      }
    } on Object catch (error, stack) {
      _failed('the agents', error, stack);
    }
  }

  /// The settings with which [agents] get everything back, where nobody has
  /// [chosen] others.
  ///
  /// Once a limit is there it passes for one that somebody has chosen. So whoever
  /// is in the trash has to fit as well, and can be taken back later.
  JsonMap _limitsFor(List<_Agent> agents, JsonMap chosen) {
    final deleted = _agentsIn(p.join(_home, 'agents', '.trash'))
        .where(
          (agent) =>
              agent.hasRest && _guarded(agent.id, () => agent.read(chosen)),
        )
        .toList();
    int? limitOf(MemoryLimit document, Iterable<_Agent> agents) => document
        .limitFor(agents.map((agent) => agent.sizeOf(document)).fold(0, max));
    return {
      for (final document in MemoryLimit.values)
        if (chosen.integer(document.setting) == null &&
            limitOf(document, agents) != null)
          document.setting: limitOf(document, agents.followedBy(deleted)),
    };
  }

  static List<_Agent> _agentsIn(String path) {
    final directory = Directory(path);
    if (!directory.existsSync()) return [];
    return [
      for (final entry in directory.listSync(followLinks: false))
        if (entry is Directory) _Agent(entry.path),
    ];
  }

  /// What the report of 2.0.0 says about facts that did not fit.
  void _correctNotices(Map<String, _Agent> agents) => changeNotices(_home, (
    notice,
  ) {
    final agent = agents[notice.values['agent']];
    final document = MemoryLimit.values.asNameMap()[notice.values['document']];
    if (notice.kind != MigrationNoticeKind.memoryOverLimit ||
        agent == null ||
        document == null) {
      return notice;
    }
    final left = agent.leftOf(document);
    return left == 0
        ? null
        : MigrationNotice(notice.kind, {...notice.values, 'count': left});
  });

  static bool _guarded(String agent, void Function() step) {
    try {
      step();
      return true;
    } on Object catch (error, stack) {
      _failed(agent, error, stack);
      return false;
    }
  }

  static void _failed(String whose, Object error, StackTrace stack) {
    // The error itself could quote a fact.
    _log.severe(
      'Not all that $whose knew in version 1 is back: ${error.runtimeType}',
    );
    _log.fine('It is not all back because of', null, stack);
  }
}

bool _isDirectory(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
    FileSystemEntityType.directory;

final class _Agent {
  _Agent(this._home);

  static final String place = p.join('memories', 'daily');

  final String _home;

  /// The facts that 2.0.0 left out of the memory, by the name of the file.
  final Map<String, Map<MemoryLimit, List<String>>> _imported = {};

  /// How each document is, and how it will be.
  final Map<MemoryLimit, ({List<String> before, List<String> after})> _memory =
      {};

  String get id => p.basename(_home);
  String get _place => p.join(_home, place);
  String _file(MemoryLimit document) =>
      p.join(_home, 'memories', document.fileName);

  /// Whether something is still where 2.0.0 had put it.
  bool get hasRest => _isDirectory(_place);
  bool get hasFacts => _imported.isNotEmpty;

  /// Neither 2.0.0 nor this version lets anybody write a fact that looks like an
  /// order. So one that is there when this is noted for the first time had been
  /// in every prompt of version 1. The instructions can be from anywhere, unless
  /// their digest is in the [earlierNote].
  void noteOrigins(String? earlierNote) {
    final origins = AgentOrigins(_home);
    if (origins.hasTexts || !File(p.join(_home, 'agent.json')).existsSync()) {
      return;
    }
    for (final document in MemoryLimit.values) {
      final text = readRegularText(_file(document));
      if (text == null) continue;
      final clean = cleanMemory(text);
      if (clean != text) writeTextAtomically(_file(document), clean);
    }
    final guide = stripInvisible(
      readRegularText(
            p.join(_home, 'workspace', AgentDocument.instructions.fileName),
          ) ??
          '',
    ).trim();
    final digest = sha256.convert(utf8.encode(guide));
    final isNoted = earlierNote?.contains('"$digest"') ?? false;
    // Last, because this is what says that it has been done.
    origins.addOfVersion1(cleanFactsIn(_home), guide: isNoted ? guide : '');
  }

  /// How much of the limit [document] takes up, if something comes back into it.
  int sizeOf(MemoryLimit document) {
    final (:before, :after) = _memory[document]!;
    return after.length > before.length ? memorySize(after) : 0;
  }

  /// How many of the facts are not in [document] either now.
  int leftOf(MemoryLimit document) => _imported.values
      .map((byDocument) => _leftOf(byDocument, document).length)
      .fold(0, (sum, count) => sum + count);

  List<String> _leftOf(
    Map<MemoryLimit, List<String>> byDocument,
    MemoryLimit document,
  ) => [
    for (final fact in byDocument[document] ?? const <String>[])
      if (!_memory[document]!.after.contains(fact)) fact,
  ];

  /// Finds out what comes back. [chosen] are the settings of the memory.
  void read(JsonMap chosen) {
    for (final file in Directory(_place).listSync(followLinks: false)) {
      final name = p.basename(file.path);
      if (file is File && isImportedFile(name)) {
        _imported[name] = factsInText(readRegularText(file.path) ?? '');
      }
    }
    for (final document in MemoryLimit.values) {
      final before = parseEntries(readRegularText(_file(document)) ?? '');
      final all = <String>{
        ...before,
        for (final byDocument in _imported.values) ...?byDocument[document],
      }.toList();
      final limit = chosen.integer(document.setting) ?? MemoryLimit.most;
      // Whoever wants a smaller memory than the usual one gets nothing back into
      // it. As in the migration, the order says what matters.
      final fitting = limit < document.standard
          ? 0
          : fittingEntries(all, limit);
      _memory[document] = (
        before: before,
        after: all.sublist(0, max(before.length, fitting)),
      );
    }
  }

  void writeMemory() {
    AgentOrigins(_home).addOfVersion1(
      _imported.values
          .expand((byDocument) => byDocument.values)
          .expand((facts) => facts),
    );
    for (final MapEntry(key: document, value: (:before, :after))
        in _memory.entries) {
      if (after.length > before.length) {
        writeTextAtomically(_file(document), joinEntries(after));
      }
    }
  }

  /// Puts what is left among the files of the agent.
  void moveNotes() {
    for (final MapEntry(key: name, value: byDocument) in _imported.entries) {
      final path = p.join(_place, name);
      final left = textOfFacts({
        for (final document in MemoryLimit.values)
          document: _leftOf(byDocument, document),
      });
      left.isEmpty ? File(path).deleteSync() : writeTextAtomically(path, left);
    }
    var target = _home;
    for (final name in const ['workspace', OlderNotes.folder]) {
      target = p.join(target, name);
      if (!Directory(target).existsSync()) Directory(target).createSync();
      // Through a link they would be somewhere else.
      if (!_isDirectory(target)) return;
    }
    for (final file in Directory(_place).listSync(followLinks: false)) {
      if (file is File) {
        file.renameSync(_freePath(target, p.basename(file.path)));
      }
    }
    if (Directory(_place).listSync().isEmpty) Directory(_place).deleteSync();
  }

  /// The agent can have written notes since then, also about the same day.
  static String _freePath(String directory, String name) {
    var path = p.join(directory, name);
    for (
      var n = 2;
      FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.notFound;
      n++
    ) {
      final (plain, ending) = (
        p.basenameWithoutExtension(name),
        p.extension(name),
      );
      path = p.join(directory, '$plain-$n$ending');
    }
    return path;
  }
}
