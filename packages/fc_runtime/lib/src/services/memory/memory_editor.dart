import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../api/agent.dart';
import '../../api/runtime.dart';
import '../shared/text.dart';

enum MemoryAction { add, patch, remove }

/// One change of a memory file, as the memory tool receives it.
@immutable
final class MemoryOperation {
  const MemoryOperation.add(this.content)
    : action = MemoryAction.add,
      oldText = '';

  /// Replaces [oldText], which occurs once in one entry, by [content].
  const MemoryOperation.patch({required this.oldText, required this.content})
    : action = MemoryAction.patch;

  /// Deletes the entry that contains [oldText].
  const MemoryOperation.remove(this.oldText)
    : action = MemoryAction.remove,
      content = '';

  final MemoryAction action;
  final String content;
  final String oldText;
}

/// What became of a batch of operations.
@immutable
final class MemoryEdit {
  const MemoryEdit.saved({
    required this.message,
    required this.characters,
    required this.limit,
    required this.entryCount,
    this.removed = const [],
  }) : isSaved = true,
       closestEntries = const [],
       currentEntries = const [],
       backupPath = null;

  const MemoryEdit.refused({
    required this.message,
    required this.characters,
    required this.limit,
    required this.entryCount,
    this.closestEntries = const [],
    this.currentEntries = const [],
    this.backupPath,
  }) : isSaved = false,
       removed = const [];

  final bool isSaved;

  /// A sentence for the model: what was done, or how to do it right.
  final String message;

  /// Size of the file now, of [limit] allowed characters.
  final int characters;
  final int limit;
  final int entryCount;

  /// Full text of the entries that were deleted.
  final List<String> removed;

  /// Entries that [MemoryOperation.oldText] may have meant.
  final List<String> closestEntries;

  /// All entries, when some of them have to go to make room.
  final List<String> currentEntries;

  /// Copy of a file that did not have the expected format.
  final String? backupPath;

  /// `67% — 1,474/2,200 chars`.
  String get usage {
    final percent = limit == 0 ? 100 : characters * 100 ~/ limit;
    return '${percent > 100 ? 100 : percent}% — '
        '${grouped(characters)}/${grouped(limit)} chars';
  }

  /// The result of the memory tool, with the keys of Hermes.
  JsonMap toJson({required String target}) => isSaved
      ? {
          'success': true,
          'done': true,
          'target': target,
          'usage': usage,
          'entry_count': entryCount,
          'message': message,
          if (removed.isNotEmpty) 'removed_entries': removed,
          'note': 'Write saved. This update is complete — do not repeat it.',
        }
      : {
          'success': false,
          'error': message,
          if (closestEntries.isNotEmpty) 'closest_entries': closestEntries,
          if (currentEntries.isNotEmpty) ...{
            'current_entries': currentEntries,
            'usage': '${grouped(characters)}/${grouped(limit)}',
          },
          'drift_backup': ?backupPath,
        };
}

/// The memory service with what the memory tool needs besides.
abstract interface class MemoryEditor implements MemoryService {
  /// Applies [operations] in order, all of them or none. [document] is
  /// [AgentDocument.memory] or [AgentDocument.user].
  Future<MemoryEdit> apply(
    String agentId,
    AgentDocument document,
    List<MemoryOperation> operations,
  );
}
