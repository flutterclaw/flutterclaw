import '../shared/old_texts.dart';
import '../shared/text.dart';
import '../shared/threat_scan.dart';

/// Separates the entries of `MEMORY.md` and `USER.md`, as in Hermes.
const String entryDelimiter = '\n§\n';

/// The entries of a memory file: trimmed, without empty ones and repetitions.
List<String> parseEntries(String raw) => {
  for (final part in normalizeLines(raw).split(entryDelimiter))
    if (part.trim().isNotEmpty) part.trim(),
}.toList();

String joinEntries(List<String> entries) => entries.join(entryDelimiter);

/// How much of the limit of a memory file [entries] take up, in characters. What
/// stands between two of them counts too.
int memorySize(List<String> entries) => charCount(joinEntries(entries));

/// How many of the first [entries] fit into [limit] characters.
int fittingEntries(List<String> entries, int limit) {
  final between = charCount(entryDelimiter);
  var size = -between;
  for (final (index, entry) in entries.indexed) {
    size += between + charCount(entry);
    if (size > limit) return index;
  }
  return entries.length;
}

String normalizeLines(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// Whether [entry] would be read back as several entries.
bool containsSeparatorLine(String entry) =>
    entry.split('\n').any((line) => line.trim() == '§');

/// [entry] as a prompt may show it. An entry that tries to give orders is
/// replaced by a note, so that the user can still find and delete it.
String promptSafeEntry(
  String entry, {
  required String fileName,
  required OldTexts old,
}) {
  if (entry.startsWith('[BLOCKED:')) return entry;
  final threats = old.threatsIn(entry, scope: ThreatScope.strict);
  if (threats.isEmpty) return entry;
  final target = fileName == 'USER.md' ? 'user' : 'memory';
  return '[BLOCKED: $fileName entry contained threat pattern(s): '
      '${threats.join(', ')}. Removed from system prompt; use '
      "memory(action=remove, target='$target') to delete the original.]";
}

/// Finds the entry that [oldText] means: the entry that equals it, else the
/// ones containing it, else the ones containing it apart from typography.
///
/// Models retype quotes, dashes and line breaks differently from what they
/// read, which would make an unmistakable reference fail.
({int? index, bool isAmbiguous}) findEntry(
  List<String> entries,
  String oldText,
) {
  final equal = entries.indexOf(oldText);
  if (equal >= 0) return (index: equal, isAmbiguous: false);
  var matches = [
    for (final (index, entry) in entries.indexed)
      if (entry.contains(oldText)) index,
  ];
  if (matches.isEmpty) {
    final needle = _fold(oldText);
    if (needle.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) {
      matches = [
        for (final (index, entry) in entries.indexed)
          if (_fold(entry).contains(needle)) index,
      ];
    }
  }
  return (index: matches.firstOrNull, isAmbiguous: matches.length > 1);
}

/// Up to three entries that share the most words with [text].
List<String> closestEntries(List<String> entries, String text) {
  final words = _words(text);
  if (words.isEmpty) return const [];
  final scored = [
    for (final entry in entries)
      (entry, words.intersection(_words(entry)).length / words.length),
  ].where((scored) => scored.$2 >= 0.3).toList();
  // List.sort is not stable, so equal scores keep the order of the file.
  final order = {
    for (final (index, scored) in scored.indexed) scored.$1: index,
  };
  scored.sort(
    (a, b) => switch (b.$2.compareTo(a.$2)) {
      0 => order[a.$1]!.compareTo(order[b.$1]!),
      final difference => difference,
    },
  );
  return [for (final (entry, _) in scored.take(3)) entry];
}

/// How often [span] occurs in [text], counting overlaps.
int occurrencesOf(String span, String text) {
  var count = 0;
  for (var at = text.indexOf(span); at >= 0; at = text.indexOf(span, at + 1)) {
    count++;
  }
  return count;
}

Set<String> _words(String text) => {
  for (final match in RegExp(
    r'[\p{L}\p{N}_]+',
    unicode: true,
  ).allMatches(text.toLowerCase()))
    match[0]!,
};

String _fold(String text) => text
    .replaceAll(r'\n', ' ')
    .replaceAll(RegExp('["`\u2018-\u201f]'), "'")
    .replaceAll(RegExp('[\u2010-\u2015\u2212]'), '-')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
