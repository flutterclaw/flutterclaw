import 'package:meta/meta.dart';

import '../shared/text.dart';
import '../shared/threat_scan.dart';
import 'memory_editor.dart';
import 'memory_text.dart';

/// Why a batch cannot be applied.
@immutable
final class MemoryBatchError {
  const MemoryBatchError(
    this.message, {
    this.closest = const [],
    this.showEntries = false,
  });

  final String message;
  final List<String> closest;

  /// Whether the model needs the whole list to decide what can go.
  final bool showEntries;
}

/// Result of applying operations to a list of entries, without touching a file.
typedef MemoryBatchResult = ({
  List<String> entries,
  List<String> removed,
  MemoryBatchError? error,
});

/// Applies [operations] to [entries]. The limit counts for the final state
/// only, so one batch can make room and use it.
///
/// The wording follows Hermes, because models are known to act on it.
MemoryBatchResult applyMemoryOperations(
  List<String> entries,
  List<MemoryOperation> operations, {
  required int limit,
  required String fileName,
}) {
  final isSingle = operations.length == 1;
  MemoryBatchResult fail(MemoryBatchError error) => (
    entries: entries,
    removed: const [],
    error: isSingle
        ? error
        : MemoryBatchError(
            '${error.message} No operations were applied (batch is '
            'all-or-nothing).',
            closest: error.closest,
            showEntries: error.showEntries,
          ),
  );

  if (operations.isEmpty) {
    return fail(const MemoryBatchError('operations list is empty.'));
  }
  var working = [...entries];
  final removed = <String>[];
  for (final (index, operation) in operations.indexed) {
    final label = isSingle
        ? ''
        : 'Operation ${index + 1} (${operation.action.name}): ';
    final error = _apply(operation, working, removed);
    if (error != null) {
      return fail(
        MemoryBatchError('$label${error.message}', closest: error.closest),
      );
    }
  }
  if (entries.isNotEmpty &&
      working.isEmpty &&
      !(isSingle && operations.single.action == MemoryAction.remove)) {
    return fail(
      MemoryBatchError(
        'Refusing to empty $fileName: this batch would remove every entry. '
        'Keep at least one entry — merge overlapping entries into a shorter '
        'one instead of removing the last one. To delete the final entry '
        'deliberately, remove it alone in a one-item batch.',
      ),
    );
  }
  working = parseEntries(joinEntries(working));
  final before = charCount(joinEntries(entries));
  final after = charCount(joinEntries(working));
  if (after > limit && after > before) {
    return fail(_overLimit(entries, working, after, limit, isSingle));
  }
  return (entries: working, removed: removed, error: null);
}

MemoryBatchError? _apply(
  MemoryOperation operation,
  List<String> working,
  List<String> removed,
) {
  final content = normalizeLines(operation.content);
  final oldText = normalizeLines(operation.oldText);
  if (operation.action == MemoryAction.add) {
    final entry = content.trim();
    if (entry.isEmpty) return const MemoryBatchError('content is required.');
    final problem = _problemOf(entry);
    if (problem != null) return problem;
    if (!working.contains(entry)) working.add(entry);
    return null;
  }

  if (oldText.trim().isEmpty) {
    return const MemoryBatchError('old_text is required.');
  }
  final isPatch = operation.action == MemoryAction.patch;
  if (isPatch && content.trim().isEmpty) {
    return const MemoryBatchError(
      'content is required: the new text for the old_text span. To drop text '
      "inside an entry, patch a longer span that contains it; 'remove' deletes "
      'the whole entry.',
    );
  }
  final match = findEntry(working, isPatch ? oldText : oldText.trim());
  if (match.isAmbiguous) {
    return MemoryBatchError(
      "Multiple entries matched '$oldText'. Be more specific.",
      closest: closestEntries(working, oldText),
    );
  }
  final index = match.index;
  if (index == null) {
    final closest = closestEntries(working, oldText);
    final hint = oldText.contains('§')
        ? " old_text must come from ONE entry ('§' separates entries); use one "
              'op per entry.'
        : '';
    return MemoryBatchError(
      "No entry matched '$oldText'.$hint Retry the ${operation.action.name} "
      'with old_text copied verbatim from the intended entry'
      '${closest.isEmpty ? '.' : ' (closest_entries below).'}',
      closest: closest,
    );
  }
  if (!isPatch) {
    removed.add(working.removeAt(index));
    return null;
  }

  final entry = working[index];
  switch (occurrencesOf(oldText, entry)) {
    case 0:
      return MemoryBatchError(
        'No exact match for old_text in the selected entry. Copy the exact '
        'span from the current entry, including spaces, line breaks and '
        'punctuation, then retry.',
        closest: [entry],
      );
    case 1:
      break;
    case final count:
      return MemoryBatchError(
        "'$oldText' appears $count times in the matched entry, and patch edits "
        'one span. Include more surrounding text so old_text occurs once.',
      );
  }
  // Not replaceFirst with a pattern: "$1" in the content is just text.
  final at = entry.indexOf(oldText);
  final patched = entry.replaceRange(at, at + oldText.length, content).trim();
  if (patched == entry) {
    return MemoryBatchError(
      "Patch is a no-op: '$oldText' -> '$content' leaves the entry unchanged.",
    );
  }
  final problem = _problemOf(patched);
  if (problem != null) return problem;
  working[index] = patched;
  return null;
}

/// Why [entry] must not become part of every later prompt.
MemoryBatchError? _problemOf(String entry) {
  if (containsSeparatorLine(entry)) {
    return const MemoryBatchError(
      'A line containing only § is the memory entry separator. Use separate '
      'add operations or keep § inline. Nothing saved.',
    );
  }
  final threats = scanForThreats(entry, scope: ThreatScope.strict);
  if (threats.isEmpty) return null;
  return MemoryBatchError(
    'Blocked: the content matches ${threats.join(', ')}. Memory entries become '
    'part of the system prompt and must be plain facts, without instructions '
    'to the agent, secrets or hidden characters.',
  );
}

MemoryBatchError _overLimit(
  List<String> before,
  List<String> after,
  int size,
  int limit,
  bool isSingle,
) {
  final tooLong = after.where(
    (entry) => charCount(entry) > limit && !before.contains(entry),
  );
  if (tooLong.isNotEmpty) {
    return MemoryBatchError(
      'This entry is ${grouped(charCount(tooLong.first))} chars but the whole '
      'store holds ${grouped(limit)}, so nothing was saved and no compaction '
      'can make it fit. Shorten the text. A reusable procedure belongs in a '
      'skill: create it with skill_manage, then add a short pointer here.',
    );
  }
  final free = grouped(size - limit);
  return MemoryBatchError(
    isSingle
        ? 'Memory would be at ${grouped(size)}/${grouped(limit)} chars: free '
              'at least $free chars. Retry in this turn with one batch that '
              'removes or shortens stale entries from current_entries below '
              'and adds the new one.'
        : 'Applying all operations would put memory at '
              '${grouped(size)}/${grouped(limit)} chars: free at least $free '
              'chars more. Add removes or shortening patches of other stale '
              'entries to the same batch, then retry.',
    showEntries: true,
  );
}
