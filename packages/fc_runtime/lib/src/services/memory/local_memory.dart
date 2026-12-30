import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/event.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../agents/agent_origins.dart';
import '../shared/atomic_file.dart';
import '../shared/text.dart';
import '../shared/threat_scan.dart';
import 'memory_batch.dart';
import 'memory_editor.dart';
import 'memory_text.dart';

final Logger _log = Logger('fc.memory');

/// `MEMORY.md` and `USER.md` of each agent.
///
/// The files are read for every use and never cached: the user, the agent's
/// file tools and a restored backup may all change them.
final class LocalMemory implements MemoryEditor {
  const LocalMemory(this._kernel);

  final Kernel _kernel;

  @override
  List<String> entries(String agentId, AgentDocument document) =>
      _read(_path(agentId, document)).entries;

  @override
  int limitOf(AgentDocument document) => switch (document) {
    AgentDocument.memory => _kernel.setting('memory.memory_char_limit', 2200),
    AgentDocument.user => _kernel.setting('memory.user_char_limit', 1375),
    _ => throw invalid('document', 'Only memory and profile have entries.'),
  };

  @override
  Future<void> replaceAll(
    String agentId,
    AgentDocument document,
    List<String> entries, {
    List<String>? base,
  }) async {
    final path = _path(agentId, document);
    final limit = limitOf(document);
    final file = _read(path);
    if (base != null && joinEntries(base) != joinEntries(file.entries)) {
      throw changedMeanwhile(document.fileName);
    }
    for (final entry in entries) {
      if (containsSeparatorLine(normalizeLines(entry))) {
        throw invalid('entries', 'An entry cannot contain a line with only §.');
      }
    }
    final next = parseEntries(joinEntries(entries));
    for (final entry in next) {
      if (file.entries.contains(entry)) continue;
      final threats = scanForThreats(entry, scope: ThreatScope.strict);
      if (threats.isNotEmpty) {
        throw invalid(
          'entries',
          'An entry looks like instructions, a secret or hidden text '
              '(${threats.join(', ')}).',
        );
      }
    }
    final size = memorySize(next);
    // Shortening a list that is too long has to be possible in steps.
    if (size > limit && size > memorySize(file.entries)) {
      throw invalid(
        'entries',
        '${grouped(size)} characters do not fit in ${grouped(limit)}.',
      );
    }
    if (file.isUnusual) _backUp(path);
    _write(path, next, agentId: agentId);
  }

  @override
  Future<MemoryEdit> apply(
    String agentId,
    AgentDocument document,
    List<MemoryOperation> operations,
  ) async {
    final path = _path(agentId, document);
    final limit = limitOf(document);
    final _MemoryFile file;
    try {
      file = _read(path);
    } on FileSystemException catch (error) {
      _log.warning('Cannot read ${p.basename(path)}: ${error.osError}');
      return MemoryEdit.refused(
        message:
            'Refusing to write ${p.basename(path)}: the file exists but could '
            'not be read right now. Nothing was changed.',
        characters: 0,
        limit: limit,
        entryCount: 0,
      );
    }
    final size = memorySize(file.entries);

    MemoryEdit refused(
      String message, {
      List<String> closest = const [],
      bool showEntries = false,
      String? backupPath,
    }) => MemoryEdit.refused(
      message: message,
      characters: size,
      limit: limit,
      entryCount: file.entries.length,
      closestEntries: _shown(agentId, document, closest),
      currentEntries: showEntries
          ? _shown(agentId, document, file.entries)
          : const [],
      backupPath: backupPath,
    );

    final hasForeignText = file.entries.any(
      (entry) => charCount(entry) > limit,
    );
    if (hasForeignText &&
        operations.any((o) => o.action != MemoryAction.remove)) {
      final backup = p.basename(_backUp(path));
      return refused(
        'Refusing to write ${p.basename(path)}: it holds an entry larger than '
        "the whole store's char limit, i.e. free-form text written without § "
        'delimiters. Rewriting it would lose that text. A copy was saved as '
        '$backup. The user has to shorten the file first.',
        backupPath: backup,
      );
    }
    final result = applyMemoryOperations(
      file.entries,
      operations,
      limit: limit,
      fileName: p.basename(path),
    );
    if (result.error case final error?) {
      return refused(
        error.message,
        closest: error.closest,
        showEntries: error.showEntries,
      );
    }
    if (joinEntries(result.entries) != joinEntries(file.entries)) {
      if (file.isUnusual || hasForeignText) _backUp(path);
      _write(path, result.entries, agentId: agentId);
    }
    return MemoryEdit.saved(
      message: 'Applied ${operations.length} operation(s).',
      characters: memorySize(result.entries),
      limit: limit,
      entryCount: result.entries.length,
      removed: result.removed,
    );
  }

  List<String> _shown(
    String agentId,
    AgentDocument document,
    List<String> entries,
  ) {
    final origins = AgentOrigins(requireAgent(_kernel, agentId).home);
    return [
      for (final entry in entries)
        promptSafeEntry(entry, fileName: document.fileName, origins: origins),
    ];
  }

  String _path(String agentId, AgentDocument document) {
    limitOf(document);
    return p.join(
      requireAgent(_kernel, agentId).home,
      'memories',
      document.fileName,
    );
  }

  _MemoryFile _read(String path) {
    final bytes = readRegularFile(path) ?? Uint8List(0);
    final raw = utf8.decode(bytes, allowMalformed: true);
    final entries = parseEntries(raw);
    return _MemoryFile(entries, isUnusual: joinEntries(entries) != raw.trim());
  }

  void _write(String path, List<String> entries, {required String agentId}) {
    writeTextAtomically(path, entries.isEmpty ? '' : joinEntries(entries));
    _kernel.changed(Catalog.memory, agentId: agentId);
  }

  /// Copies a file that this service would not have written this way, before
  /// it is rewritten. An earlier copy of the same second is not overwritten.
  String _backUp(String path) {
    final stamp = _kernel.now.millisecondsSinceEpoch ~/ 1000;
    var backup = '$path.bak.$stamp';
    for (var n = 1; File(backup).existsSync(); n++) {
      backup = '$path.bak.$stamp.$n';
    }
    File(path).copySync(backup);
    return backup;
  }
}

final class _MemoryFile {
  const _MemoryFile(this.entries, {required this.isUnusual});

  final List<String> entries;

  /// Whether the text would change by reading and writing it: it was edited by
  /// something that does not know the format.
  final bool isUnusual;
}
